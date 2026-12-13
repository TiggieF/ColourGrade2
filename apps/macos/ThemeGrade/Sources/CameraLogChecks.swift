import Foundation
import ThemeGradeContracts

extension CameraDevelopment {
    /// Match by bytes, not the filename or apparent contrast. This catches a
    /// copied rendition in this library, or one still beside its original record.
    /// A standalone file without a known record still needs human confirmation.
    static func checkRenderedInput(_ input: URL, digest: String, in base: URL,
                              profile: String, cubeDigest: String?) throws {
        let files = FileManager.default
        let folders = try files.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isSymbolicLinkKey])
        let adjacent = input.resolvingSymlinksInPath().deletingLastPathComponent()
        for folder in folders + [adjacent] {
            try Task.checkCancellation()
            let url = folder.appending(path: "Development.json")
            guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false,
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false, (values.fileSize ?? Int.max) <= 65_536,
                  let data = try? Data(contentsOf: url),
                  let record = try? CanonicalJSON.decode(Record.self, from: data), record.version == 1 else { continue }
            if record.outputSHA256 == digest {
                throw ContractError.invalid("This file matches an existing SDR rendition. Use standard import to avoid a second conversion.")
            }
            // Never infer a curve or gamut from free text in a filename or LUT.
            // Only enforce agreements recorded for this exact cube in this library.
            if let cubeDigest, folder != adjacent, record.transform.cubeSHA256 == cubeDigest,
               record.transform.profile != profile,
               record.transformSHA256 == ContentDigest.sha256(try CanonicalJSON.encode(record.transform)) {
                throw ContractError.invalid("This cube was already used with \(record.transform.profile). Check the selected camera profile and technical cube.")
            }
        }
    }
}
