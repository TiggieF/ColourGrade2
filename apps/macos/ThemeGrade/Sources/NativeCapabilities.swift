@preconcurrency import AVFoundation
import AudioToolbox
import CoreGraphics
import CoreMedia
import CoreVideo
import Darwin
import Foundation
import ImageIO
import os
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers
import VideoToolbox

enum CapabilityStatus: String, Codable, Sendable {
    case unavailable
    case installedUnvalidated = "installed_unvalidated"
    case validatedExperimental = "validated_experimental"
    case releaseSupported = "release_supported"
}

struct CapabilityProbe: Codable, Identifiable, Sendable {
    let id: String
    let status: CapabilityStatus
    let encoder: String?
    let decoder: String?
    let hardwarePath: String?
    let testedBitDepth: Int?
    let preservesAlpha: Bool?
    let colorProfile: String?
    let evidence: [String: String]
    let explanation: String

    var passed: Bool { status == .validatedExperimental || status == .releaseSupported }

    static func disabled(_ id: String, _ reason: String, status: CapabilityStatus = .unavailable) -> Self {
        Self(id: id, status: status, encoder: nil, decoder: nil, hardwarePath: nil,
             testedBitDepth: nil, preservesAlpha: nil, colorProfile: nil, evidence: [:], explanation: reason)
    }
}

struct CapabilityManifest: Codable, Sendable {
    static let codecProbes: [(codec: String, probe: String)] = [
        ("png16", StillExportPreset.png.rawValue), ("png8", "png8_still_import"),
        ("jpeg", StillExportPreset.jpeg.rawValue), ("tiff", "tiff_still_import"),
        ("prores422", "prores422_video_import"), ("prores422hq", VideoEncodePreset.masterProRes422HQ.rawValue),
        ("h264", VideoEncodePreset.reviewH264.rawValue), ("hevc", "hevc_main_main10"),
        ("prores422proxy", "prores_family_video_import"), ("prores422lt", "prores_family_video_import"),
        ("prores4444", "prores_family_video_import"), ("prores4444xq", "prores_family_video_import")
    ]

    let schemaVersion: String
    let probeVersion: String
    let capabilityID: UUID
    let application: String
    let appVersion: String
    let build: String
    let buildID: String
    let commit: String
    let sourceTreeDirty: Bool
    let deploymentTarget: String
    let osVersion: String
    let osBuild: String
    let machineModel: String
    let verifiedAt: String
    let engineVersions: [String]
    let schemaVersions: [String]
    let databaseSchemaVersion: Int64
    let enabledCodecs: [String]
    let enabledProfiles: [String]
    let supportedExportPresets: [String]
    let workerVersions: [String: String]
    let adapterVersions: [String: String]
    let optionalModels: [String]
    let hostProfiles: [String]
    let resourceLimits: [String: Int]
    let testReportDigests: [String: String]
    let probes: [CapabilityProbe]

    func supports(preset: String) -> Bool {
        supportedExportPresets.contains(preset) && probes.contains { $0.id == preset && $0.passed }
    }

    func supports(codec: String) -> Bool {
        guard enabledCodecs.contains(codec), let probe = Self.codecProbes.first(where: { $0.codec == codec }) else {
            return false
        }
        return probes.contains { $0.id == probe.probe && $0.passed }
    }

    func unavailableExplanation(for probeID: String) -> String? {
        probes.first { $0.id == probeID && !$0.passed }?.explanation
    }

    func requireImport(codec: String) throws {
        guard supports(codec: codec) else {
            let probeID = Self.codecProbes.first { $0.codec == codec }?.probe ?? codec
            throw ContractError.unsupported(unavailableExplanation(for: probeID)
                ?? "This source format needs a successful local media self-test.")
        }
    }
}

enum NativeCapabilities {
    private struct BuildInfo: Codable, Sendable {
        let buildID: String
        let commit: String
        let workerVersion: String
        let sourceTreeDirty: Bool
    }

    private struct BuildEnvironment: Sendable {
        let information: BuildInfo
        let osBuild: String
        let machine: String

        func matches(_ record: CapabilityManifest) -> Bool {
            record.probeVersion == NativeCapabilities.probeVersion && record.buildID == information.buildID
                && record.commit == information.commit && record.sourceTreeDirty == information.sourceTreeDirty
                && record.osBuild == osBuild && record.machineModel == machine
        }
    }

    private static let probeVersion = "tg-native-media-probe-2"
    private static let registry = CapabilityCache()
    private static let liveRecord = OSAllocatedUnfairLock<CapabilityManifest?>(initialState: nil)

    static func current() async throws -> CapabilityManifest {
        try await registry.current()
    }

    static func localRecord() -> CapabilityManifest? {
        guard let environment = try? environment() else { return nil }
        return localRecord(for: environment)
    }

