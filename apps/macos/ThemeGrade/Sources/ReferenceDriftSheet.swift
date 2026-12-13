import CoreMedia
import SwiftUI
import ThemeGradeMasks

struct ReferenceDriftButton: View {
    let video: VideoStudio
    @State private var session: ReferenceDrift?

    var body: some View {
        Button {
            do { session = try ReferenceDrift.capture(video) }
            catch { video.issue = error.localizedDescription }
        } label: {
            Label("Check colour drift…", systemImage: "waveform.path.ecg").frame(maxWidth: .infinity)
        }
        .buttonStyle(DeskButton())
        .disabled(!video.canFitCurrentFrame || video.playing || video.studio.isBusy || video.studio.primaryReference == nil)
        .help("Compare the saved grade on every indexed frame of this shot with the active reference or a paused frame.")
        .sheet(item: $session) { ReferenceDriftSheet(session: $0, video: video) }
    }
}

struct ReferenceDriftSheet: View {
    let session: ReferenceDrift
    let video: VideoStudio

    private enum Mode: String, CaseIterable {
        case reference = "Active reference"
        case anchor = "Paused frame"
        case patch = "Stable patch"
    }

    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.reference
    @State private var area: StillReferenceRectangle?
    @State private var picking = false
    @State private var work: Task<Void, Never>?
    @State private var progress = 0
    @State private var report: ReferenceDrift.Report?
    @State private var failure: String?
    @State private var limits = ReferenceDrift.Limits()
    @State private var onlyFlagged = true

    private var target: ReferenceDrift.Target? {
        switch mode {
        case .reference: .reference
        case .anchor: .anchor
        case .patch: area.map(ReferenceDrift.Target.patch)
        }
    }

