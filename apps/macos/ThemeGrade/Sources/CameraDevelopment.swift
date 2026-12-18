import AVFoundation
import CoreImage
import Foundation
import ImageIO
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

enum CameraRoute: String, CaseIterable, Codable, Sendable {
    case logPhoto, logVideo, rawPhoto, rawVideo, sdrPhoto, sdrVideo, phonePhoto

    var isLog: Bool { self == .logPhoto || self == .logVideo }
    var isSDR: Bool { self == .sdrPhoto || self == .sdrVideo }
    var isMovie: Bool { self == .logVideo || self == .rawVideo || self == .sdrVideo }
    var title: String {
        switch self {
        case .logPhoto: "Log still"
        case .logVideo: "Log movie"
        case .rawPhoto: "DNG photo"
        case .rawVideo: "CinemaDNG folder"
        case .sdrPhoto: "SDR photo"
        case .phonePhoto: "Colour-managed photo import"
        case .sdrVideo: "SDR movie"
        }
    }
}

struct CameraDevelopment: Sendable {
    typealias SequenceProgress = @MainActor @Sendable (Int, Int) -> Void

    struct Transform: Codable, Sendable {
        let route: CameraRoute
        let system: String
        let profile: String
        let sourceEncoding: String
        let outputEncoding: String
        let cubeSHA256: String?
        let sensor: CameraRawSettings?
        let fps: Int?
        let decoderBuildSHA256: String?
        var recovery: CameraRecovery?

        func validateRecovery() throws {
            try recovery?.validate()
            guard recovery?.enabled != false,
                  route != .phonePhoto || (recovery == nil && sensor == nil && cubeSHA256 == nil && fps == nil),
                  !route.isSDR || (recovery != nil && sensor == nil && cubeSHA256 == nil && fps == nil) else {
                throw ContractError.invalid("The recorded camera tone settings are inconsistent with this media.")
            }
        }