    static func openStillForImport(_ url: URL, declareSRGB: Bool, manifest: CapabilityManifest? = localRecord()) throws -> StillImage {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try openStillForImport(Data(contentsOf: url, options: .mappedIfSafe), declareSRGB: declareSRGB, manifest: manifest)
    }

    static func openStillForImport(_ data: Data, declareSRGB: Bool, manifest: CapabilityManifest? = localRecord()) throws -> StillImage {
        try StillMedia.open(data, declareSRGB: declareSRGB) { codec in
            guard let manifest else {
                throw ContractError.unsupported("Wait for the local media capability check before importing.")
            }
            try manifest.requireImport(codec: codec)
        }
    }

    static func inspectVideoForImport(_ url: URL) async throws -> VideoSource {
        let manifest = try await current()
        return try await VideoMedia.inspect(url, checkingCodec: manifest.requireImport(codec:))
    }

    @discardableResult
    static func requireExport(preset: String) throws -> CapabilityManifest {
        let record = localRecord()
        guard let record, record.supports(preset: preset) else {
            throw ContractError.unsupported(record?.unavailableExplanation(for: preset)
                ?? "This export preset needs a successful local media self-test.")
        }
        return record
    }

    @MainActor
    static func runCommand() -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        Task {
            do {
                guard let index = arguments.firstIndex(of: "--probe-capabilities"), index + 1 < arguments.count else {
                    throw ContractError.invalid("Supply a destination capability manifest.")
                }
                let manifest = try await Task.detached(priority: .userInitiated) {
                    try await probe(environment())
                }.value
                try write(manifest, to: URL(fileURLWithPath: arguments[index + 1]))
                for item in manifest.probes { print("\(item.id): \(item.status.rawValue)") }
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Capability probe: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Capability probe run loop exited.")
    }

    private actor CapabilityCache {
        private var inFlight: Task<CapabilityManifest, Error>?
        func current() async throws -> CapabilityManifest {
            let host = try environment()
            if let local = localRecord(for: host) {
                liveRecord.withLock { $0 = local }
                return local
            }
            if let inFlight { return try await inFlight.value }
            let task = Task.detached(priority: .utility) { try await probe(host) }
            inFlight = task
            defer { inFlight = nil }
            let fresh = try await task.value
            liveRecord.withLock { $0 = fresh }
            if let url = cacheURL() {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true,
                                                         attributes: [.posixPermissions: 0o700])
                try? write(fresh, to: url)
            }
            return fresh
        }
    }

