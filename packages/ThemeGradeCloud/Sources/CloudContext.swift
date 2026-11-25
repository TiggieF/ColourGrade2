import CoreGraphics
import Foundation
import ImageIO
import ThemeGradeContracts
import UniformTypeIdentifiers

public enum CloudPlannerError: LocalizedError, Sendable, Equatable {
    case disabled
    case invalidConfiguration
    case capabilityUnverified
    case invalidScope
    case unavailableCredential
    case authentication
    case modelUnavailable
    case providerUnavailable
    case rateLimited
    case deadlineExceeded
    case requestTooLarge
    case responseTooLarge
    case invalidProxy
    case invalidProposal
    case providerRefused
    case credentialStore(Int32)

    public var errorDescription: String? {
        switch self {
        case .disabled: "Cloud grading is off for this project or action."
        case .invalidConfiguration: "The cloud model settings are invalid."
        case .capabilityUnverified: "Check the configured model's vision and tool capability first."
        case .invalidScope: "This planning context does not match the current grade."
        case .unavailableCredential: "Add the provider key to Keychain before checking the model."
        case .authentication: "The provider rejected this key."
        case .modelUnavailable: "The configured model is unavailable or does not support this request."
        case .providerUnavailable: "The model is unavailable. Your edits are saved."
        case .rateLimited: "The provider's request limit was reached."
        case .deadlineExceeded: "Cloud grading exceeded the selected time budget."
        case .requestTooLarge: "The selected previews or context exceed the cloud request limit."
        case .responseTooLarge: "The provider reply exceeds the supported response limit."
        case .invalidProxy: "A cloud preview could not be prepared as bounded sRGB media."
        case .invalidProposal: "The provider did not return a valid grade proposal."
        case .providerRefused: "The provider declined this request."
        case .credentialStore: "The macOS Keychain could not complete the provider credential operation."
        }
    }
}

public struct CloudPlanningPolicy: Sendable {
    public let globalEnabled: Bool
    public let projectAllows: Bool
    public let userInitiated: Bool

    public init(globalEnabled: Bool, projectAllows: Bool, userInitiated: Bool) {
        self.globalEnabled = globalEnabled
        self.projectAllows = projectAllows
        self.userInitiated = userInitiated
    }

    func validate() throws {
        guard globalEnabled && projectAllows && userInitiated else { throw CloudPlannerError.disabled }
    }
}

public struct CloudPlannerConfiguration: Sendable, Equatable {
    public let configurationID: UUID
    public let modelID: String
    public let apiVersion: String
    public let timeoutMilliseconds: Int
    public let maximumOutputTokens: Int
    public let maximumImageLongEdge: Int
    public let modelIDIsImmutable: Bool

    public init(
        configurationID: UUID, modelID: String, apiVersion: String = "2026-10-21",
        timeoutMilliseconds: Int = 60_000, maximumOutputTokens: Int = 4096,
        maximumImageLongEdge: Int = 1024, modelIDIsImmutable: Bool = false
    ) throws {
        let validModel = !modelID.isEmpty && modelID.utf8.count <= 128 && modelID.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.dateFormat = "yyyy-MM-dd"
        guard UUIDv7.isValid(configurationID), validModel, apiVersion.utf8.count == 10,
              let apiDate = date.date(from: apiVersion), date.string(from: apiDate) == apiVersion,
              (1...60_000).contains(timeoutMilliseconds), (1...4096).contains(maximumOutputTokens),
              (1...1024).contains(maximumImageLongEdge) else {
            throw CloudPlannerError.invalidConfiguration
        }
        self.configurationID = configurationID
        self.modelID = modelID
        self.apiVersion = apiVersion
        self.timeoutMilliseconds = timeoutMilliseconds
        self.maximumOutputTokens = maximumOutputTokens
        self.maximumImageLongEdge = maximumImageLongEdge
        self.modelIDIsImmutable = modelIDIsImmutable
    }
}

public struct CloudProxyImage: Sendable {
    public let id: UUID
    public let width: Int
    public let height: Int
    public let sha256: String
    public let sourceTime: RationalTime?
    let data: Data