        // Fingerprint the installed build identifiers, not on-disk framework
        // binaries (system frameworks may reside only in the dyld shared cache).
        static func decoderBuild(route: CameraRoute, sensor: CameraRawSettings?) throws -> String {
            var build = ["system": ProcessInfo.processInfo.operatingSystemVersionString,
                         "route": route.rawValue, "algorithm": route.isLog ? "rgb-trilinear-f32-v1" : "mosaic-full-sdr-v1"]
            if route.isSDR { build["algorithm"] = "display-tonal-v1" }
            if let sensor { build["raw"] = sensor.decoder }
            for bundle in [Bundle(for: CIRAWFilter.self), Bundle(for: AVAsset.self),
                           Bundle(identifier: "com.apple.ImageIO")].compactMap({ $0 }) {
                if let name = bundle.bundleIdentifier,
                   let version = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    build[name] = version
                }
            }
            return ContentDigest.sha256(try CanonicalJSON.encode(build))
        }
    }

    struct Record: Codable, Sendable {
        let version: Int
        let originalSHA256: String
        let transformSHA256: String
        let transform: Transform
        let outputSHA256: String
        let width: Int
        let height: Int
        let frames: Int
        let frameIndexSHA256: String?
        let audioChannels: Int?
    }

    static let profiles = ["S-Log3 / S-Gamut3.Cine", "V-Log / V-Gamut", "F-Log / F-Gamut", "Log C3 / ALEXA Wide Gamut 3"]
    let url: URL
    let movie: VideoSource?
    let record: Record
    private let original: URL
    private let cube: URL?
    private let recordDigest: String
    private var directory: URL { url.deletingLastPathComponent() }

    /// A derived rendition is an independent, durable input. Neither its camera
    /// transform nor camera settings may leak into a creative recipe or theme.
    static func prepare(input: URL, route: CameraRoute, library: URL, cube: URL? = nil,
                        profile: String = "", fps: Int = 24, exposure: Float = 0,
                        capabilities: CapabilityManifest? = nil, expectedFullRange: Bool? = nil,
                        recovery: CameraRecovery = .init(), progress: SequenceProgress? = nil) async throws -> Self {
        try recovery.validate()
        guard route != .phonePhoto else { throw ContractError.invalid("Use Import Still for phone photos.") }
        guard !route.isSDR || (recovery.enabled && cube == nil && profile.isEmpty && exposure == 0) else {
            throw ContractError.invalid("Adjust highlights or shadows for an SDR rendition, or use standard import.")
        }
        try Task.checkCancellation()
        guard input.isFileURL, library.isFileURL else { throw ContractError.invalid("Choose local camera media.") }
        let scoped = input.startAccessingSecurityScopedResource()
        defer { if scoped { input.stopAccessingSecurityScopedResource() } }
        let base = library.appending(path: folderName)
        let files = FileManager.default
        try files.createDirectory(at: base, withIntermediateDirectories: true)
        guard !input.resolvingSymlinksInPath().path.hasPrefix(base.resolvingSymlinksInPath().path + "/") else {
            throw ContractError.invalid("This rendition is already developed. Import it as ordinary SDR media.")
        }
        let folder = base.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        let output = folder.appending(path: route.isMovie ? "Developed.mov" : "Developed.png")
        var keep = false
        defer { if !keep { try? files.removeItem(at: folder) } }

        let movie: VideoSource?
        let originalHash: String
        let sourceEncoding: String
        let sensor: CameraRawSettings?
        let cubeHash: String?
        let dimensions: (Int, Int)
        let outputHash: String
        if route.isLog || route.isSDR {
            let lut: CameraTechnicalCube?
            if route.isLog {
                guard profiles.contains(profile) || profile == "Synthetic Log / Test gamut",
                      let cube, cube.isFileURL, cube.pathExtension.lowercased() == "cube", exposure == 0 else {
                    throw ContractError.unsupported("Choose a known Log curve, camera gamut and the matching technical .cube.")
                }
                let lutScoped = cube.startAccessingSecurityScopedResource()
                defer { if lutScoped { cube.stopAccessingSecurityScopedResource() } }
                guard try cube.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= 16 * 1024 * 1024 else {
                    throw ContractError.invalid("Use a technical .cube up to 16 MiB.")
                }
                let bytes = try Data(contentsOf: cube)
                lut = try CameraTechnicalCube(bytes)
                try bytes.write(to: folder.appending(path: "Technical.cube"), options: .withoutOverwriting)
                cubeHash = ContentDigest.sha256(bytes)
            } else {
                lut = nil
                cubeHash = nil
            }
            sensor = nil
            if !route.isMovie {
                let original = try Data(contentsOf: input, options: .mappedIfSafe)
                let source = try StillMedia.open(original) { codec in try capabilities?.requireImport(codec: codec) }
                originalHash = source.sourceDigest
                try checkRenderedInput(input, digest: originalHash, in: base, profile: profile, cubeDigest: cubeHash)
                let properties = CGImageSourceCreateWithData(original as CFData, nil)
                    .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] }
                guard let depth = properties?[kCGImagePropertyDepth as String] as? Int else {
                    throw ContractError.invalid("Missing still sample depth.")
                }
                sourceEncoding = "\(depth)-bit RGB full range · sRGB wrapper · orientation \(source.orientation)"
                var converted = source.rgba
                try recovery.apply(to: &converted, domain: route.isLog ? .logCodes : .sRGB)
                if let lut { converted = try lut.convert(converted, forVideo: false) }
                let png = try StillMedia.encode(converted, width: source.width, height: source.height, preset: .png)
                try png.write(to: output, options: .withoutOverwriting)
                dimensions = (source.width, source.height)
                movie = nil
            } else {
                let source = try await VideoMedia.inspect(input) { codec in try capabilities?.requireImport(codec: codec) }
                guard expectedFullRange == nil || expectedFullRange == source.fullRange else {
                    let detected = source.fullRange ? "full" : "video"
                    throw ContractError.invalid("This movie declares \(detected) range. Check the recording and select the matching container range.")
                }
                originalHash = source.sha256
                try checkRenderedInput(input, digest: originalHash, in: base, profile: profile, cubeDigest: cubeHash)
                sourceEncoding = "\(source.codec) · \(source.bitDepth)-bit \(source.fullRange ? "full" : "video") range · 709 wrapper · orientation \(source.orientation)"
                movie = try await convertMovie(source, with: lut, recovery: recovery, to: output)
                dimensions = (source.orientedWidth, source.orientedHeight)
            }
        } else {
            guard cube == nil, profile.isEmpty, (-3...3).contains(exposure) else {
                throw ContractError.invalid("Choose DNG development without a Log transform and exposure within ±3 EV.")
            }
            cubeHash = nil
            let sequence = route == .rawVideo
            let frames = try CameraRawFrame.inputs(input, sequence: sequence, fps: fps)
            let first = try CameraRawFrame.read(frames[0], exposure: exposure, recovery: recovery)
            sensor = first.settings
            dimensions = (first.width, first.height)
            let depth = first.settings.mosaic.map { "\($0.bitDepth)-bit " } ?? ""
            sourceEncoding = "\(depth)DNG · \(first.settings.model) · RAW \(first.settings.decoder) · orientation \(first.settings.orientation)"
            if sequence {
                let result = try await developSequence(frames, first: first, fps: fps, to: output, progress: progress)
                originalHash = result.digest
                movie = result.movie
            } else {
                try first.png().write(to: output, options: .withoutOverwriting)
                originalHash = first.digest
                movie = nil
            }
        }
        try Task.checkCancellation()
        if let movie {
            outputHash = movie.sha256
        } else {
            let checked = try StillMedia.open(output)
            guard checked.width == dimensions.0, checked.height == dimensions.1,
                  !checked.profileWasDeclared else { throw ContractError.invalid("The developed PNG failed verification.") }
            outputHash = checked.sourceDigest
        }
        let sdrProfile = route.isMovie ? "SDR · Rec.709" : "SDR · sRGB"
        let transform = Transform(route: route, system: ProcessInfo.processInfo.operatingSystemVersionString,
            profile: route.isLog ? profile : (route.isSDR ? sdrProfile : "Core Image RAW · as shot"),
            sourceEncoding: sourceEncoding,
            outputEncoding: route.isMovie ? "Rec.709 2.4 · ProRes 422 HQ 10-bit" : "sRGB · PNG 16-bit",
            cubeSHA256: cubeHash, sensor: sensor, fps: route == .rawVideo ? fps : nil,
            decoderBuildSHA256: try Transform.decoderBuild(route: route, sensor: sensor),
            recovery: recovery.enabled ? recovery : nil)
        try transform.validateRecovery()
        let record = Record(version: 1, originalSHA256: originalHash,
            transformSHA256: ContentDigest.sha256(try CanonicalJSON.encode(transform)), transform: transform,
            outputSHA256: outputHash, width: dimensions.0, height: dimensions.1,
            frames: movie?.frameIndex.samples.count ?? 1,
            frameIndexSHA256: try movie.map { ContentDigest.sha256(try CanonicalJSON.encode($0.frameIndex)) },
            audioChannels: movie?.audio?.channels)
        let data = try CanonicalJSON.encode(record)
        try data.write(to: folder.appending(path: "Development.json"), options: .withoutOverwriting)
        let result = Self(url: output, movie: movie, record: record, original: input, cube: cube,
                          recordDigest: ContentDigest.sha256(data))
        try Task.checkCancellation()
        keep = true
        return result
    }

    /// Re-authenticate the preview, its technical dependencies and the input
    /// before approval. An original may have changed while the sheet was open.
    func verifyForImport() async throws {
        try Task.checkCancellation()
        let scoped = original.startAccessingSecurityScopedResource()
        defer { if scoped { original.stopAccessingSecurityScopedResource() } }
        let transform = record.transform
        try transform.validateRecovery()
        guard transform.decoderBuildSHA256 == (try Transform.decoderBuild(route: transform.route, sensor: transform.sensor)) else {
            throw ContractError.invalid("The camera decoder build changed. Develop the media again to review the new interpretation.")
        }
        func checkOriginal(_ file: URL) throws -> String {
            guard let settings = transform.sensor else { return try VideoMedia.sourceIdentity(file).digest }
            let current = try CameraRawFrame.read(file, exposure: settings.exposure, recovery: transform.recovery ?? .init())
            try current.verify(settings: settings, width: record.width, height: record.height)
            return current.digest
        }
        let originalHash: String
        if let fps = record.transform.fps {
            let inputs = try CameraRawFrame.inputs(original, sequence: true, fps: fps)
            let hashes = try inputs.enumerated().map { index, file in
                try Task.checkCancellation()
                if index == 0 { return try checkOriginal(file) }
                try CameraRawFrame.checkFile(file)
                return try VideoMedia.sourceIdentity(file).digest
            }
            originalHash = ContentDigest.sha256(try CanonicalJSON.encode(hashes))
        } else {
            originalHash = try checkOriginal(original)
        }
        if let cube {
            let lutScoped = cube.startAccessingSecurityScopedResource()
            defer { if lutScoped { cube.stopAccessingSecurityScopedResource() } }
            guard try VideoMedia.sourceIdentity(cube).digest == record.transform.cubeSHA256,
                  try VideoMedia.sourceIdentity(directory.appending(path: "Technical.cube")).digest == record.transform.cubeSHA256 else {
                throw ContractError.invalid("The technical transform changed. Develop the media again.")
            }
        }
        guard originalHash == record.originalSHA256,
              try VideoMedia.sourceIdentity(url).digest == record.outputSHA256,
              try VideoMedia.sourceIdentity(directory.appending(path: "Development.json")).digest == recordDigest else {
            throw ContractError.invalid("The original, development settings or rendition changed. Develop the media again.")
        }
        try Task.checkCancellation()
    }

    static let folderName = "DevelopedMedia"

    /// Deletes developed media that no photo or video uses any more, such as after its project was deleted for good.
    static func removeUnused(in library: URL, state: ProjectCoordinator, before date: Date) throws {
        let files = FileManager.default, base = library.appending(path: folderName)
        guard files.fileExists(atPath: base.path) else { return }
        for folder in try files.contentsOfDirectory(at: base, includingPropertiesForKeys: [.creationDateKey]) {
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  let made = try folder.resourceValues(forKeys: [.creationDateKey]).creationDate, made < date else { continue }
            let record = try? CanonicalJSON.decode(Record.self, from: Data(contentsOf: folder.appending(path: "Development.json")))
            // Without a record it never finished.
            if let record, try state.hasSource(digest: record.outputSHA256) { continue }
            try files.removeItem(at: folder)
        }
    }

    func discardPreview() {
        // Only a private, uncommitted development directory created by prepare.
        try? FileManager.default.removeItem(at: directory)
    }
}
