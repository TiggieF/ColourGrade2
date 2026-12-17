import CoreGraphics
import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import Vision

/// The parts of one photo the app could find, as coverage at mask size (N18).
struct FoundAreas: Sendable {
    let size: MaskRasterSize
    var sky: MaskPlane?
    var subject: MaskPlane?
    /// From left to right.
    var people: [MaskPlane] = []

    /// What an area needs before it can be drawn, or nil when this photo doesn't have it.
    func planes(for area: PhotoArea) throws -> [PhotoArea.Kind: MaskPlane]? {
        var planes: [PhotoArea.Kind: MaskPlane] = [:]
        for kind in area.needs {
            let plane: MaskPlane? = switch kind {
            case .sky: sky
            case .subject: subject
            case .person: try person(area.person)
            case .background, .line, .oval: nil
            }
            guard let plane else { return nil }
            planes[kind] = plane
        }
        return planes
    }

    private func person(_ number: Int) throws -> MaskPlane? {
        guard number > 0 else { return try people.first.map { try people.dropFirst().reduce($0) { try $0.union($1) } } }
        return people.indices.contains(number - 1) ? people[number - 1] : nil
    }
}

/// Finds the sky, the subject and people on this Mac. It makes no network requests and never says who anyone is.
enum AreaFinder {
    /// The subject must cover this share of the photo, and leave at least as much around it.
    static let minimumShare = 0.01

    @Sendable static func find(in image: CGImage, size: MaskRasterSize) throws -> FoundAreas {
        try Task.checkCancellation()
        let width = image.width, height = image.height
        // One opaque sRGB copy: the classifier and the sky model must see the same colours.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ContractError.invalid("The photo could not be prepared for finding areas.")
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = context.data, let copy = context.makeImage() else {
            throw ContractError.invalid("The photo could not be prepared for finding areas.")
        }
        let rgba = [UInt8](UnsafeRawBufferPointer(start: bytes, count: width * height * 4))

        let handler = VNImageRequestHandler(cgImage: copy, orientation: .up, options: [:])
        let subjects = VNGenerateForegroundInstanceMaskRequest(), people = VNGeneratePersonInstanceMaskRequest()
        let faces = VNDetectFaceRectanglesRequest(), bodies = VNDetectHumanRectanglesRequest(), scene = VNClassifyImageRequest()
        bodies.upperBodyOnly = false
        try handler.perform([subjects, people, faces, bodies, scene])
        try Task.checkCancellation()

        var found = FoundAreas(size: size)
        if let result = subjects.results?.first {
            found.subject = try plane(result, instances: result.allInstances, handler: handler, size: size)
        }
        let labels = labels(scene)
        // The people mask sometimes marks mist or plants, so a second sign of a person is needed.
        let sawPerson = labels["people", default: 0] >= 0.2
            || (faces.results ?? []).contains { $0.confidence >= 0.5 }
            || (bodies.results ?? []).contains { $0.confidence >= 0.5 }
        if sawPerson, let result = people.results?.first {
            found.people = try result.allInstances
                .compactMap { try plane(result, instances: IndexSet(integer: $0), handler: handler, size: size) }
                .map { (plane: $0, centre: $0.centre?.x ?? 0) }.sorted { $0.centre < $1.centre }.map(\.plane)
        }
        try Task.checkCancellation()

        if width >= 32, height >= 32, labels["sky", default: 0] >= SkyFinder.minimumLabel {
            let grid = SkyFinder.squares(width: width, height: height)
            var hints: [SkyHint] = []
            for y in grid.rows {
                for x in grid.columns {
                    try Task.checkCancellation()
                    guard let square = copy.cropping(to: CGRect(x: x, y: y, width: grid.side, height: grid.side)) else {
                        throw ContractError.invalid("The photo could not be prepared for finding areas.")
                    }
                    let request = VNClassifyImageRequest()
                    try VNImageRequestHandler(cgImage: square, orientation: .up, options: [:]).perform([request])
                    let seen = Self.labels(request)
                    func strongest(_ names: [String]) -> Double { names.map { seen[$0, default: 0] }.max() ?? 0 }
                    hints.append(SkyHint(sky: strongest(["sky", "blue_sky", "night_sky"]),
                                         ground: strongest(["land", "water", "grass", "rocks"])))
                }
            }
            let standing = labels["people", default: 0] >= 0.35 ? try found.people.reduce(found.subject) { try $0?.union($1) ?? $1 }
                : found.subject
            found.sky = try SkyFinder.find(rgba: rgba, width: width, height: height, hints: hints, subject: standing, size: size)
        }
        return found
    }

    private static func labels(_ request: VNClassifyImageRequest) -> [String: Double] {
        Dictionary((request.results ?? []).map { ($0.identifier, Double($0.confidence)) }, uniquingKeysWith: max)
    }

    /// A Vision mask averaged to mask size, or nil when it covers almost nothing or almost everything.
    private static func plane(_ result: VNInstanceMaskObservation, instances: IndexSet,
                              handler: VNImageRequestHandler, size: MaskRasterSize) throws -> MaskPlane? {
        guard !instances.isEmpty else { return nil }
        let buffer = try result.generateScaledMaskForImage(forInstances: instances, from: handler)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float,
              let base = CVPixelBufferGetBaseAddress(buffer) else {
            throw ContractError.unsupported("This version of macOS returned an area in an unknown format.")
        }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let plane = try MaskPlane.averaging(width: width, height: height, to: size) { x, y in
            Double(base.load(fromByteOffset: y * stride + x * 4, as: Float.self))
        }
        return (minimumShare...(1 - minimumShare)).contains(plane.share) ? plane : nil
    }
}