    /// Inputs are orientation-normalized pixels from a local, explicitly selected derivative.
    /// The gateway's encoder receives pixels only and does not forward file metadata.
    public init(id: UUID, pixels: CGImage, maximumLongEdge: Int = 1024, sourceTime: RationalTime? = nil) throws {
        guard UUIDv7.isValid(id), pixels.width > 0, pixels.height > 0,
              (1...1024).contains(maximumLongEdge), let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw CloudPlannerError.invalidProxy
        }
        let scale = min(1, Double(maximumLongEdge) / Double(max(pixels.width, pixels.height)))
        width = max(1, Int((Double(pixels.width) * scale).rounded()))
        height = max(1, Int((Double(pixels.height) * scale).rounded()))
        guard let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CloudPlannerError.invalidProxy }
        canvas.interpolationQuality = .high
        canvas.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
        let png = NSMutableData()
        guard let image = canvas.makeImage(),
              let writer = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw CloudPlannerError.invalidProxy
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer), png.length <= 5 * 1024 * 1024 else {
            throw CloudPlannerError.invalidProxy
        }
        self.id = id
        self.sourceTime = sourceTime
        data = png as Data
        sha256 = ContentDigest.sha256(data)
    }

    static func syntheticProbe(maximumLongEdge: Int = 1024, sourceTime: RationalTime? = nil) throws -> Self {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CloudPlannerError.invalidProxy
        }
        canvas.setFillColor(red: 0.4, green: 0.4, blue: 0.4, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        guard let pixels = canvas.makeImage() else { throw CloudPlannerError.invalidProxy }
        return try Self(id: UUIDv7.make(), pixels: pixels, maximumLongEdge: maximumLongEdge, sourceTime: sourceTime)
    }
}

public struct CloudReferenceFrame: Sendable {
    public let image: CloudProxyImage
    public let facets: [String]
    public let strength: Double

    public init(image: CloudProxyImage, facets: [String], strength: Double) throws {
        let allowed: Set<String> = ["palette", "exposure", "contrast", "shadow_depth", "highlight_softness", "saturation"]
        guard !facets.isEmpty, Set(facets).count == facets.count, Set(facets).isSubset(of: allowed),
              (0...1).contains(strength) else {
            throw CloudPlannerError.invalidScope
        }
        self.image = image
        self.facets = facets
        self.strength = strength
    }
}

public struct CloudExamplePair: Sendable {
    public let exampleID: UUID
    public let themeID: UUID
    public let themeVersionID: UUID
    public let source: CloudProxyImage
    public let result: CloudProxyImage

    public init(exampleID: UUID, themeID: UUID, themeVersionID: UUID, source: CloudProxyImage, result: CloudProxyImage) {
        self.exampleID = exampleID
        self.themeID = themeID
        self.themeVersionID = themeVersionID
        self.source = source
        self.result = result
    }
}

public struct CloudPlanningSnapshot: Sendable {
    public enum Scope: String, Sendable {
        case region
        case shot
        case project
        case theme
    }

    public let scope: CloudProposalScope
    public let instruction: String
    public let requestedScope: Scope
    public let recipe: RecipeV1
    public let sourceRange: RationalRange?
    public let sourceSHA256: String?
    public let baseRecipeSHA256: String?
    public let referenceSelectionVersionID: UUID?
    public let userFeedbackID: UUID?
    public let representativeFrames: [CloudProxyImage]
    public let selectedReferences: [CloudReferenceFrame]
    public let rankedExamples: [CloudExamplePair]
    public let confirmedRules: [String]
    public let recentClipTurns: [String]
    public let unresolvedAmbiguities: [String]

