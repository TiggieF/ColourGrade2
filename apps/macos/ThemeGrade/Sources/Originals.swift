import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

extension Studio.SourceLibrary {
    struct Replacement: Sendable {
        var replaced = 0
        var freedBytes: Int64 = 0
        /// Copies that stay, with the reason.
        var kept: [String] = []
        var notFound: [String] = []
    }

    /// Replaces the large copies that ThemeGrade 0.2 made of phone photos with the originals in a folder (N23).
    /// A copy goes only when converting its original again gives the very same file.
    func useOriginals(in folder: URL) throws -> Replacement {
        let copies = try coordinator.storedConversions()
        var result = Replacement(), seen: Set<String> = []
        try coordinator.findOriginals(of: copies, in: folder) { copy, url in
            seen.insert(copy.id)
            do {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let photo = try StillMedia.convert(Data(contentsOf: url, options: .mappedIfSafe), declareSRGB: true,
                                                         fileExtension: url.pathExtension) else {
                    throw ContractError.invalid("\(copy.name) no longer needs converting, so ThemeGrade kept its copy.")
                }
                try coordinator.replace(copy, withOriginal: url, rebuilt: photo.encoded(), pixels: photo.pixelsSHA256)
                result.replaced += 1
                result.freedBytes += copy.copyBytes
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.kept.append(error.localizedDescription)
            }
        }
        result.notFound = copies.filter { !seen.contains($0.id) }.map(\.name)
        return result
    }

    /// The copy that ThemeGrade 0.2 kept of a phone photo, made again for a project bundle.
    static func rebuildConversion(_ file: StillSource) throws -> Data {
        guard let photo = try StillMedia.convert(file.data, declareSRGB: true, fileExtension: file.fileExtension) else {
            throw ContractError.invalid("The source file has changed.")
        }
        return try photo.encoded()
    }
}
