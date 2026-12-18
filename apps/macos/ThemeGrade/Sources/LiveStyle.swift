import CoreGraphics
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// A saved style shown on the open photo before anything is saved (N17).
struct LiveStyle {
    let style: StyleRecord
    /// The saved recipe the preview started from.
    let base: RecipeV1
    let lut: LUTReference
    /// Moves the photo toward the picture the style was learned from. Nil when either start is unknown.
    let move: StyleAdapter.Move?
    var adapts = true
    var strength = 1.0

    var recipe: RecipeV1 { Self.recipe(base: base, lut: lut, move: adapts ? move : nil, strength: strength) }
    var label: String { Self.label(style.name, strength: strength) }

    /// The style's table comes after the ordinary sliders, so the move is a few slider and curve changes on top of
    /// what the photo already has. The table replaces any LUT. Strength scales all of it, and 0 changes nothing.
    static func recipe(base: RecipeV1, lut: LUTReference, move: StyleAdapter.Move?, strength: Double) -> RecipeV1 {
        guard strength > 0 else { return base }
        let amount = min(1, strength), move = move ?? .none
        func held(_ value: Double, _ range: ClosedRange<Double>) -> Double { min(range.upperBound, max(range.lowerBound, value)) }
        var next = base
        next.globalOps.exposureEV = held(base.globalOps.exposureEV + amount * move.exposureEV, -4...4)
        next.globalOps.contrast = held(base.globalOps.contrast * (1 + amount * (move.contrast - 1)), 0.5...1.5)
        next.globalOps.saturation = held(base.globalOps.saturation * (1 + amount * (move.saturation - 1)), 0...2)
        next.globalOps.curve = zip(base.globalOps.curve, move.curve(from: base.globalOps.curve)).map { $0 + amount * ($1 - $0) }
        next.globalLUT = lut
        next.globalLUT?.strength = amount
        return next
    }

    static func label(_ name: String, strength: Double) -> String {
        "Style “\(name)” \(strength.formatted(.percent.precision(.fractionLength(0))))"
    }

    /// What takes a photo to a style's own starting point. The style's table then reads colours like the ones it
    /// learned from, and its steep shadows don't turn the photo's darks black. Nil when there is too little to measure.
    static func move(for sample: StillImage, recipe: RecipeV1, plan: StillGradeFramePlan?,
                     toward style: StyleAdapter.Measurement, cube: CubeLUT) throws -> StyleAdapter.Move? {
        let renderer = try ColorRenderer(backend: .cpu)
        let small = sample.preview(maxEdge: 480)
        let input = try LookCalibration.lutInput(small, recipe: recipe, time: plan?.time, sampleIndex: 0,
                                                 plan: plan?.grade, renderer: renderer)
        guard let start = try StyleAdapter.measure(input, width: small.width, height: small.height) else { return nil }
        var move = StyleAdapter.move(from: start, to: style)
        // The darks are judged on the whole photo without its areas and protected places.
        let tiny = sample.preview(maxEdge: 160)
        var plain = recipe
        plain.localLayers = []
        plain.appearanceLocks = []
        plain.globalLUT = nil
        func render(_ recipe: RecipeV1, _ cube: CubeLUT?) throws -> [Float] {
            try renderer.render(tiny.rgba, width: tiny.width, height: tiny.height, recipe: recipe, lut: cube, viewProfile: .sRGB).rgba
        }
        let shown = try render(plain, nil), table = try cube.reference()
        func blackened(_ lift: Double) throws -> Double {
            move.lift = lift
            return try StyleAdapter.blackened(from: shown, to: render(Self.recipe(base: plain, lut: table, move: move, strength: 1), cube))
        }
        guard try blackened(0) > StyleAdapter.blackShare else { return move }
        var moved = Self.recipe(base: plain, lut: table, move: move, strength: 1)
        moved.globalLUT = nil
        guard let after = try StyleAdapter.measure(render(moved, nil), width: tiny.width, height: tiny.height) else { return move }
        var low = 0.0, high = StyleAdapter.liftLimit(for: after, style: style)
        guard high >= 0.004 else { return move }
        for _ in 0..<7 {
            try Task.checkCancellation()
            let middle = (low + high) / 2
            if try blackened(middle) <= StyleAdapter.blackShare { high = middle } else { low = middle }
        }
        move.lift = high
        return move
    }
}

extension StyleRecord {
    /// The measured start of the style's own before picture, when this version of the app can compare with it.
    var start: StyleAdapter.Measurement? {
        guard details.startVersion == StyleAdapter.version else { return nil }
        return try? StyleAdapter.Measurement(values: details.start)
    }
}

