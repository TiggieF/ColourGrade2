import SwiftUI
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia

struct MultiFrameCalibrationButton: View {
    let video: VideoStudio
    var reviewedMask: VideoLocalGradeMask? = nil
    @State private var session: MultiFrameCalibration?

    var body: some View {
        if video.studio.primaryReference != nil {
            VStack(alignment: .leading, spacing: 6) {
                launch(nil)
                if let mask = reviewedMask, video.lightingSelection(mask: mask)?.range.count ?? 0 >= 2 {
                    launch(mask)
                }
            }.sheet(item: $session) { MultiFrameCalibrationSheet(video: video, session: $0) }
        }
    }

    private func launch(_ mask: VideoLocalGradeMask?) -> some View {
        Button {
            do { session = try MultiFrameCalibration.capture(video, subject: mask) }
            catch { video.issue = error.localizedDescription }
        } label: {
            Label(mask.map { "Match Across Frames on \($0.label)…" } ?? "Match Across Frames…",
                  systemImage: mask == nil ? "film.stack" : "scope").frame(maxWidth: .infinity)
        }
        .buttonStyle(DeskButton())
        .disabled(!video.canFitCurrentFrame || video.studio.isBusy || video.playing)
        .help(mask == nil ? "Learn one look from two to five frames and a stable patch."
              : "Measure lighting on this approved track. Optionally correct the background separately.")
    }
}

struct MultiFrameCalibrationSheet: View {
    let video: VideoStudio
    let session: MultiFrameCalibration
    @Environment(\.dismiss) private var dismiss
    @State private var settings: MultiFrameCalibration.Settings
    @State private var cursor: Int
    @State private var source: (index: Int, image: CGImage)?
    @State private var picking = false
    @State private var sampling = false
    @State private var showingInput = false
    @State private var progress: Task<Void, Never>?
    @State private var review: MultiFrameCalibration.Review?
    @State private var checked: Set<Int> = []
    @State private var issue: String?

    init(video: VideoStudio, session: MultiFrameCalibration) {
        self.video = video
        self.session = session
        let initial = (try? session.initialSettings()) ?? .init(frames: [session.movie.frame.sampleIndex])
        _settings = State(initialValue: initial)
        _cursor = State(initialValue: initial.frames.min() ?? session.movie.frame.sampleIndex)
    }