    private var range: Range<Int> { session.selection.range }
    private var anchor: Int { session.movie.frame.sampleIndex + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                DeskHeader("Check colour drift", "waveform.path.ecg")
                Spacer()
                Text("Shot · frames \(range.lowerBound + 1)–\(range.upperBound)").font(Desk.mono)
            }
            if let report {
                results(report)
            } else {
                setup.disabled(work != nil)
                if work != nil {
                    ProgressView("Checking frame \(min(range.upperBound, range.lowerBound + progress + 1)) · \(progress) of \(range.count) checked",
                                 value: Double(progress), total: Double(range.count))
                }
            }
            if let failure { Text(failure).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack {
                if report != nil {
                    Button("Change target") { report = nil; failure = nil }.buttonStyle(DeskButton())
                }
                Spacer()
                Button(work == nil ? "Close" : "Cancel check") {
                    work?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction).buttonStyle(DeskButton())
                if report == nil {
                    Button("Check every frame", action: start)
                        .disabled(target == nil || work != nil)
                        .buttonStyle(DeskButton(primary: true))
                }
            }
        }
        .padding(20).frame(width: 822).background(Desk.panel).preferredColorScheme(.dark)
        .onDisappear { work?.cancel() }
        .sheet(isPresented: $picking) {
            StillReferenceRegionPicker(image: session.anchorImage, title: "Choose a stable surface on frame \(anchor)",
                                       protecting: false, initial: area) { area = $0 }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                picture(session.anchorImage, "Saved grade · frame \(anchor)", mark: mode == .patch ? area : nil)
                picture(session.referenceImage, "Active reference", mark: nil)
            }
            Picker("Compare against", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).onChange(of: mode) { failure = nil }
            if mode == .patch {
                HStack {
                    Button(area == nil ? "Mark stable patch…" : "Edit patch…") { picking = true }
                        .buttonStyle(DeskButton())
                    Text("Use a flat surface on frame \(anchor) that stays in the same place. Movement can give a false reading.")
                }
            } else {
                Text(mode == .reference
                     ? "Checks corresponding areas against the reference. For a different scene, use a paused frame whose look you approve."
                     : "Checks corresponding areas against the saved appearance of frame \(anchor). Use a stable patch for low-detail scenes.")
            }
            Text("Offline check of the saved grade. Mark cuts or set the shot range first. Unmatched frames still get a clipping check. No edits are applied.")
                .font(.callout).foregroundStyle(Desk.muted)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func picture(_ image: CGImage, _ label: String, mark: StillReferenceRectangle?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout.weight(.medium))
            GeometryReader { space in
                ZStack {
                    Desk.canvas
                    Image(decorative: image, scale: 1).resizable().scaledToFit().accessibilityLabel(label)
                    if let mark, let map = try? MaskPreviewMapping(
                        aspectFitIn: MaskViewRect(x: 0, y: 0, width: space.size.width, height: space.size.height),
                        orientedSourceWidth: image.width, orientedSourceHeight: image.height) {
                        let box = mark.displayBounds(in: map.displayBounds)
                        Rectangle().strokeBorder(.black, lineWidth: 4)
                            .overlay(Rectangle().strokeBorder(Desk.accent, lineWidth: 2))
                            .frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                    }
                }
            }.frame(height: 212)
        }.frame(maxWidth: .infinity)
    }

    private func start() {
        guard work == nil, let target else { return }
        failure = nil
        progress = 0
        work = Task {
            defer { work = nil }
            do {
                let completed = try await session.analyse(target) { progress = $0 }
                try Task.checkCancellation()
                try session.check(completed, video: video)
                onlyFlagged = completed.frames.contains { !$0.flags(limits).isEmpty }
                report = completed
            } catch is CancellationError {
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func results(_ report: ReferenceDrift.Report) -> some View {
        let flagged = report.frames.filter { !$0.flags(limits).isEmpty }
        let missing = report.frames.count(where: { $0.difference == nil })
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(mode == .reference ? "Against active reference" : "\(mode.rawValue) · frame \(anchor)")
                    .fontWeight(.medium)
                Spacer()
                Text("\(report.frames.count) checked · \(flagged.count) flagged · \(missing) unverified")
                    .foregroundStyle(flagged.isEmpty ? Desk.accent : .orange)
            }
            HStack(spacing: 22) {
                threshold("Colour limit", value: $limits.colour, values: 1...16, step: 0.5, suffix: "ab")
                threshold("Light limit", value: $limits.exposure, values: 0.05...1, step: 0.05, suffix: "EV")
                Toggle("Flagged only", isOn: $onlyFlagged)
            }
            if missing > 0 {
                Text(mode == .patch
                     ? "Unverified patches were too dark, clipped or uneven. Try a different patch."
                     : "Unverified frames had too few corresponding colours. Try another target or a stable patch.")
                    .font(.callout).foregroundStyle(.orange)
            }
            HStack {
                Text("Frame").frame(width: 58)
                Text("Time").frame(width: 80)
                Text("Colour").frame(width: 66)
                Text("Light").frame(width: 82)
                Text("Clipped").frame(width: 70)
                Text("Flags")
                Spacer()
            }.font(.callout.weight(.medium)).foregroundStyle(Desk.muted).padding(.horizontal, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if onlyFlagged && flagged.isEmpty {
                        Text("No flags at these limits.").padding()
                    }
                    ForEach(onlyFlagged ? flagged : report.frames) { frame in
                        row(frame, report)
                        Divider()
                    }
                }
            }
            .frame(height: 252).background(Desk.canvas)
            Text("Colour shows median CIELAB a*, b* distance. Light shows median brightness change in stops. Positive means brighter. Clipping covers the full frame. Check flagged frames for deliberate changes.")
                .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func threshold(_ title: String, value: Binding<Double>, values: ClosedRange<Double>,
                           step: Double, suffix: String) -> some View {
        HStack {
            Text(title).font(.callout)
            Slider(value: value, in: values, step: step).accessibilityLabel(title)
            Text("\(number(value.wrappedValue)) \(suffix)").font(Desk.mono).frame(width: 68, alignment: .trailing)
        }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    private func row(_ frame: ReferenceDrift.Reading, _ report: ReferenceDrift.Report) -> some View {
        let flags = frame.flags(limits)
        let timing = Double(frame.pts.ticks) / Double(frame.pts.timescale)
        return HStack {
            Text("\(frame.id + 1)").frame(width: 58)
            Text(number(timing) + "s").frame(width: 80)
            Text(frame.difference.map { number($0.colour) } ?? "—").frame(width: 66)
            Text(frame.difference.map { number($0.exposure) + " EV" } ?? "—").frame(width: 82)
            Text(frame.diagnostics.clippedFraction.formatted(.percent.precision(.fractionLength(2))))
                .frame(width: 70)
            Text(flags.isEmpty ? "Within limits" : flags.map(\.rawValue).joined(separator: " · "))
                .font(.caption).foregroundStyle(flags.isEmpty ? Desk.accent : .orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            Button("Go to frame") {
                do {
                    try session.go(to: frame.id, report: report, video: video)
                    dismiss()
                } catch { failure = error.localizedDescription }
            }.buttonStyle(DeskButton()).accessibilityLabel("Go to frame \(frame.id + 1)")
        }.font(Desk.mono).padding(.horizontal, 8).padding(.vertical, 4)
            .help("\(frame.difference?.samples ?? 0) usable pairs · \(frame.diagnostics.inputRangeClipped) input channels · \(frame.diagnostics.lutDomainClipped) LUT channels · \(frame.diagnostics.pixelsClipped) output pixels clipped")
    }
}