    private static func cacheURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("local.themegrade.ThemeGrade/NativeCapabilities.json")
    }

    private static func localRecord(for environment: BuildEnvironment) -> CapabilityManifest? {
        if let cached = liveRecord.withLock({ $0 }), environment.matches(cached) { return cached }
        let bundled = Bundle.main.url(forResource: "NativeCapabilities", withExtension: "json")
        for path in [bundled, cacheURL()].compactMap({ $0 }) {
            guard let bytes = try? Data(contentsOf: path), bytes.count <= 256 * 1024,
                  let result = try? CanonicalJSON.decode(CapabilityManifest.self, from: bytes),
                  environment.matches(result),
                  let digests = try? probeDigests(result.probes), digests == result.testReportDigests else { continue }
            return result
        }
        return nil
    }

    private static func environment() throws -> BuildEnvironment {
        let information: BuildInfo
        if let url = Bundle.main.url(forResource: "BuildInfo", withExtension: "json") {
            information = try CanonicalJSON.decode(BuildInfo.self, from: Data(contentsOf: url))
            guard ContentDigest.isValid(information.buildID), (7...64).contains(information.commit.count) else {
                throw ContractError.invalid("The packaged build metadata cannot be verified.")
            }
        } else {
            let executable = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
            information = BuildInfo(buildID: ContentDigest.sha256(try Data(contentsOf: executable, options: .mappedIfSafe)),
                                    commit: "development_checkout", workerVersion: "unpackaged", sourceTreeDirty: true)
        }
        let os = try readSystemValue("kern.osversion")
        let model = try readSystemValue("hw.model")
        return BuildEnvironment(information: information, osBuild: os, machine: model)
    }

    private static func readSystemValue(_ key: String) throws -> String {
        var count: size_t = 0
        guard sysctlbyname(key, nil, &count, nil, 0) == 0, (2...256).contains(count) else {
            throw ContractError.invalid("Cannot identify the native capability host.")
        }
        var bytes = [UInt8](repeating: 0, count: count)
        let result = bytes.withUnsafeMutableBytes { sysctlbyname(key, $0.baseAddress, &count, nil, 0) }
        guard result == 0 else { throw ContractError.invalid("Cannot read the native capability host.") }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func write(_ manifest: CapabilityManifest, to destination: URL) throws {
        try CanonicalJSON.encode(manifest).write(to: destination, options: .atomic)
    }

    private static func probe(_ host: BuildEnvironment) async throws -> CapabilityManifest {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("themegrade-capability-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }

        var results = [CapabilityProbe]()
        results.append(try measure(StillExportPreset.png.rawValue) { try still(.png) })
        results.append(try measure(StillExportPreset.jpeg.rawValue) { try still(.jpeg) })
        results.append(try measure("png8_still_import") { try png8() })
        results.append(try measure("tiff_still_import") { try tiff() })
        results.append(try measure("lut_cube_global") { try lutProbe() })
        if let cpu = try? ColorRenderer(backend: .cpu) {
            results.append(try measure("render_cpu") { try rendererProbe(cpu, target: cpu) })
            results.append(try measure("render_metal") { try rendererProbe(cpu, target: ColorRenderer(backend: .metal)) })
        } else {
            results.append(.disabled("render_cpu", "The native CPU renderer could not start."))
            results.append(.disabled("render_metal", "A CPU reference is required for Metal parity."))
        }

        let proResSeed = directory.appendingPathComponent("synthetic-prores422.mov")
        var seed: URL?
        do {
            try createSeed(proResSeed, codec: .proRes422)
            let source = try await VideoMedia.inspect(proResSeed)
            guard source.codec == "prores422", source.bitDepth == 10 else {
                throw ContractError.invalid("The synthetic ProRes 422 seed reopened with an unexpected format.")
            }
            let picture = try await checkVideo(source, maximumMeanError: 0.003, maximumError: 0.02)
            let audio = try await checkAudio(proResSeed, allowedOffset: 1)
            results.append(videoRecord(id: "prores422_video_import", source: source, output: nil,
                                       metrics: picture.merging(audio) { _, value in value }))
            seed = proResSeed
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            results.append(.disabled("prores422_video_import", error.localizedDescription))
        }
        if seed == nil {
            let fallback = directory.appendingPathComponent("synthetic-h264.mov")
            do {
                try createSeed(fallback, codec: .h264)
                seed = fallback
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                seed = nil
            }
        }

        for preset in VideoEncodePreset.allCases {
            try Task.checkCancellation()
            guard let seed else {
                results.append(.disabled(preset.rawValue, "A native tagged fixture could not be created."))
                continue
            }
            do {
                results.append(try await video(preset, seed: seed, directory: directory))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                results.append(.disabled(preset.rawValue, error.localizedDescription))
            }
        }
        results.append(try await importProbe("hevc_main_main10", seeds: [("hevc", .hevc, 8), ("hevc", .hevc, 10)],
                                             maximumMeanError: 0.015, maximumError: 0.06, directory: directory))
        results.append(try await importProbe("prores_family_video_import",
            seeds: [("prores422proxy", .proRes422Proxy, 10), ("prores422lt", .proRes422LT, 10),
                    ("prores4444", .proRes4444, 12), ("prores4444xq", AVVideoCodecType(rawValue: "ap4x"), 12)],
            maximumMeanError: 0.004, maximumError: 0.03, directory: directory))
        results.append(.disabled("anthropic_messages_v1", "A user-configured model must pass its own capability check.",
                                 status: .installedUnvalidated))
        results.append(.disabled("fcpxml_editor_replacements", "A Final Cut host capability has not been certified."))
        let info = Bundle.main.infoDictionary
        let tests = try probeDigests(results)
        let permitted = Set(results.filter(\.passed).map(\.id))
        let outputs = StillExportPreset.allCases.map(\.rawValue) + VideoEncodePreset.allCases.map(\.rawValue) + ["lut_cube_global"]
        let profiles = Set(results.filter(\.passed).compactMap(\.colorProfile)).sorted()
        return CapabilityManifest(
            schemaVersion: "1.0.0", probeVersion: probeVersion, capabilityID: UUIDv7.make(),
            application: "ThemeGrade", appVersion: info?["CFBundleShortVersionString"] as? String ?? "development",
            build: info?["CFBundleVersion"] as? String ?? "development", buildID: host.information.buildID,
            commit: host.information.commit, sourceTreeDirty: host.information.sourceTreeDirty,
            deploymentTarget: "macOS 14.0 arm64",
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString, osBuild: host.osBuild,
            machineModel: host.machine, verifiedAt: ISO8601DateFormatter().string(from: Date()),
            engineVersions: [RecipeV1.engineVersion], schemaVersions: [RecipeV1.schemaVersion],
            databaseSchemaVersion: ProjectCoordinator.databaseSchemaVersion,
            enabledCodecs: CapabilityManifest.codecProbes.filter { permitted.contains($0.probe) }.map(\.codec),
            enabledProfiles: profiles, supportedExportPresets: outputs.filter(permitted.contains),
            workerVersions: ["protocol": "1.0.0", "implementation_sha256": host.information.workerVersion],
            adapterVersions: ["anthropic_messages_v1": "1", "recorded_mock_v1": "1"],
            optionalModels: [], hostProfiles: [],
            resourceLimits: ["maximumStillPixels": 100_000_000, "maximumStillEdge": 32_768,
                             "maximumVideoLongEdge": 4096, "maximumVideoShortEdge": 2160,
                             "maximumVideoFPS": VideoMedia.maximumFrameRate, "maximumVideoSeconds": 1800,
                             "maximumPreviewLongEdge": 1280],
            testReportDigests: tests, probes: results
        )
    }

    private static func probeDigests(_ probes: [CapabilityProbe]) throws -> [String: String] {
        var digests = [String: String]()
        for probe in probes {
            guard digests.updateValue(ContentDigest.sha256(try CanonicalJSON.encode(probe)), forKey: probe.id) == nil else {
                throw ContractError.invalid("A capability test identifier was repeated.")
            }
        }
        return digests
    }

    private static func measure(_ id: String, _ check: () throws -> CapabilityProbe) throws -> CapabilityProbe {
        try Task.checkCancellation()
        do { return try check() }
        catch is CancellationError { throw CancellationError() }
        catch { return .disabled(id, error.localizedDescription) }
    }

    private static let width = 128
    private static let height = 64
    private static let frameCount = 6
    private static let rate: Int32 = 24
    private static let sampleRate: Int32 = 48_000
    private static let impulse = 1000
    private static let audioSamples = Int(sampleRate / rate) * frameCount

    private static func pattern(_ frame: Int, linear: Bool = false, alpha: Bool = false) -> [Float] {
        var output = [Float]()
        output.reserveCapacity(width * height * 4)
        let colors: [[Float]] = [[0.8, 0.15, 0.15], [0.15, 0.8, 0.15], [0.15, 0.15, 0.8], [0.7, 0.7, 0.12]]
        for y in 0..<height {
            for x in 0..<width {
                let rgb: [Float]
                if y < 16 { rgb = colors[x / 32] }
                else if y < 48 { rgb = [Float](repeating: 0.1 + 0.8 * Float(x) / Float(width - 1), count: 3) }
                else { rgb = [Float](repeating: 0.18 + Float(frame) * 0.12, count: 3) }
                output.append(contentsOf: linear ? rgb.map { pow($0, 2.4) } : rgb)
                output.append(alpha && y >= 48 ? 0.5 : 1)
            }
        }
        return output
    }

    private static func still(_ preset: StillExportPreset) throws -> CapabilityProbe {
        let preservesAlpha = preset == .png
        let input = pattern(2, alpha: preservesAlpha)
        let bytes = try StillMedia.encode(input, width: width, height: height, preset: preset)
        let output = try StillMedia.open(bytes)
        guard output.width == width, output.height == height, !output.profileWasDeclared else {
            throw ContractError.invalid("The still did not reopen with its embedded sRGB profile.")
        }
        let errors: [Double]
        if preservesAlpha {
            errors = zip(input, output.rgba).map { abs(Double($0.0) - Double($0.1)) }
            guard errors.max() ?? .infinity <= 1.01 / 65535 else {
                throw ContractError.invalid("PNG16 round-trip values exceeded one 16-bit code value.")
            }
        } else {
            errors = patchErrors(expected: input, actual: output.rgba)
            guard errors.max() ?? .infinity <= 0.03 else {
                throw ContractError.invalid("JPEG patch colours exceeded the local self-test margin.")
            }
        }
        return CapabilityProbe(id: preset.rawValue, status: .validatedExperimental, encoder: "ImageIO",
            decoder: "ImageIO + CoreGraphics", hardwarePath: "system managed", testedBitDepth: preservesAlpha ? 16 : 8,
            preservesAlpha: preservesAlpha, colorProfile: ColorProfile.sRGB.rawValue,
            evidence: ["output_sha256": ContentDigest.sha256(bytes), "maximum_channel_error": String(errors.max() ?? 0)],
            explanation: "Reopened the native encoded synthetic colour bars and neutral ramp with embedded sRGB.")
    }

    private static func png8() throws -> CapabilityProbe {
        let expected = pattern(2, alpha: true)
        let image = try StillMedia.displayImage(expected, width: width, height: height)
        let bytes = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw ContractError.invalid("Native PNG8 fixture creation failed.")
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw ContractError.invalid("Cannot write the PNG8 chart.") }
        let parts = bytes as Data
        let decoded = try StillMedia.open(parts)
        guard decoded.width == width, decoded.height == height, !decoded.profileWasDeclared,
              zip(expected, decoded.rgba).allSatisfy({ abs($0.0 - $0.1) <= (1.01 / 255) }) else {
            throw ContractError.invalid("The PNG8 chart lost its sRGB samples or alpha.")
        }
        return CapabilityProbe(id: "png8_still_import", status: .validatedExperimental, encoder: nil,
            decoder: "ImageIO + CoreGraphics", hardwarePath: "system managed", testedBitDepth: 8,
            preservesAlpha: true, colorProfile: ColorProfile.sRGB.rawValue,
            evidence: ["fixture_sha256": ContentDigest.sha256(parts)],
            explanation: "Reopened the native 8-bit sRGB chart with straight alpha within one code value.")
    }

    private static func tiff() throws -> CapabilityProbe {
        let expected = pattern(2)
        let rgba16 = try StillMedia.encode(expected, width: width, height: height, preset: .png)
        guard let source = CGImageSourceCreateWithData(rgba16 as CFData, nil),
              let image16 = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ContractError.invalid("Cannot construct the 16-bit TIFF chart.")
        }
        let image8 = try StillMedia.displayImage(expected, width: width, height: height)
        var digests = [String: String]()
        for image in [image8, image16] {
            for compression in [1, 5] {
                let bytes = NSMutableData()
                guard let writer = CGImageDestinationCreateWithData(bytes, UTType.tiff.identifier as CFString, 1, nil) else {
                    throw ContractError.invalid("Native TIFF fixture creation failed.")
                }
                let props = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: compression]] as CFDictionary
                CGImageDestinationAddImage(writer, image, props)
                guard CGImageDestinationFinalize(writer) else { throw ContractError.invalid("TIFF encoding did not complete.") }
                let file = try tiffMetadata(bytes as Data)
                guard file.depth == image.bitsPerComponent, file.compression == compression else {
                    throw ContractError.invalid("ImageIO did not write the requested TIFF depth and compression.")
                }
                let output = try StillMedia.open(bytes as Data)
                guard output.width == width, output.height == height, !output.profileWasDeclared,
                      patchErrors(expected: expected, actual: output.rgba).max() ?? .infinity < 0.01 else {
                    throw ContractError.invalid("The native TIFF fixture failed the expected sRGB patch check.")
                }
                digests["tiff\(image.bitsPerComponent)_compression\(compression)_sha256"] = ContentDigest.sha256(bytes as Data)
            }
        }
        return CapabilityProbe(id: "tiff_still_import", status: .validatedExperimental, encoder: nil,
            decoder: "ImageIO + CoreGraphics", hardwarePath: "system managed", testedBitDepth: 16,
            preservesAlpha: nil, colorProfile: ColorProfile.sRGB.rawValue, evidence: digests,
            explanation: "8/16-bit uncompressed and LZW sRGB TIFF charts reopened.")
    }

    private static func tiffMetadata(_ bytes: Data) throws -> (depth: Int, compression: Int) {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let depth = metadata[kCGImagePropertyDepth as String] as? Int,
              let tiff = metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
              let compression = tiff[kCGImagePropertyTIFFCompression as String] as? Int else {
            throw ContractError.invalid("Cannot verify the native TIFF format fields.")
        }
        return (depth, compression)
    }

    private static func lutProbe() throws -> CapabilityProbe {
        let renderer = try ColorRenderer(backend: .cpu)
        let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        let cube = try renderer.exportCube(recipe: recipe)
        try cube.validateWrittenCube(cube.cube)
        return CapabilityProbe(id: "lut_cube_global", status: .validatedExperimental, encoder: "tg-color-1",
            decoder: "ThemeGrade 3D LUT", hardwarePath: "CPU reference", testedBitDepth: nil,
            preservesAlpha: nil, colorProfile: ColorProfile.sRGB.rawValue, evidence: [
                "output_sha256": ContentDigest.sha256(cube.cube), "size": String(cube.size),
                "maximum_channel_error": String(cube.maximumError), "p99_channel_error": String(cube.p99Error)
            ], explanation: "The emitted cube reparsed and passed the direct-render approximation gate.")
    }

    private static func rendererProbe(_ reference: ColorRenderer, target: ColorRenderer) throws -> CapabilityProbe {
        let input = pattern(2, alpha: true)
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        recipe.globalOps.exposureEV = 0.125
        recipe.globalOps.contrast = 0.95
        recipe.globalOps.warmth = 0.3
        let a = try reference.render(input, width: width, height: height, recipe: recipe)
        let b = try target.render(input, width: width, height: height, recipe: recipe)
        let maximum = zip(a.rgba, b.rgba).map { abs(Double($0.0) - Double($0.1)) }.max() ?? .infinity
        guard maximum <= 2e-5, input.enumerated().allSatisfy({ $0.offset % 4 != 3 || b.rgba[$0.offset] == $0.element }) else {
            throw ContractError.invalid("The backend did not pass render parity and exact alpha checks.")
        }
        recipe.globalOps = OpsV1.identity
        recipe.globalOps.exposureEV = 1
        let exposure = try target.render([0.38857286, 0.38857286, 0.38857286, 1], width: 1, height: 1, recipe: recipe)
        guard exposure.rgba.prefix(3).allSatisfy({ abs(Double($0) - 0.5370987304831942) <= 2e-6 }) else {
            throw ContractError.invalid("The backend did not reproduce the independent +1 EV exposure oracle.")
        }
        return CapabilityProbe(id: "render_" + target.backend.rawValue, status: .validatedExperimental,
            encoder: "tg-color-1", decoder: "tg-color-1", hardwarePath: target.backend.rawValue,
            testedBitDepth: 32, preservesAlpha: true, colorProfile: ColorProfile.sRGB.rawValue,
            evidence: ["maximum_channel_error": String(maximum), "exposure_oracle_srgb": String(exposure.rgba[0])],
            explanation: "The analytic exposure oracle and exact alpha passed. Metal also passed CPU parity.")
    }

    private static func patchErrors(expected: [Float], actual: [Float]) -> [Double] {
        var errors = [Double]()
        for y in [8, 20, 32, 43, 56] {
            for x in [16, 48, 80, 112] {
                let index = (y * width + x) * 4
                for channel in 0..<3 {
                    errors.append(abs(Double(expected[index + channel]) - Double(actual[index + channel])))
                }
            }
        }
        return errors
    }
}

