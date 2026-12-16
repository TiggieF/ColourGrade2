import simd
import SwiftUI
import ThemeGradeContracts

struct VideoLightingControls: View {
    let video: VideoStudio
    let reviewedMask: VideoLocalGradeMask?
    var openTracking: (() -> Void)?
    @State private var settings = LightingSettings()
    @State private var useMask = false
    @State private var patch: StillReferenceRectangle?
    @State private var picking = false
    @State private var pending: LightingReview?

    private var mask: VideoLocalGradeMask? { useMask ? reviewedMask : nil }
    private var selection: LightingSelection? { video.lightingSelection(mask: mask) }

    private var needsPatch: Bool { mask == nil || settings.separateBackground }
    private var area: String {
        if settings.separateBackground { return "Subject and background · independent readings" }
        return settings.subjectOnly ? "Tracked subject · before the creative grade" : "Whole frame · pinned colours stay protected"
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("Save your reference match first. Choose a stable material on the frame whose light you want to keep.")
                    .font(.callout).foregroundStyle(Desk.muted)
                Toggle("Adapt exposure", isOn: $settings.exposure)
                Toggle("Adapt white balance", isOn: $settings.balance)
                if settings.exposure || settings.balance {
                    metering
                    Text(area).font(.caption).foregroundStyle(Desk.muted)
                    if let selection {
                        Text("Shot range \(selection.range.lowerBound + 1)–\(selection.range.upperBound)")
                            .font(Desk.mono)
                        Button("Use frame \(video.sample + 1) as anchor") { settings.anchors = [video.sample] }
                            .disabled(!video.canFitCurrentFrame)
                        if let anchor = settings.anchors.first {
                            Text("Anchor · frame \(anchor + 1)").font(.caption)
                        }
                        Button("Analyse lighting…") {
                            do {
                                try video.prepareLighting(settings: settings, patch: needsPatch ? patch : nil, mask: mask) {
                                    pending = $0
                                }
                            } catch { video.issue = error.localizedDescription }
                        }
                        .buttonStyle(DeskButton(primary: true))
                        .disabled(!video.canFitCurrentFrame || settings.anchors.isEmpty || (needsPatch && patch == nil)
                                  || selection.range.count < 2)
                        if selection.range.count < 2 {
                            Text("Choose a range or approved track covering at least two frames.").font(.caption)
                        }
                    } else {
                        Text("Pause on a frame inside the shot, selected range and reviewed region.").font(.callout)
                    }
                } else {
                    Text("Fixed per shot").font(.callout).foregroundStyle(Desk.muted)
                }
            }.padding(.top, 8)
        } label: {
            DeskHeader("Adaptive lighting · Experimental", "sun.horizon")
        }
        .disabled(video.operation != nil || video.playing)
        .onChange(of: reviewedMask?.manifestDigest) { useMask = false; settings.subjectOnly = false }
        .onChange(of: useMask) {
            settings.subjectOnly = false
            settings.separateBackground = false
            settings.anchors = []
        }
        .onChange(of: settings.subjectOnly) {
            if !settings.subjectOnly { settings.separateBackground = false }
        }
        .onChange(of: selection) {
            patch = nil
            settings.anchors = []
            pending = nil
        }
        .sheet(isPresented: $picking) {
            if let image = video.sourceFrameImage {
                StillReferenceRegionPicker(image: image,
                    title: settings.separateBackground ? "Measure stable background" : "Measure stable material",
                    protecting: false, initial: patch) {
                    patch = $0
                    settings.anchors = [video.sample]
                }
            }
        }
        .sheet(item: $pending) { review in
            LightingReviewSheet(video: video, mask: mask, review: review)
        }
    }

    @ViewBuilder private var metering: some View {
        if let reviewedMask {
            Toggle("Measure \(reviewedMask.label)", isOn: $useMask)
        }
        if useMask {
            Toggle("Correct subject separately", isOn: $settings.subjectOnly)
            if settings.subjectOnly {
                Toggle("Also adapt background", isOn: $settings.separateBackground)
                Text(settings.separateBackground
                     ? "Mark a background surface the subject never crosses. Both readings pause if either becomes unreliable."
                     : "Only the approved track changes. Adjust its tolerance during review. Pinned areas stay protected.")
                    .font(.caption).foregroundStyle(Desk.muted)
            }
        } else if let openTracking {
            Button("Track a subject…", action: openTracking)
            Text("In Protect, approve a mask, track the selected frames and review the result. Return here with the approved track selected.")
                .font(.caption).foregroundStyle(Desk.muted)
        }
        if needsPatch {
            Button(patch == nil ? (settings.separateBackground ? "Mark background patch…" : "Mark stable patch…")
                   : "Edit stable patch…") { picking = true }
                .disabled(!video.canFitCurrentFrame || video.sourceFrameImage == nil)
        }
        if settings.balance {
            Text("Use neutral materials for balance. The anchor preserves the original colour of each surface.")
                .font(.caption).foregroundStyle(Desk.muted)
        }
    }
}