/// How a batch uses one style on every photo (N17).
struct BatchStyle {
    let style: StyleRecord
    var adapts = true
}

extension Studio {
    /// A match, a version or a style is on screen that has not been saved as the current version.
    var isPreviewing: Bool { activeCandidate != nil || liveStyle != nil || liveLook != nil }

    /// Why a style can't be previewed now, or nil. A style preview never blocks trying another style.
    var styleUnavailableReason: String? {
        if preview == nil || recipe == nil { return "Open a photo first." }
        if pendingStillRegionFit != nil { return "Keep or discard the area match first." }
        if liveLook != nil { return "Keep or discard the match you’re previewing first." }
        if activeCandidate != nil { return "Keep or discard the version you’re previewing first." }
        if draft != nil { return "Let go of the slider or press Esc to finish your unsaved change first." }
        if isBusy { return "Wait for the current task to finish, or cancel it in the status bar." }
        return nil
    }

    /// Previews a style on the open photo. Nothing is saved until Keep Style.
    @discardableResult
    func useStyle(_ style: StyleRecord) -> Task<Void, Never>? {
        if let reason = styleUnavailableReason { error = reason; return nil }
        guard let base = recipe, let clip, let sample = preview else { return nil }
        styleTask?.cancel()
        do {
            let cube = try styleCube(style), lut = try cube.reference()
            let plan = try stillPreviewPlan(for: base, gradeID: clip.workingGradeID)
            let target = style.start
            let work = Task { [weak self] in
                do {
                    let move = try await Task.detached(priority: .userInitiated) {
                        try target.flatMap { try LiveStyle.move(for: sample, recipe: base, plan: plan, toward: $0, cube: cube) }
                    }.value
                    // The photo, its grade or another preview may have changed while this was measured.
                    guard let self, !Task.isCancelled, self.clip?.id == clip.id, self.recipe == base,
                          self.styleUnavailableReason == nil else { return }
                    var live = LiveStyle(style: style, base: base, lut: lut, move: move)
                    if let shown = self.liveStyle { (live.strength, live.adapts) = (shown.strength, shown.adapts) }
                    self.liveStyle = live
                    self.bypass = false
                    if self.viewerMode == .original || self.viewerMode == .reference || self.viewerMode == .approvedExample {
                        self.viewerMode = .result
                    }
                    try self.renderViewer()
                    self.status = "Previewing “\(style.name)”. Keep it or discard it under the photo."
                } catch {
                    if !Task.isCancelled { self?.error = error.localizedDescription }
                }
            }
            styleTask = work
            return work
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func setStyleStrength(_ value: Double) {
        let value = min(1, max(0, value))
        guard liveStyle != nil, liveStyle?.strength != value else { return }
        liveStyle?.strength = value
        perform { _ in try renderViewer() }
    }

    func setStyleAdapts(_ adapts: Bool) {
        guard liveStyle != nil, liveStyle?.adapts != adapts else { return }
        liveStyle?.adapts = adapts
        perform { _ in try renderViewer() }
    }

    /// Saves the previewed style as one new current version at the strength on screen. It never approves.
    func keepStyle() {
        guard let live = liveStyle, let project, let clip, live.base == recipe, draft == nil, !bypass, !isBusy else { return }
        let chosen = live.recipe
        guard chosen != live.base else {
            discardStyle()
            status = "At this strength the style changes nothing, so the current grade stays."
            return
        }
        perform { state in
            try chosen.validated()
            _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                            baseGradeID: clip.workingGradeID, recipe: chosen, label: live.label)
            try refreshProject()
            status = "Kept “\(live.style.name)” at \(live.strength.formatted(.percent.precision(.fractionLength(0))))."
        }
    }

    /// Closes the style preview without saving anything.
    func discardStyle() {
        guard liveStyle != nil else { return }
        liveStyle = nil
        perform { _ in try renderViewer() }
        status = "Discarded the style. Your grade is unchanged."
    }

    /// Every photo's saved grade with the style on top, as learned and at full strength, for the Overview's tiles (N27).
    /// Videos keep their tiles. Nothing is saved.
    func styleProposals(_ style: StyleRecord, for clips: [ClipRecord]) throws -> [UUID: RecipeV1] {
        guard let coordinator else { throw ContractError.invalid("The library isn't open.") }
        let lut = try styleCube(style).reference()
        var proposals: [UUID: RecipeV1] = [:]
        for clip in clips where mediaLibrary[clip.sourceAssetID]?.mediaKind == .still {
            let base = try coordinator.recipe(gradeID: clip.workingGradeID)
            proposals[clip.id] = LiveStyle.recipe(base: base, lut: lut, move: nil, strength: 1)
        }
        return proposals
    }

    // MARK: - The saved styles

    func styleCube(_ style: StyleRecord) throws -> CubeLUT {
        guard let coordinator else { throw ContractError.invalid("The library isn't open.") }
        return try Self.cube(digest: style.lutSHA256, in: coordinator)
    }

    nonisolated static func cube(digest: String, in state: ProjectCoordinator) throws -> CubeLUT {
        let manifest = try state.artifact(digest: digest)
        let keys = try CanonicalJSON.decode(JSONValue.self, from: manifest)
        guard let vertexDigest = keys["vertex_blob_sha256"]?.stringValue else {
            throw ContractError.invalid("The LUT manifest has no vertex artifact.")
        }
        return try CubeLUT.load(manifest: manifest, vertices: state.artifact(digest: vertexDigest))
    }

    /// Stores a style's table and small picture, then adds it to the list.
    @discardableResult
    func addStyle(named name: String, cube: CubeLUT, thumbnail: Data, details: StyleRecord.Details) throws -> StyleRecord {
        guard let coordinator else { throw ContractError.invalid("The library isn't open.") }
        try storeLUT(cube, in: coordinator)
        let picture = try coordinator.putArtifact(thumbnail, mediaType: "image/jpeg", role: "style_thumbnail")
        let style = try coordinator.saveStyle(name: name, lutSHA256: cube.digest, thumbnailSHA256: picture, details: details)
        styles = try coordinator.styles()
        return style
    }

    /// The name offered for a new style from the open photo: its file name without the extension, made unique.
    var suggestedStyleName: String {
        unusedStyleName(clip.map { (clipName($0) as NSString).deletingPathExtension } ?? "")
    }

    /// A name no other style has, so a suggested name can be saved as it is.
    func unusedStyleName(_ wanted: String) -> String {
        let wanted = String(wanted.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let stem = wanted.isEmpty ? "New style" : wanted
        func taken(_ name: String) -> Bool { styles.contains { $0.name.compare(name, options: .caseInsensitive) == .orderedSame } }
        guard taken(stem) else { return stem }
        return (2...).lazy.map { "\(stem) \($0)" }.first { !taken($0) } ?? stem
    }

    func renameStyle(_ style: StyleRecord, to name: String) {
        perform { state in
            let renamed = try state.renameStyle(id: style.id, name: name)
            styles = try state.styles()
            status = "Renamed the style to “\(renamed.name)”."
        }
    }

    /// Why the open photo's grade can't become a style now, or nil.
    var saveStyleUnavailableReason: String? {
        if let reason = styleUnavailableReason { return reason }
        if liveStyle != nil { return "Keep or discard the style you’re previewing first." }
        guard let recipe else { return "Open a photo first." }
        if recipe.globalOps == .identity && recipe.globalLUT == nil { return "This photo has no grade yet." }
        return nil
    }

    /// Saves the open photo's adjustments and LUT as one style. Protected areas, regions and local contrast
    /// belong to the photo, so they stay out.
    @discardableResult
    func saveGradeAsStyle(named name: String) -> Task<Void, Never>? {
        if let reason = saveStyleUnavailableReason { error = reason; return nil }
        guard let recipe, let sample = preview else { return nil }
        do {
            let lookup = try lut(for: recipe)
            status = "Saving the style…"
            let work = Task { [weak self] in
                do {
                    let made = try await Task.detached(priority: .userInitiated) {
                        let table = try ColorRenderer(backend: .cpu).exportCube(recipe: recipe, lut: lookup, globalOnly: true)
                        let cube = try CubeLUT.parse(table.cube, inputProfile: .sRGB, outputProfile: .sRGB)
                        let picture = StylePicture(sample)
                        return (cube, try picture.thumbnail(with: cube), try picture.measure())
                    }.value
                    guard let self else { return }
                    let style = try self.addStyle(named: name, cube: made.0, thumbnail: made.1, details: .init(
                        origin: "grade", start: made.2?.values ?? [], startVersion: StyleAdapter.version))
                    self.status = "Saved “\(style.name)” as a style."
                } catch { self?.error = error.localizedDescription }
            }
            return work
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

/// Plain pixels for the style sheet and the small before-and-after pictures.
struct StylePicture: Sendable {
    let rgba: [Float]
    let width: Int
    let height: Int

    init(rgba: [Float], width: Int, height: Int) {
        (self.rgba, self.width, self.height) = (rgba, width, height)
    }

    init(_ image: StillImage, maxEdge: Int = 1280) {
        let image = image.preview(maxEdge: maxEdge)
        self.init(rgba: image.rgba, width: image.width, height: image.height)
    }

    func measure() throws -> StyleAdapter.Measurement? { try StyleAdapter.measure(rgba, width: width, height: height) }
    func displayImage() throws -> CGImage { try StillMedia.displayImage(rgba, width: width, height: height) }

    func graded(with cube: CubeLUT) throws -> StylePicture {
        let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB, globalLUT: try cube.reference())
        let frame = try ColorRenderer(backend: .cpu).render(rgba, width: width, height: height, recipe: recipe,
                                                            lut: cube, viewProfile: .sRGB)
        return StylePicture(rgba: frame.rgba, width: width, height: height)
    }

    /// The side of a before-and-after picture on one side of its line.
    func side(_ layout: PairLayout, first: Bool) -> StylePicture {
        let columns = layout.sideBySide ? Self.part(width, layout.line, first) : 0..<width
        let rows = layout.sideBySide ? 0..<height : Self.part(height, layout.line, first)
        var part: [Float] = []
        part.reserveCapacity(columns.count * rows.count * 4)
        for y in rows { part += rgba[((y * width + columns.lowerBound) * 4)..<((y * width + columns.upperBound) * 4)] }
        return StylePicture(rgba: part, width: columns.count, height: rows.count)
    }

    /// This picture with one side taken from another picture of the same size.
    func replacing(_ layout: PairLayout, first: Bool, from other: StylePicture) -> StylePicture {
        let columns = layout.sideBySide ? Self.part(width, layout.line, first) : 0..<width
        let rows = layout.sideBySide ? 0..<height : Self.part(height, layout.line, first)
        var next = rgba
        for y in rows {
            let span = ((y * width + columns.lowerBound) * 4)..<((y * width + columns.upperBound) * 4)
            next.replaceSubrange(span, with: other.rgba[span])
        }
        return StylePicture(rgba: next, width: width, height: height)
    }

    private static func part(_ size: Int, _ line: Double, _ first: Bool) -> Range<Int> {
        let cut = min(size - 1, max(1, Int((line * Double(size)).rounded())))
        return first ? 0..<cut : cut..<size
    }

    /// A small picture, before on the left and with the style on the right.
    func thumbnail(with cube: CubeLUT) throws -> Data {
        let scale = min(1, 240 / Double(max(width, height)))
        let small = resized(width: max(2, Int(Double(width) * scale)), height: max(2, Int(Double(height) * scale)))
        let joined = small.replacing(PairLayout(kind: .split, sideBySide: true, line: 0.5), first: false,
                                     from: try small.graded(with: cube))
        return try StillMedia.encode(joined.rgba, width: joined.width, height: joined.height, preset: .jpeg,
                                     background: [0, 0, 0], quality: 0.85)
    }

    /// An area average in encoded values. Only for pictures on screen, never for learning or measuring.
    func resized(width w: Int, height h: Int) -> StylePicture {
        guard w != width || h != height else { return self }
        var next = [Float](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let top = y * height / h, bottom = max(top + 1, (y + 1) * height / h)
            for x in 0..<w {
                let left = x * width / w, right = max(left + 1, (x + 1) * width / w)
                var sum = SIMD4<Float>.zero
                for sy in top..<bottom {
                    for sx in left..<right {
                        let i = (sy * width + sx) * 4
                        sum += SIMD4(rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3])
                    }
                }
                sum /= Float((bottom - top) * (right - left))
                let at = (y * w + x) * 4
                for c in 0..<4 { next[at + c] = min(1, max(0, sum[c])) }
            }
        }
        return StylePicture(rgba: next, width: w, height: h)
    }

    /// Two pictures side by side at one height.
    static func joined(_ left: StylePicture, _ right: StylePicture) -> StylePicture {
        let h = min(left.height, right.height, 720)
        func fitted(_ p: StylePicture) -> StylePicture { p.resized(width: max(1, p.width * h / p.height), height: h) }
        let a = fitted(left), b = fitted(right)
        var rgba: [Float] = []
        rgba.reserveCapacity((a.width + b.width) * h * 4)
        for y in 0..<h {
            rgba += a.rgba[(y * a.width * 4)..<((y + 1) * a.width * 4)]
            rgba += b.rgba[(y * b.width * 4)..<((y + 1) * b.width * 4)]
        }
        return StylePicture(rgba: rgba, width: a.width + b.width, height: h)
    }
}