private extension NativeCapabilities {
    /// Writes each kind of clip with this Mac's own encoder, then reads it back the way an import does.
    static func importProbe(_ id: String, seeds: [(codec: String, type: AVVideoCodecType, depth: Int)],
                            maximumMeanError: Double, maximumError: Double, directory: URL) async throws -> CapabilityProbe {
        do {
            var evidence: [String: String] = [:]
            var last: VideoSource?
            for seed in seeds {
                let name = "\(seed.codec)-\(seed.depth)"
                let url = directory.appendingPathComponent("import-\(name).mov")
                try createSeed(url, codec: seed.type, depth: seed.depth)
                let source = try await VideoMedia.inspect(url)
                guard source.codec == seed.codec, source.bitDepth == seed.depth, source.colorFormat == .rec709 else {
                    throw ContractError.invalid("The \(name) test clip reopened as \(source.codec), \(source.bitDepth)-bit.")
                }
                let picture = try await checkVideo(source, maximumMeanError: maximumMeanError, maximumError: maximumError)
                let audio = try await checkAudio(url, allowedOffset: 1)
                for (key, value) in picture.merging(audio, uniquingKeysWith: { _, value in value }) { evidence["\(name)_\(key)"] = value }
                last = source
            }
            guard let last else { throw ContractError.invalid("There is nothing to test.") }
            return videoRecord(id: id, source: last, output: nil, metrics: evidence)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .disabled(id, error.localizedDescription)
        }
    }

