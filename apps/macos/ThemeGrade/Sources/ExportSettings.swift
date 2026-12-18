import Foundation
import ThemeGradeCore
import ThemeGradeMedia

/// Export settings and Export Again (N13).
extension Studio {
    /// The last photo export chosen in a save panel this session, for Export Again.
    struct LastStillExport: Equatable {
        let preset: StillExportPreset
        let background: [Double]?
        let folder: URL
    }

    /// The JPEG quality from Settings, held to 50–100% in whole percent.
    var jpegExportQuality: Double {
        let stored = exportPreferences.object(forKey: Preference.jpegQuality) as? Double
        return StillMedia.jpegQuality(stored ?? StillMedia.defaultJPEGQuality)
    }

    /// Exported photos keep their date, camera, lens, artist and copyright; the location only when this is on (N33).
    var exportIncludesLocation: Bool { exportPreferences.bool(forKey: Preference.includeLocation) }

    /// The size exported photos are made for posting; full size unless chosen in Settings or the export sheet (N33).
    var exportPhotoSize: PhotoSize {
        exportPreferences.string(forKey: Preference.photoSize).flatMap(PhotoSize.init(rawValue:)) ?? .full
    }

    var canExportAgain: Bool {
        guard let last = lastStillExport else { return false }
        return canExportStill && nativeExport == nil && !isBusy
            && FileManager.default.fileExists(atPath: last.folder.path)
    }

    /// Saves the open photo in the last format and folder under a name that isn't taken yet.
    func exportAgain() {
        guard let last = lastStillExport, let asset, canExportAgain else { return }
        do {
            try NativeCapabilities.requireExport(preset: last.preset.rawValue)
        } catch {
            self.error = error.localizedDescription
            return
        }
        let base = URL(fileURLWithPath: asset.name).deletingPathExtension().lastPathComponent + "-graded"
        let target = Self.freeExportName(in: last.folder, base: base, fileExtension: last.preset.fileExtension)
        exportStill(last.preset, to: target, background: last.background)
    }

    /// `base.ext`, or `base 2.ext`, `base 3.ext` and so on: the first name nothing in the folder uses.
    nonisolated static func freeExportName(in folder: URL, base: String, fileExtension: String) -> URL {
        var number = 1
        while true {
            let name = number == 1 ? base : "\(base) \(number)"
            let candidate = folder.appending(path: name).appendingPathExtension(fileExtension)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            number += 1
        }
    }
}