    public init(
        scope: CloudProposalScope, instruction: String, requestedScope: Scope, recipe: RecipeV1,
        sourceRange: RationalRange? = nil, representativeFrames: [CloudProxyImage],
        selectedReferences: [CloudReferenceFrame] = [], rankedExamples: [CloudExamplePair] = [],
        confirmedRules: [String] = [], recentClipTurns: [String] = [], unresolvedAmbiguities: [String] = [],
        sourceSHA256: String? = nil, referenceSelectionVersionID: UUID? = nil, userFeedbackID: UUID? = nil
    ) throws {
        try recipe.validated()
        guard (requestedScope == .region) == (scope.regionTarget != nil),
              scope.regionTarget.map({ $0.sourceRange == sourceRange }) ?? true,
              recipe.sourceAssetID == scope.sourceAssetID, recipe.clipInstanceID == scope.clipInstanceID,
              !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...16_000).contains(instruction.utf8.count), (1...8).contains(representativeFrames.count),
              selectedReferences.count <= 3, rankedExamples.count <= 3,
              confirmedRules.count <= 64, confirmedRules.allSatisfy({ $0.utf8.count <= 2000 }),
              recentClipTurns.count <= 6, recentClipTurns.reduce(0, { $0 + $1.count }) <= 12_000,
              unresolvedAmbiguities.count <= 8, unresolvedAmbiguities.allSatisfy({ $0.utf8.count <= 1000 }),
              referenceSelectionVersionID.map(UUIDv7.isValid) ?? true,
              userFeedbackID.map(UUIDv7.isValid) ?? true,
              sourceSHA256.map(ContentDigest.isValid) ?? true,
              Set(rankedExamples.map(\.exampleID)).count == rankedExamples.count,
              rankedExamples.allSatisfy({
                $0.themeID == scope.themeID && $0.themeVersionID == scope.themeVersionID
                    && scope.approvedExampleIDs.contains($0.exampleID)
              }) else {
            throw CloudPlannerError.invalidScope
        }
        let imageIDs = representativeFrames.map(\.id) + selectedReferences.map(\.image.id)
            + rankedExamples.flatMap { [$0.source.id, $0.result.id] }
        guard Set(imageIDs).count == imageIDs.count else { throw CloudPlannerError.invalidScope }
        if let sourceRange {
            let times = representativeFrames.compactMap(\.sourceTime)
            guard sourceSHA256 != nil, userFeedbackID != nil, times.count == representativeFrames.count,
                  times.allSatisfy({ sourceRange.start <= $0 && $0 < sourceRange.end }),
                  zip(times, times.dropFirst()).allSatisfy({ $0.0 < $0.1 }) else {
                throw CloudPlannerError.invalidScope
            }
        }
        self.scope = scope
        self.instruction = instruction.precomposedStringWithCanonicalMapping
        self.requestedScope = requestedScope
        self.recipe = recipe
        self.sourceRange = sourceRange
        self.sourceSHA256 = sourceSHA256
        baseRecipeSHA256 = try scope.regionTarget.map { _ in ContentDigest.sha256(try CanonicalJSON.encode(recipe)) }
        self.referenceSelectionVersionID = referenceSelectionVersionID
        self.userFeedbackID = userFeedbackID
        self.representativeFrames = representativeFrames
        self.selectedReferences = selectedReferences
        self.rankedExamples = rankedExamples
        self.confirmedRules = confirmedRules
        self.recentClipTurns = recentClipTurns
        self.unresolvedAmbiguities = unresolvedAmbiguities
    }
}

public struct CloudDisclosure: Sendable, Equatable {
    public struct Image: Sendable, Equatable {
        public let id: UUID
        public let sha256: String
        public let width: Int
        public let height: Int
        public let category: String
        public let sourceTime: RationalTime?

        init(_ image: CloudProxyImage, category: String) {
            id = image.id
            sha256 = image.sha256
            width = image.width
            height = image.height
            self.category = category
            sourceTime = image.sourceTime
        }

        var digestData: JSONValue {
            .object(["id": id.wire, "sha256": .string(sha256), "width": .number(Double(width)),
                     "height": .number(Double(height)), "category": .string(category),
                     "source_time": sourceTime.map { .object(["ticks": .string(String($0.ticks)),
                                                               "timescale": .number(Double($0.timescale))]) } ?? .null])
        }
    }

    public let endpoint: URL
    public let configuredModelID: String
    public let textCategories: [String]
    public let images: [Image]
    public let includedExampleIDs: [UUID]
    public let omittedExampleIDs: [UUID]
    public let contextDigest: String
}