    static func video(_ preset: VideoEncodePreset, seed: URL, directory: URL) async throws -> CapabilityProbe {
        let source = try await VideoMedia.inspect(seed)
        let destination = directory.appendingPathComponent("capability." + preset.fileExtension)
        let range = source.frameIndex.coverage
        let geometry = try VideoOutputGeometry(sourceWidth: width, sourceHeight: height, review: false)
        let options = VideoEncodeOptions(width: width, height: height, range: range, preset: preset,
            expectedFrameRateNumerator: rate, sourcePixelFormat: source.decoderPixelFormat)
        let result = try await VideoEncoder.encode(source: seed, destination: destination, options: options) { buffer in
            let time = CMSampleBufferGetPresentationTimeStamp(buffer)
            let index = CMTimeConvertScale(time, timescale: rate, method: .roundTowardZero)
            guard index == time, (0..<Int64(frameCount)).contains(index.value) else {
                throw ContractError.invalid("The native fixture presenter supplied an unknown frame counter.")
            }
            return try VideoOutputPixels.pack(pattern(Int(index.value), linear: true),
                                               sourceWidth: width, sourceHeight: height, geometry: geometry,
                                               format: preset.outputPixelFormat)
        }
        let reopened = try await VideoMedia.inspect(destination)
        let master = preset == .masterProRes422HQ
        guard reopened.codec == (master ? "prores422hq" : "h264"),
              reopened.bitDepth == (master ? 10 : 8), result.frameCount == frameCount,
              let audio = result.audio, audio.sampleRate == sampleRate, audio.channels == 1,
              audio.samplesAppended == Int64(audioSamples) else {
            throw ContractError.invalid("Encoded video or audio did not match its frozen SDR preset.")
        }
        let picture = try await checkVideo(reopened, maximumMeanError: master ? 0.003 : 0.015,
                                          maximumError: master ? 0.02 : 0.06)
        let audioMetric = try await checkAudio(destination, allowedOffset: master ? 1 : 1024)
        return videoRecord(id: preset.rawValue, source: reopened, output: result,
                           metrics: picture.merging(audioMetric) { _, value in value })
    }

