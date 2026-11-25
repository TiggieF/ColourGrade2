import Foundation
import ThemeGradeContracts

public struct FCPXMLDiagnostic: Error, LocalizedError, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case input
        case schema
        case unsupportedVersion
        case unsupportedFeature
        case unsafeXML
        case limitExceeded
        case mediaLocation
        case mediaMismatch
    }

    public let kind: Kind
    public let elementPath: String?
    public let line: Int?
    public let detail: String
    public let action: String?

    public var code: String {
        switch kind {
        case .input: "E_IO"
        case .schema, .unsafeXML: "E_SCHEMA"
        case .unsupportedVersion: "E_VERSION"
        case .unsupportedFeature, .mediaLocation: "E_OUT_OF_SCOPE"
        case .mediaMismatch: "E_UNSUPPORTED_MEDIA"
        case .limitExceeded: "E_RESOURCE_LIMIT"
        }
    }

    public var errorDescription: String? {
        [elementPath, detail, action].compactMap { $0 }.joined(separator: " ")
    }
}

public struct FCPXMLDocument: Sendable {
    public let version: String
    public let originalXML: Data
    public let validatedDTDSHA256: String?
    public let elementCount: Int
    public let libraryAttributes: [String: String]?
    public let eventAttributes: [String: String]?
    public let projectAttributes: [String: String]
    public let formats: [String: FCPXMLFormat]
    public let assets: [String: FCPXMLAsset]
    public let sequence: FCPXMLSequence

    public var projectName: String? { projectAttributes["name"] }

    /// Binds existing resource IDs to exact local files explicitly authorized by the caller.
    /// The caller must hold access for the native probe and verify identity for saved projects.
    public func authorizingMedia(_ selections: [String: URL]) throws -> FCPXMLDocument {
        var bound = assets
        for (id, selection) in selections {
            guard let asset = assets[id] else {
                throw diagnostic(.schema, "The selected original does not correspond to an XML asset.")
            }
            guard selection.isFileURL, selection.host == nil || selection.host == "" ||
                  selection.host?.lowercased() == "localhost" else {
                throw diagnostic(.mediaLocation, "Select an explicitly authorized local original media file.")
            }
            let canonical = selection.resolvingSymlinksInPath().standardizedFileURL
            guard try canonical.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw diagnostic(.mediaLocation, "The selected original media must be a regular file.")
            }
            let original: String
            switch asset.originalMedia {
            case let .requiresRelink(reference), let .authorizedLocal(reference, _): original = reference
            }
            let local = selection == canonical ? selection : canonical
            bound[id] = FCPXMLAsset(id: asset.id, start: asset.start, duration: asset.duration,
                formatID: asset.formatID, hasVideo: asset.hasVideo, audioChannels: asset.audioChannels,
                audioRate: asset.audioRate, originalMedia: .authorizedLocal(original: original, url: local),
                attributes: asset.attributes)
        }
        return FCPXMLDocument(version: version, originalXML: originalXML, validatedDTDSHA256: validatedDTDSHA256,
            elementCount: elementCount, libraryAttributes: libraryAttributes, eventAttributes: eventAttributes,
            projectAttributes: projectAttributes, formats: formats, assets: bound, sequence: sequence)
    }
}

public struct FCPXMLFormat: Sendable {
    public let id: String
    public let frameDuration: RationalTime
    public let width: Int
    public let height: Int
    public let attributes: [String: String]
}

public struct FCPXMLAsset: Sendable {
    public let id: String
    public let start: RationalTime
    public let duration: RationalTime
    public let formatID: String?
    public let hasVideo: Bool
    public let audioChannels: Int?
    public let audioRate: Int?
    public let originalMedia: FCPXMLMediaReference
    public let attributes: [String: String]

    public var hasAudio: Bool { audioChannels != nil }
}

public enum FCPXMLMediaReference: Equatable, Sendable {
    case authorizedLocal(original: String, url: URL)
    case requiresRelink(original: String)
}

public struct FCPXMLSequence: Sendable {
    public let formatID: String
    public let frameDuration: RationalTime
    public let duration: RationalTime?
    public let timecodeStart: RationalTime?
    public let timecodeFormat: String?
    public let attributes: [String: String]
    public let spineOffset: RationalTime
    public let spineAttributes: [String: String]
    public let spine: [FCPXMLTimelineItem]
}

public struct FCPXMLTimelineItem: Sendable {
    public enum Kind: String, Sendable {
        case assetClip = "asset-clip"
        case gap
    }

    public let kind: Kind
    public let elementPath: String
    public let assetID: String?
    public let offset: RationalTime
    public let start: RationalTime
    public let duration: RationalTime
    public let lane: Int
    public let enabled: Bool
    public let attributes: [String: String]
    public let connectedAudio: [FCPXMLTimelineItem]
    public let metadata: [FCPXMLMarker]

    public var name: String? { attributes["name"] }
}

public struct FCPXMLMarker: Sendable {
    public enum Kind: String, Sendable {
        case marker
        case keyword
    }

    public let kind: Kind
    public let value: String
    public let start: RationalTime?
    public let duration: RationalTime?
    public let attributes: [String: String]
}