private struct LightingReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let video: VideoStudio
    let mask: VideoLocalGradeMask?
    @State private var review: LightingReview
    @State private var comparison: LightingReview.Comparison?
    @State private var offset: Int
    @State private var issue: String?
    @State private var keepStart: Int?
    @State private var showBackground = false

    init(video: VideoStudio, mask: VideoLocalGradeMask?, review: LightingReview) {
        self.video = video
        self.mask = mask
        _review = State(initialValue: review)
        let values = review.proposal.corrections
        func magnitude(_ i: Int) -> Double {
            let other = review.proposal.backgroundCorrections?[i].changes ?? .zero
            return max(simd_abs(values[i].changes).max(), simd_abs(other).max())
        }
        _offset = State(initialValue: values.indices.max { magnitude($0) < magnitude($1) } ?? 0)
    }

    private var settings: LightingSettings { review.proposal.settings }
    private var corrections: [LightingCorrection] {
        if showBackground, let secondary = review.proposal.backgroundCorrections { return secondary }
        return review.proposal.corrections
    }
    private var frame: Int { review.selection.range.lowerBound + offset }
    private var current: LightingCorrection { corrections[offset] }
    private var reviewed: LightingReview.Comparison? {
        guard let comparison, comparison.reviewID == review.id, comparison.offset == offset else { return nil }
        return comparison
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskHeader("Review lighting · Experimental", "sun.horizon")
            if settings.separateBackground {
                HStack {
                    Text("Both lights applied · Pins stay fixed").foregroundStyle(Desk.muted)
                    Spacer()
                    Picker("Timeline", selection: $showBackground) {
                        Text("Subject").tag(false)
                        Text("Background").tag(true)
                    }.pickerStyle(.segmented).frame(width: 280)
                }
            } else {
                Text("Measure \(mask?.label ?? "marked patch")    ·    Correct \(settings.subjectOnly ? "subject only" : "whole frame")    ·    Pins stay fixed")
                    .foregroundStyle(Desk.muted)
            }
            HStack {
                if let reviewed {
                    picture(reviewed.before, "Saved grade", clipped: reviewed.savedClipping)
                    picture(reviewed.after, "Proposed lighting", clipped: reviewed.proposedClipping,
                            increased: reviewed.proposedClipping > reviewed.savedClipping)
                } else if issue == nil {
                    WorkspaceActivityIndicator("Preparing comparison…")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 245)
            .task(id: "\(review.id)-\(offset)") {
                do {
                    issue = nil
                    let pair = try await video.compareLighting(review, offset: offset, mask: mask)
                    try Task.checkCancellation()
                    comparison = pair
                } catch is CancellationError {
                } catch { if !Task.isCancelled { issue = error.localizedDescription } }
            }
            if let reviewed, reviewed.proposedLUTClipping > 0 || reviewed.savedLUTClipping > 0 {
                Text("Channels clipped at LUT input · \(reviewed.savedLUTClipping) saved → \(reviewed.proposedLUTClipping) proposed")
                    .font(.caption).foregroundStyle(.orange)
            }
            timeline
            edits
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Button("Reject", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if review.proposal.recipe == review.proposal.analysis.base {
                    Text("No correction to apply").foregroundStyle(Desk.muted)
                } else if !review.proposal.changesFrame(at: offset) {
                    Button("Review a changed frame") {
                        if let next = corrections.indices.first(where: { review.proposal.changesFrame(at: $0) }) {
                            offset = next
                        }
                    }
                }
                Button("Apply lighting") {
                    guard let reviewed else { return }
                    do {
                        try video.applyLighting(review, comparison: reviewed, mask: mask)
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(DeskButton(primary: true))
                    .disabled(reviewed == nil || !review.proposal.changesFrame(at: offset) ||
                              review.proposal.recipe == review.proposal.analysis.base || issue != nil)
            }
        }.padding(20).frame(width: 760)
    }

    private func picture(_ image: CGImage, _ title: String, clipped: Double, increased: Bool = false) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                if increased { Image(systemName: "exclamationmark.triangle").accessibilityLabel("More clipping") }
                Text("Preview clipped \(clipped.formatted(.percent.precision(.fractionLength(2))))")
            }.font(.caption)
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
                .accessibilityLabel("\(title), frame \(frame + 1)")
        }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Frame \(frame + 1)").font(Desk.mono)
                Text(String(format: "%+.2f EV   Warmth %+.2f   Green tint %+.2f",
                    current.changes.x, current.changes.y, current.changes.z)).font(Desk.mono)
                Spacer()
                Text(current.possibleFlicker ? "Possible flicker" : current.skipped?.rawValue ?? (settings.anchors.contains(frame) ? "Anchor" : current.limited ? "Limited" : "Measured"))
            }
            Canvas { context, size in
                let scale = size.width / Double(corrections.count)
                var paths = [Path(), Path(), Path()]
                for (i, point) in corrections.enumerated() {
                    let x = Double(i) * scale
                    if point.needsReview {
                        let stripe = CGRect(x: x, y: 0, width: max(1, scale), height: size.height)
                        context.fill(Path(stripe), with: .color(point.possibleFlicker ? .purple.opacity(0.5) : point.skipped != nil ? .red.opacity(0.24) : .orange.opacity(0.22)))
                    }
                    for channel in 0..<3 {
                        let span = channel == 0 ? max(settings.maxEV, 1) : 1
                        let y = size.height * (0.5 - 0.45 * point.changes[channel] / span)
                        let p = CGPoint(x: x + scale / 2, y: y)
                        if i == 0 { paths[channel].move(to: p) } else { paths[channel].addLine(to: p) }
                    }
                }
                for channel in 0..<3 where channel == 0 ? settings.exposure : settings.balance {
                    let colour: Color = [.blue, .orange, .green][channel]
                    context.stroke(paths[channel], with: .color(colour), lineWidth: 1.6)
                }
                context.fill(Path(CGRect(x: (Double(offset) + 0.5) * scale, y: 0, width: 1, height: size.height)), with: .foreground)
            }.frame(height: 58).background(.quaternary)
            Slider(value: Binding(get: { Double(offset) }, set: { offset = Int($0) }),
                   in: 0...Double(corrections.count - 1), step: 1)
                .accessibilityLabel("Review source frame").accessibilityValue("\(frame + 1)")
            HStack {
                Text("Exposure").foregroundStyle(.blue)
                Text("Warmth").foregroundStyle(.orange)
                Text("Green tint").foregroundStyle(.green)
                Spacer()
                if corrections.contains(where: \.possibleFlicker) {
                    Label("Possible flicker", systemImage: "waveform.path.ecg")
                        .help("Brightness or a measured colour ratio reverses by at least 0.10 stops within 125 ms. These readings are left out of the correction unless anchored. Check for motion or an intentional flash.")
                }
                Text("\(corrections.filter(\.limited).count) limited · \(corrections.filter { $0.skipped != nil }.count) skipped")
                Button("Next warning") {
                    if let index = (1...corrections.count).map({ (offset + $0) % corrections.count })
                        .first(where: { corrections[$0].needsReview }) { offset = index }
                }.disabled(!corrections.contains(where: \.needsReview))
            }.font(.caption)
        }
    }

    private var edits: some View {
        VStack(spacing: 8) {
            if settings.subjectOnly {
                HStack {
                    Text(String(format: "Subject tolerance %.2f stops", settings.subjectTolerance))
                        .accessibilityHidden(true)
                    Slider(value: setting(\.subjectTolerance), in: 0...0.25, step: 0.01)
                        .accessibilityLabel("Subject tolerance")
                        .accessibilityValue("\(settings.subjectTolerance.formatted()) stops")
                    Text("Correct only drift beyond this amount.").font(.caption)
                }.help("Allow this much difference in brightness and red/green or blue/green ratios from the anchor before correcting it.")
            }
            HStack {
                Text("Responsive").accessibilityHidden(true)
                Slider(value: setting(\.steadiness), in: 0...1, step: 0.05)
                    .accessibilityLabel("Light steadiness")
                    .accessibilityValue("\(settings.steadiness.formatted(.percent)), from responsive to steady")
                Text("Steady").accessibilityHidden(true)
            }.help("Responsive follows shorter changes of light. Steady holds through them and follows only lasting ones.")
            HStack {
                Text("Strength \(Int((settings.strength * 100).rounded()))%")
                    .accessibilityHidden(true)
                Slider(value: setting(\.strength), in: 0...1, step: 0.05)
                    .accessibilityLabel("Lighting correction strength")
                    .accessibilityValue(settings.strength.formatted(.percent))
                if settings.exposure {
                    Text(String(format: "Limit %.2f EV", settings.maxEV))
                        .accessibilityHidden(true)
                    Slider(value: setting(\.maxEV), in: 0.25...2, step: 0.25)
                        .accessibilityLabel("Maximum exposure correction")
                        .accessibilityValue("\(settings.maxEV.formatted()) stops")
                }
            }
            HStack {
                Button(settings.anchors.contains(frame) ? "Remove anchor" : "Add anchor") {
                    edit {
                        if $0.anchors.contains(frame) { $0.anchors.remove(frame) }
                        else { $0.anchors.insert(frame); $0.keep.remove(frame) }
                    }
                }.disabled(current.skipped == .mixed || current.skipped == .animated || current.skipped == .hidden)
                Button(keepStart.map { "Keep lighting from \($0 + 1) to here" } ?? "Start Keep lighting") {
                    if let start = keepStart {
                        let kept = min(start, frame)...max(start, frame)
                        edit { $0.keep.formUnion(kept); $0.anchors.subtract(kept) }
                        keepStart = nil
                    } else { keepStart = frame }
                }
                Button("Clear exclusions") {
                    keepStart = nil
                    edit { $0.keep = [] }
                }.disabled(settings.keep.isEmpty && keepStart == nil)
                Spacer()
                Text("\(settings.anchors.count) anchors · \(settings.keep.count) kept").font(.caption)
            }
        }
    }

    private func setting(_ key: WritableKeyPath<LightingSettings, Double>) -> Binding<Double> {
        Binding(get: { settings[keyPath: key] }, set: { value in edit { $0[keyPath: key] = value } })
    }

    private func edit(_ change: (inout LightingSettings) -> Void) {
        var next = settings
        change(&next)
        do { review = try review.editing(next); issue = nil }
        catch { issue = error.localizedDescription }
    }
}