    static func videoRecord(id: String, source: VideoSource, output: VideoEncodingResult?,
                            metrics: [String: String]) -> CapabilityProbe {
        let nativeCodec: CMVideoCodecType = switch source.codec {
        case "prores422": kCMVideoCodecType_AppleProRes422
        case "prores422hq": kCMVideoCodecType_AppleProRes422HQ
        case "prores4444xq": kCMVideoCodecType_AppleProRes4444XQ
        case "hevc": kCMVideoCodecType_HEVC
        default: kCMVideoCodecType_H264
        }
        var evidence = metrics
        evidence["fixture_sha256"] = output?.outputSHA256 ?? source.sha256
        evidence["decoder_pixel_format"] = String(source.decoderPixelFormat)
        evidence["hardware_decode_available"] = String(VTIsHardwareDecodeSupported(nativeCodec))
        if let output { evidence["audio_codec_fourcc"] = String(output.audio?.outputCodec ?? 0) }
        return CapabilityProbe(id: id, status: .validatedExperimental,
            encoder: output == nil ? nil : "AVAssetWriter " + source.codec, decoder: "AVAssetReader " + source.codec,
            hardwarePath: "AVFoundation managed; selected backend is not exposed",
            testedBitDepth: source.bitDepth, preservesAlpha: false, colorProfile: ColorProfile.rec709.rawValue,
            evidence: evidence, explanation: "Native Rec.709 bars, neutral ramp, frame counters and a mono 48 kHz impulse reopened.")
    }

