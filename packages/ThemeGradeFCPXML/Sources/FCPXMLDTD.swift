import Foundation
import ThemeGradeContracts

/// A reviewed copy of Apple's FCPXML 1.10 document type definition.
public struct FCPXMLDTD: Sendable {
    public static let version = "1.10"

    // Final Cut Pro Creator Studio 12.3 (450152), Interchange.framework.
    public static let reviewedSHA256 = "32cbad28022f9a2033acdc25d0583b16d2e12745dc5efe4fa8f16e27aa59ff53"
    private static let byteCount = 40_480
    private let bytes: Data

    public var sha256: String { Self.reviewedSHA256 }

    public init(contentsOf url: URL) throws {
        guard url.isFileURL,
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw diagnostic(.input, "Choose a local file containing the reviewed FCPXML 1.10 schema.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try self.init(bytes: file.read(upToCount: Self.byteCount + 1) ?? Data())
    }

    public init(bytes: Data) throws {
        guard bytes.count == Self.byteCount, ContentDigest.sha256(bytes) == Self.reviewedSHA256 else {
            throw diagnostic(.unsupportedVersion, "The supplied FCPXML 1.10 schema does not match the reviewed Apple DTD.")
        }
        self.bytes = bytes
    }

    // The caller must run BoundedXML first. Only its bounded UTF-8 document
    // and the pinned, self-contained DTD are passed to Foundation.
    func validateScreened(_ xml: Data) throws {
        do {
            let options: XMLNode.Options = [.nodeLoadExternalEntitiesNever]
            let document = try XMLDocument(data: xml, options: options)
            // Set a fresh DTD per document. Foundation's XMLDTD.copy() does
            // not preserve the element/attribute declarations on macOS.
            let dtd = try XMLDTD(data: bytes, options: options)
            dtd.name = "fcpxml"
            document.dtd = dtd
            try document.validate()
        } catch {
            let detail = error.localizedDescription.split(whereSeparator: \.isNewline).first ?? "Invalid document."
            throw diagnostic(.schema, "FCPXML 1.10 DTD validation failed: \(detail.prefix(400))")
        }
    }
}
