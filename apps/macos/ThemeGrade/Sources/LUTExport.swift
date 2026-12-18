import AppKit
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradePersistence
import UniformTypeIdentifiers

/// A look as one .cube file that other apps can read, with what it can't carry (N22).
struct LUTFile: Sendable {
    /// Without the extension. People can change it when they save.
    let name: String
    let cube: Data
    let closeness: CubeExport.Closeness
    var leavesOut: [String] = []
    /// Other things worth knowing, as whole sentences.
    var notes: [String] = []

    var message: String {
        let close = switch closeness {
        case .looksTheSame: "Looks the same as in ThemeGrade."
        case .veryClose: "Very close to how it looks in ThemeGrade."
        case .strongColoursDiffer: "Strong colours differ a little from how they look in ThemeGrade."
        }
        let missing = leavesOut.isEmpty ? [] : ["A LUT carries only colour. This one leaves out \(leavesOut.formatted(.list(type: .and)))."]
        return (missing + notes + [close]).joined(separator: " ")
    }

    /// A grade's colours, without anything that depends on the place in the picture.
    static func make(_ recipe: RecipeV1, lut: CubeLUT?, name: String) throws -> LUTFile {
        var leavesOut: [String] = []
        if !recipe.localLayers.isEmpty { leavesOut.append("the areas") }
        if !recipe.appearanceLocks.isEmpty { leavesOut.append("the protected places") }
        if recipe.detail != nil { leavesOut.append("Clarity") }
        if (recipe.finish?.noise ?? 0) > 0 { leavesOut.append("noise reduction") }
        if recipe.finish?.addsEffects == true { leavesOut.append("glow, soft highlights and grain") }
        if recipe.frame != nil { leavesOut.append("the crop") }
        if lut?.localContrast != nil && recipe.globalLUT?.strength != 0 { leavesOut.append("local contrast") }
        guard recipe.globalOps != .identity || (recipe.globalLUT?.strength ?? 0) > 0 else {
            throw ContractError.unsupported(leavesOut.isEmpty ? "There is no grade to save yet."
                : "This grade changes only \(leavesOut.formatted(.list(type: .and))), and a LUT carries only colour.")
        }
        let made = try ColorRenderer(backend: .cpu).exportCube(recipe: recipe, lut: lut, globalOnly: true, title: name)
        return LUTFile(name: name, cube: made.cube, closeness: made.closeness, leavesOut: leavesOut)
    }

    /// A saved table is already a LUT, so nothing changes.
    static func make(_ table: CubeLUT, name: String) -> LUTFile {
        LUTFile(name: name, cube: table.file(title: name, notes: ["Made with ThemeGrade for sRGB pictures."]), closeness: .looksTheSame)
    }
}

extension Studio {
    /// The saved grade of the open photo.
    func lutFile() throws -> @Sendable () throws -> LUTFile {
        guard let recipe, let asset else { throw ContractError.unsupported("Open a photo first.") }
        let lookup = try lut(for: recipe), name = (asset.name as NSString).deletingPathExtension
        return { try LUTFile.make(recipe, lut: lookup, name: name + " look") }
    }

    func exportLUT() {
        do { saveLUT(try lutFile()) } catch { self.error = error.localizedDescription }
    }

    func exportLUT(of style: StyleRecord) {
        do {
            let table = try styleCube(style)
            saveLUT { LUTFile.make(table, name: style.name) }
        } catch { self.error = error.localizedDescription }
    }

    /// Makes the file first, so the panel can say how close it is before anyone chooses where it goes.
    func saveLUT(_ make: @escaping @Sendable () throws -> LUTFile) {
        guard lutTask == nil else { return }
        status = "Making the LUT…"
        lutTask = Task { [weak self] in
            defer { self?.lutTask = nil }
            do {
                let file = try await Task.detached(priority: .userInitiated, operation: make).value
                let panel = NSSavePanel()
                panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
                panel.nameFieldStringValue = file.name
                panel.message = file.message
                panel.prompt = "Save LUT"
                self?.status = file.message
                panel.chooseWorkspaceURL { url in
                    guard let self else { return }
                    self.perform { _ in try self.write(file, to: url) }
                }
            } catch { self?.error = error.localizedDescription }
        }
    }

    func write(_ file: LUTFile, to url: URL) throws {
        try file.cube.write(to: url, options: .atomic)
        status = "Saved “\(url.lastPathComponent)”. \(file.message)"
    }
}

extension VideoStudio {
    /// The colours of the frame on screen. A grade that changes over time can't fit in one table.
    func lutFile() throws -> @Sendable () throws -> LUTFile {
        guard let recipe, let source, let asset = studio.asset else { throw ContractError.unsupported("Open a video first.") }
        guard source.frameIndex.samples.indices.contains(sample) else { throw ContractError.invalid("Choose a frame first.") }
        let shown = recipe.resolved(at: try RationalTime(source.frameIndex.samples[sample].time))
        let lookup = try studio.lut(for: recipe), name = (asset.name as NSString).deletingPathExtension
        let changes = !recipe.globalKeyframes.isEmpty, converted = source.colorFormat != .rec709
        return {
            var file = try LUTFile.make(shown, lut: lookup, name: name + " look")
            if changes { file.notes.append("This grade changes over time, so the LUT has the colours of the frame on screen.") }
            if converted { file.notes.append("Use it after the clip is converted to normal Rec. 709 colour.") }
            return file
        }
    }

    func exportLUT() {
        do { studio.saveLUT(try lutFile()) } catch { issue = error.localizedDescription }
    }
}