    static func checkVideo(_ asset: VideoSource, maximumMeanError: Double, maximumError: Double) async throws -> [String: String] {
        guard asset.width == width, asset.height == height, asset.orientation == 1, !asset.fullRange,
              asset.frameIndex.samples.count == frameCount,
              asset.frameIndex.samples.enumerated().allSatisfy({
                    $0.element.time == CMTime(value: Int64($0.offset), timescale: rate)
                        && $0.element.length == CMTime(value: 1, timescale: rate)
              }) else {
            throw ContractError.invalid("Reopened fixture timing, geometry or Rec.709 range changed.")
        }
        let decoder = try await VideoMedia.openFrameSource(asset)
        var errors = [Double]()
        for index in 0..<frameCount {
            try Task.checkCancellation()
            guard let frame = try decoder.frame(), frame.pts == asset.frameIndex.samples[index].time,
                  frame.rgba.count == width * height * 4 else {
                throw ContractError.invalid("The frame counter did not reopen at its exact presentation time.")
            }
            errors += patchErrors(expected: pattern(index), actual: frame.rgba)
        }
        let maximum = errors.max() ?? .infinity
        let mean = errors.reduce(0, +) / Double(errors.count)
        guard mean <= maximumMeanError, maximum <= maximumError else {
            throw ContractError.invalid("Decoded synthetic patch/counter errors exceeded the codec margin (mean \(mean), max \(maximum)).")
        }
        return ["frame_count": String(frameCount), "presentation_rate": "\(rate)/1",
                "mean_channel_error": String(mean), "maximum_channel_error": String(maximum),
                "color_tags": "BT.709 primaries, transfer and matrix; limited range"]
    }