    private var marks: [Int] { settings.frames.sorted() }
    private var range: Range<Int> { session.scope.range }
    private var needsPatch: Bool { settings.adapting && (session.subject == nil || settings.separateBackground) }
    private var patch: StillReferenceRectangle? { needsPatch ? settings.patch : nil }
    private var current: CGImage? { source?.index == cursor ? source?.image : nil }
    private var interval: String {
        guard let first = marks.first, let last = marks.last else { return "Choose two to five frames." }
        if !settings.adapting { return "The saved lighting stays unchanged." }
        let region = session.subject == nil ? "Shot" : settings.separateBackground ? "Subject and background" : "Subject only"
        return "\(region) · frame \(first + 1) sets the lighting through frame \(last + 1)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DeskHeader("Calibrate across frames", "film.stack")
                Spacer()
                Text("Shot range \(range.lowerBound + 1)–\(range.upperBound)").font(Desk.mono)
            }
            Text("One colour table for the whole clip. \(interval) Saved pins stay in place.")
                .foregroundStyle(Desk.muted)
            if session.request.savedLUT != nil {
                Text("Applying replaces the current LUT. Undo restores the previous grade.").foregroundStyle(.orange)
            }
            if let review, let selected = review.frames.first(where: { $0.id == cursor }) {
                comparisons(review, selected)
                    .onChange(of: settings) { _, _ in checked = [] }
                    .task(id: settings) { await refresh(review, settings) }
            } else {
                setup.disabled(progress != nil)
            }
            if let issue { Text(issue).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Divider()
            actions
        }
        .padding(20).frame(width: 838)
        .background(Desk.panel).preferredColorScheme(.dark)
        .onDisappear { progress?.cancel() }
        .sheet(isPresented: $picking) {
            if let current {
                StillReferenceRegionPicker(image: current, title: "Mark stable material", protecting: false,
                                           initial: settings.patch) { settings.patch = $0 }
            }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    picture(current, label: "Source · frame \(cursor + 1)", mark: patch)
                        .task(id: cursor) { await load(cursor) }
                    HStack {
                        Slider(value: Binding(get: { Double(cursor) }, set: { cursor = Int($0.rounded()) }),
                               in: Double(range.lowerBound)...Double(range.upperBound - 1), step: 1)
                            .accessibilityLabel("Frame").accessibilityValue("\(cursor + 1)")
                        Stepper("Frame", value: $cursor, in: range.lowerBound...(range.upperBound - 1))
                            .labelsHidden().accessibilityValue("\(cursor + 1)")
                        Button(settings.frames.contains(cursor) ? "Remove frame" : "Add frame") {
                            if settings.frames.contains(cursor) { settings.frames.remove(cursor) }
                            else { settings.frames.insert(cursor) }
                        }.buttonStyle(DeskButton()).disabled(!settings.frames.contains(cursor) && marks.count >= 5)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    DeskCaption("Lighting")
                    Toggle("Adapt exposure", isOn: $settings.exposure)
                    Toggle("Adapt white balance", isOn: $settings.balance)
                    if let subject = session.subject, settings.adapting {
                        Text("Track · \(subject.label)").font(.callout).lineLimit(1)
                        Toggle("Also adapt background", isOn: $settings.separateBackground)
                        if settings.balance {
                            Text("Use neutral material for white balance. Leave it off for faces.")
                                .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if needsPatch {
                        Button(patch == nil ? "Mark stable patch…" : "Change patch…") {
                            picking = true
                        }.buttonStyle(DeskButton()).disabled(current == nil)
                        Text(session.subject == nil ? "Use the same surface throughout. White balance needs a neutral patch."
                             : "Mark a stable area outside the subject.")
                            .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    DeskCaption("Shared look")
                    Toggle("Use tonal palette only", isOn: $settings.paletteOnly)
                    Text("Check the shared look and fine-tune colours before applying.")
                        .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
                }.frame(width: 245)
            }
            frameBar
        }
    }

    private var frameBar: some View {
        HStack(spacing: 8) {
            Text("\(marks.count) of 5").font(Desk.mono)
            ForEach(marks, id: \.self) { index in
                Button { cursor = index } label: {
                    HStack {
                        if checked.contains(index) { Image(systemName: "checkmark") }
                        Text("Frame \(index + 1)")
                    }
                }.buttonStyle(DeskButton(selected: cursor == index))
                    .accessibilityValue(checked.contains(index) ? "Checked" : "Unchecked")
            }
        }
    }

    private func comparisons(_ review: MultiFrameCalibration.Review, _ frame: MultiFrameCalibration.Comparison) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                if sampling || showingInput {
                    picture(frame.input, label: "LUT input · frame \(frame.id + 1)")
                } else {
                    picture(frame.saved, label: "Saved · frame \(frame.id + 1)", mark: patch)
                }
                picture(review.settings == settings ? frame.graded : nil, label: "Calibrated · frame \(frame.id + 1)")
                picture(review.reference, label: "Reference")
            }
            frameBar
            adjustments
            let ev = frame.correction.changes.x.formatted(.number.precision(.fractionLength(2)))
            let loss = frame.clipped.formatted(.percent.precision(.fractionLength(2)))
            if review.settings == settings {
                Text("Exposure \(ev) EV · \(frame.clippedAtInput) channels clipped at LUT input · \(loss) clipped pixels").font(Desk.mono)
            }
            Text(review.aligned ? "Matched corresponding areas in every frame." :
                    settings.paletteOnly ? "Used the shared tonal palette." : "Incomplete alignment. Estimated a shared tonal palette.")
                .font(.callout).foregroundStyle(Desk.muted)
            if review.flicker > 0 || review.limited > 0 {
                Text("Review the interval for light changes. \(review.limited) limited corrections · \(review.flicker) possible flashes.")
                    .foregroundStyle(.orange)
            }
            Text(settings.adapting ? "Check every selected frame and confirm the measured material stays visible."
                : "Check each frame before applying. The saved lighting stays unchanged.")
                .font(.caption).foregroundStyle(Desk.muted)
        }
    }

    private var adjustments: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                amount("Strength", $settings.look.strength)
                amount("Colour", $settings.look.mix.colour)
                amount("Tone", $settings.look.mix.tone)
                amount("Retain skin", $settings.look.mix.skinRetention)
            }.frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show LUT input", isOn: $showingInput).disabled(sampling)
                Toggle("Protect a colour", isOn: Binding(get: { settings.look.mix.protectedColour != nil }, set: { active in
                    settings.look.mix.protectedColour = active ? SIMD3(0.08, 0.5, 0.9) : nil
                    if active { showingInput = true }
                }))
                if let rgb = settings.look.mix.protectedColour {
                    ColorPicker("Protected colour", selection: Binding(get: {
                        Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z)
                    }, set: { colour in
                        guard settings.look.mix.protectedColour != nil,
                              let c = NSColor(colour).usingColorSpace(.sRGB) else { return }
                        func clamp(_ x: CGFloat) -> Double { Double(min(1, max(0, x))) }
                        settings.look.mix.protectedColour = SIMD3(clamp(c.redComponent), clamp(c.greenComponent), clamp(c.blueComponent))
                    }), supportsOpacity: false)
                    amount("Tolerance", $settings.look.mix.tolerance)
                }
                LocalContrastButton(settings: $settings.look, estimate: review?.matchedDetail)
            }.frame(maxWidth: .infinity, alignment: .leading)
            CalibrationGuideEditor(mix: $settings.look.mix, sampling: $sampling)
        }
    }

    private func amount(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title).font(.callout)
            Slider(value: value, in: 0...1).accessibilityLabel(title)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0)))).font(Desk.mono)
        }
    }

    private func picture(_ image: CGImage?, label: String, mark: StillReferenceRectangle? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout.weight(.medium))
            GeometryReader { size in
                ZStack {
                    Desk.canvas
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().accessibilityLabel(label)
                        if let mark, let map = try? MaskPreviewMapping(
                            aspectFitIn: MaskViewRect(x: 0, y: 0, width: size.size.width, height: size.size.height),
                            orientedSourceWidth: image.width, orientedSourceHeight: image.height) {
                            let box = mark.displayBounds(in: map.displayBounds)
                            Rectangle().strokeBorder(.black, lineWidth: 3)
                                .overlay(Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5))
                                .frame(width: box.width, height: box.height)
                                .position(x: box.midX, y: box.midY).accessibilityHidden(true)
                        }
                    } else if issue == nil { WorkspaceActivityIndicator() }
                }
            }.frame(height: review == nil ? 250 : 184)
        }.frame(maxWidth: .infinity)
    }

    private var actions: some View {
        HStack {
            if progress != nil { WorkspaceActivityIndicator("Checking frames…") }
            Spacer()
            Button("Cancel") { progress?.cancel(); dismiss() }
                .buttonStyle(DeskButton()).keyboardShortcut(.cancelAction)
            if let review {
                Button("Edit selection") {
                    if settings.look.detailMode == .matched { settings.look.detailMode = .off }
                    self.review = nil
                    checked = []
                    sampling = false
                    issue = nil
                }.buttonStyle(DeskButton())
                if checked != settings.frames {
                    Button("Check frame and continue") {
                        checked.insert(cursor)
                        if let next = marks.first(where: { !checked.contains($0) }) { cursor = next }
                    }.buttonStyle(DeskButton(primary: true)).disabled(sampling || review.settings != settings)
                } else {
                    Button("Apply to Whole Clip") {
                        do {
                            try session.apply(review, settings: settings, checked: checked, video: video)
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    }.buttonStyle(DeskButton(primary: true)).disabled(sampling || review.settings != settings)
                }
            } else {
                if settings.look != .init() {
                    Button("Reset mix") { settings.look = .init(); issue = nil }
                        .buttonStyle(DeskButton()).disabled(progress != nil)
                }
                Button("Analyse selected frames", action: analyse)
                    .buttonStyle(DeskButton(primary: true))
                    .disabled(progress != nil || current == nil || marks.count < 2 || settings.look.strength == 0 ||
                              (needsPatch && patch == nil))
            }
        }
    }

    private func load(_ index: Int) async {
        do {
            try await Task.sleep(for: .milliseconds(100))
            let still = try await VideoReferenceCapture.preview(source: session.movie.source, index: index,
                                                                 renderer: ColorRenderer(backend: .cpu))
            try Task.checkCancellation()
            source = (index, try StillMedia.displayImage(still.rgba, width: still.width, height: still.height))
        } catch is CancellationError {
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func refresh(_ previous: MultiFrameCalibration.Review, _ values: MultiFrameCalibration.Settings) async {
        issue = nil
        guard previous.settings != values else { return }
        do {
            try await Task.sleep(for: .milliseconds(140))
            let next = try await session.remix(previous, settings: values)
            try Task.checkCancellation()
            if values == settings { review = next }
        } catch is CancellationError {
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func analyse() {
        issue = nil
        progress = Task {
            defer { progress = nil }
            do {
                let result = try await session.analyse(settings)
                try Task.checkCancellation()
                checked = []
                cursor = result.frames[0].id
                review = result
            } catch is CancellationError {
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}