    static func checkAudio(_ url: URL, allowedOffset: Int) async throws -> [String: String] {
        let asset = AVURLAsset(url: url)
        // A failed load yields the empty value the former synchronous queries returned.
        let program = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        guard program.count == 1, let track = program.first,
              let format = ((try? await track.load(.formatDescriptions)) ?? []).first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              stream.mSampleRate == Double(sampleRate), stream.mChannelsPerFrame == 1 else {
            throw ContractError.invalid("The decoded fixture did not keep one 48 kHz mono audio programme.")
        }
        let reader = try AVAssetReader(asset: asset)
        let packet = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(packet) else { throw ContractError.invalid("Cannot reopen the fixture audio programme.") }
        reader.add(packet)
        guard reader.startReading() else { throw reader.error ?? ContractError.invalid("Cannot decode the fixture impulse.") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var best = 0
        var position = Int.min
        while let sample = packet.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let data = CMSampleBufferGetDataBuffer(sample) else { continue }
            let start = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sample),
                                           timescale: sampleRate, method: .roundTowardZero)
            let count = CMSampleBufferGetNumSamples(sample)
            guard start.isNumeric, abs(start.value) <= Int64(audioSamples * 2), count <= audioSamples * 2 else {
                throw ContractError.invalid("The reopened audio sample clock is invalid.")
            }
            var values = [Int16](repeating: 0, count: count)
            let copied = values.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard copied == kCMBlockBufferNoErr else { throw ContractError.invalid("Cannot inspect decoded impulse samples.") }
            for (index, value) in values.enumerated() {
                let amplitude = abs(Int(value))
                if amplitude > best {
                    best = amplitude
                    position = Int(start.value) + index
                }
            }
        }
        guard reader.status == .completed, best > 1000, position != Int.min, abs(position - impulse) <= allowedOffset else {
            let detected = position == Int.min ? "missing" : String(position)
            throw ContractError.invalid("The fixture's audio impulse did not retain its expected time (\(detected), expected \(impulse)).")
        }
        return ["audio_rate": String(sampleRate), "audio_channels": "1",
                "impulse_sample": String(position), "impulse_offset_samples": String(position - impulse)]
    }

    static func createSeed(_ url: URL, codec: AVVideoCodecType, depth: Int = 10) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieTimeScale = sampleRate
        var compression: [String: Any] = [:]
        if codec == .h264 || codec == .hevc {
            compression = [AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: rate]
        }
        if codec == .hevc {
            compression[AVVideoProfileLevelKey] = depth == 10 ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel
            compression[AVVideoAverageBitRateKey] = 4_000_000
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ].merging(compression.isEmpty ? [:] : [AVVideoCompressionPropertiesKey: compression]) { first, _ in first }
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        picture.mediaTimeScale = rate
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        guard writer.canAdd(picture), writer.canAdd(sound) else {
            throw ContractError.invalid("Native writer did not admit the synthetic video/audio inputs.")
        }
        writer.add(picture)
        writer.add(sound)
        guard writer.startWriting() else { throw writer.error ?? ContractError.invalid("Native fixture writer could not start.") }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let geometry = try VideoOutputGeometry(sourceWidth: width, sourceHeight: height, review: false)
        let format = codec != .h264 && depth >= 10 ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
                                        : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let impulseBuffer = try makeImpulse()
        let deadline = DispatchTime.now() + .seconds(10)
        var index = 0
        var soundPending = true
        while index < frameCount || soundPending {
            try Task.checkCancellation()
            guard DispatchTime.now() < deadline, writer.status == .writing else {
                throw writer.error ?? ContractError.invalid("Native synthetic fixture timed out.")
            }
            if index < frameCount, picture.isReadyForMoreMediaData {
                let pixels = try VideoOutputPixels.pack(pattern(index, linear: true), sourceWidth: width,
                                                        sourceHeight: height, geometry: geometry, format: format)
                let sample = try timedImage(pixels, index: index)
                guard picture.append(sample) else { throw writer.error ?? ContractError.invalid("Cannot write a synthetic frame.") }
                index += 1
                if index == frameCount { picture.markAsFinished() }
            }
            if soundPending, sound.isReadyForMoreMediaData {
                guard sound.append(impulseBuffer) else {
                    throw writer.error ?? ContractError.invalid("Cannot write the synthetic audio impulse.")
                }
                soundPending = false
                sound.markAsFinished()
            }
            if index < frameCount || soundPending { Thread.sleep(forTimeInterval: 0.001) }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: rate))
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        guard finished.wait(timeout: .now() + .seconds(10)) == .success, writer.status == .completed else {
            throw writer.error ?? ContractError.invalid("Native fixture did not finish writing.")
        }
    }

    static func timedImage(_ pixels: CVPixelBuffer, index: Int) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels,
                                                           formatDescriptionOut: &format) == noErr, let format else {
            throw ContractError.invalid("Cannot describe synthetic Rec.709 pixels.")
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                        presentationTimeStamp: CMTime(value: Int64(index), timescale: rate),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels,
            formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else {
            throw ContractError.invalid("Cannot wrap a synthetic frame with exact timing.")
        }
        return sample
    }

    static func makeImpulse() throws -> CMSampleBuffer {
        var formatDescription: CMAudioFormatDescription?
        var format = AudioStreamBasicDescription(mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &format,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &formatDescription) == noErr, let formatDescription else {
            throw ContractError.invalid("Cannot describe the synthetic mono PCM impulse.")
        }
        var data: CMBlockBuffer?
        let bytes = audioSamples * MemoryLayout<Int16>.size
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: bytes,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &data) == noErr, let data else {
            throw ContractError.invalid("Cannot allocate the synthetic PCM block.")
        }
        var samples = [Int16](repeating: 0, count: audioSamples)
        samples[impulse] = 26_214
        let written = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: data, offsetIntoDestination: 0, dataLength: $0.count)
        }
        guard written == noErr else { throw ContractError.invalid("Cannot populate the synthetic PCM impulse.") }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: sampleRate),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sampleSize = MemoryLayout<Int16>.size
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: data, formatDescription: formatDescription,
            sampleCount: audioSamples, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize, sampleBufferOut: &sample) == noErr, let sample else {
            throw ContractError.invalid("Cannot wrap the synthetic impulse with its exact sample clock.")
        }
        return sample
    }
}
