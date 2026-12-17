import AppKit
import SwiftUI
import ThemeGradeCore

struct CalibrateLookButton: View {
    let studio: Studio
    let video: VideoStudio?
    @State private var snapshot: LookCalibration?
    @State private var failure: String?

    var body: some View {
        Button {
            do {
                failure = nil
                snapshot = try LookCalibration.capture(studio, video: video)
            } catch { failure = error.localizedDescription }
        } label: {
            Label("Full Look Match…", systemImage: "eyedropper.halffull").frame(maxWidth: .infinity)
        }
        .buttonStyle(DeskButton())
        .disabled(studio.isBusy || studio.importing != nil ||
                  !(video?.canFitCurrentFrame ?? (studio.canFitStillReference && studio.activeCandidate == nil)))
        .sheet(item: $snapshot) { request in
            LookCalibrationSheet(request: request, studio: studio, video: video)
        }
        if let failure { Text(failure).font(.callout).foregroundStyle(.orange) }
        DeskHint(video == nil
                 ? "A more thorough match you can review, with separate colour and tone controls."
                 : "Learn one look from this frame for the whole clip. Existing lighting changes stay.")
    }
}

struct LookCalibrationSheet: View {
    let request: LookCalibration
    let studio: Studio
    let video: VideoStudio?
    @Environment(\.dismiss) private var dismiss
    @State private var paletteOnly = false
    @State private var settings = LookCalibration.Settings()
    @State private var fit: LookCalibration.Fit?
    @State private var fittedPlan: Plan?
    @State private var review: LookCalibration.Review?
    @State private var failure: String?
    @State private var saving = false
    @State private var editingGuide = false
    @State private var keeping: [UUID: LookCalibration.AreaColours] = [:]

    /// What the match itself depends on. Changing the mix only needs a new preview.
    private struct Plan: Equatable {
        let paletteOnly: Bool
        let keeping: [UUID: LookCalibration.AreaColours]
    }
    private var plan: Plan { Plan(paletteOnly: paletteOnly, keeping: keeping) }
    /// True while the match is being solved again for a new choice. The last one stays on screen.
    private var isPlanning: Bool { fittedPlan != plan && failure == nil }

    private var ready: Bool {
        guard let review, fittedPlan == plan, review.settings == settings,
              failure == nil, !saving, !editingGuide, review.recipe != request.base else { return false }
        return settings.strength > 0 && (settings.mix.tone > 0 || settings.mix.colour > 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DeskHeader("Full Look Match", "eyedropper.halffull")
                if let movie = request.movie {
                    Text("Frame \(movie.frame.sampleIndex + 1) → Whole clip").foregroundStyle(Desk.muted)
                }
                Spacer()
                Picker("Method", selection: $paletteOnly) {
                    Text("Automatic").tag(false)
                    Text("Palette only").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 235)
            }
            if let fit, fittedPlan?.paletteOnly == paletteOnly {
                CalibrationComparison(fit: fit, review: review, updating: (isPlanning || review?.settings != settings) && failure == nil,
                                      sampling: editingGuide || !settings.mix.guides.isEmpty || settings.mix.protectedColour != nil)
                    .task(id: PreviewKey(settings: settings, plan: fittedPlan)) { await refresh(fit, using: settings) }
                description(fit)
            } else {
                ZStack {
                    Desk.canvas
                    if failure == nil {
                        WorkspaceActivityIndicator("Analysing the reference…")
                    } else {
                        Text("No grade applied").foregroundStyle(Desk.muted)
                    }
                }.frame(height: 322)
            }
            Divider()
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    DeskCaption("Mix")
                    slider("Strength", $settings.strength)
                    slider("Colour", $settings.mix.colour)
                    slider("Tone", $settings.mix.tone)
                    LocalContrastButton(settings: $settings, estimate: fit?.matchedDetail)
                }
                VStack(alignment: .leading, spacing: 10) {
                    DeskCaption("Protection")
                    slider("Retain skin tones", $settings.mix.skinRetention)
                    protection
                    if settings.mix.protectedColour != nil {
                        slider("Tolerance", $settings.mix.tolerance)
                    }
                    Text("Warm hues can overlap. Pin a region in Protect for precise control.")
                        .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
                }
                CalibrationGuideEditor(mix: $settings.mix, sampling: $editingGuide)
            }.disabled(fit == nil || saving)
            if let fit, fittedPlan?.paletteOnly == paletteOnly, !fit.areas.isEmpty {
                ProtectedAreaCosts(areas: fit.areas, names: studio.protectionLabels, choices: $keeping, isWorking: isPlanning)
                    .disabled(saving)
            }
            if request.base.globalLUT != nil {
                Text("This replaces the current LUT. Sample colours before that LUT. Undo restores the previous grade.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let failure { Text(failure).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack {
                Button("Reset mix") { settings = .init() }.buttonStyle(DeskButton()).disabled(editingGuide || settings == .init())
                if let review, review.settings == settings {
                    let count = review.diagnostics.lutDomainClipped
                    let clipped = review.diagnostics.clippedFraction.formatted(.percent.precision(.fractionLength(2)))
                    Text("Preview · \(count.formatted()) channels clipped at LUT input · \(clipped) pixels at output")
                        .font(Desk.mono).foregroundStyle(Desk.muted)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(DeskButton())
                Button(request.movie == nil ? "Apply to Photo" : "Apply to Whole Clip") {
                    guard let review, ready else { return }
                    saving = true
                    do {
                        try request.apply(review, settings: settings, studio: studio, video: video)
                        dismiss()
                    } catch {
                        failure = error.localizedDescription
                        saving = false
                    }
                }.buttonStyle(DeskButton(primary: true)).disabled(!ready)
            }
        }
        .padding(20).frame(width: 884).background(Desk.panel).preferredColorScheme(.dark)
        .task(id: plan) {
            let wanted = plan
            failure = nil
            if fittedPlan?.paletteOnly != wanted.paletteOnly {
                if settings.detailMode == .matched { settings.detailMode = .off }
                review = nil
                fit = nil
                fittedPlan = nil
            }
            do {
                let result = try await request.fit(paletteOnly: wanted.paletteOnly, keeping: wanted.keeping)
                try Task.checkCancellation()
                review = nil
                fit = result
                fittedPlan = wanted
            } catch is CancellationError {
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private struct PreviewKey: Equatable {
        let settings: LookCalibration.Settings
        let plan: Plan?
    }

    private func refresh(_ fit: LookCalibration.Fit, using values: LookCalibration.Settings) async {
        failure = nil
        do {
            if review != nil { try await Task.sleep(for: .milliseconds(95)) }
            let next = try await request.review(fit, settings: values)
            try Task.checkCancellation()
            if settings == values { review = next }
        } catch is CancellationError {
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    @ViewBuilder private func description(_ fit: LookCalibration.Fit) -> some View {
        HStack(spacing: 9) {
            Text(fit.viewpoint ? "Aligned viewpoint" : fit.method.title).fontWeight(.semibold).foregroundStyle(Desk.accent)
            switch fit.method {
            case let .aligned(_, _, count, before, after):
                Text("Checked on \(count.formatted()) withheld pixels · Median ΔE76 \(before.formatted(.number.precision(.fractionLength(1)))) → \(after.formatted(.number.precision(.fractionLength(1)))) before mix and region edits")
            case .palette:
                Text(paletteOnly ? "Matching shadows, midtones and highlights by tone."
                     : "No reliable alignment. Estimated the look from shadows, midtones and highlights.")
            }
        }.font(.callout).foregroundStyle(Desk.muted)
    }

    private func slider(_ label: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 7) {
            Text(label).font(.callout)
            Slider(value: value, in: 0...1).accessibilityLabel(label)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .font(Desk.mono).frame(width: 37, alignment: .trailing)
        }.frame(maxWidth: .infinity)
    }

    private var protection: some View {
        HStack {
            Toggle("Protect a colour", isOn: Binding(get: { settings.mix.protectedColour != nil }, set: {
                settings.mix.protectedColour = $0 ? SIMD3(0.08, 0.50, 0.90) : nil
            })).toggleStyle(DeskToggle())
            if settings.mix.protectedColour != nil {
                well("Protected colour", rgb: settings.mix.protectedColour) { settings.mix.protectedColour = $0 }
            }
        }
    }

    private func well(_ name: String, rgb: SIMD3<Double>?, set: @escaping (SIMD3<Double>) -> Void) -> some View {
        ColorPicker(name, selection: Binding(get: {
            let c = rgb ?? .zero
            return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
        }, set: { value in
            guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
            func unit(_ x: CGFloat) -> Double { Double(min(1, max(0, x))) }
            set(SIMD3(unit(color.redComponent), unit(color.greenComponent), unit(color.blueComponent)))
        }), supportsOpacity: false).labelsHidden().accessibilityLabel(name)
    }
}

/// What each protected area asks of the match, and what that costs (N15).
struct ProtectedAreaCosts: View {
    let areas: [LookCalibration.AreaCost]
    let names: [UUID: String]
    @Binding var choices: [UUID: LookCalibration.AreaColours]
    let isWorking: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DeskCaption("Protected areas")
            ForEach(Array(areas.enumerated()), id: \.element.id) { index, area in
                let name = "\(index + 1) · \(names[area.id] ?? "Area")"
                HStack(spacing: 10) {
                    Text(name).font(.callout).lineLimit(1).frame(width: 150, alignment: .leading)
                    Picker(name, selection: Binding(get: { choices[area.id] ?? .thisArea }, set: { choices[area.id] = $0 })) {
                        ForEach(LookCalibration.AreaColours.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 215).accessibilityLabel("Area \(name)")
                    Text(isWorking ? "Working it out…" : Self.price(area)).font(.callout).foregroundStyle(Desk.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            Text("Protected areas always stay as they are. Keeping an area’s colours everywhere also avoids a visible edge around it, but the same colours elsewhere then change less. The cost is how much further the match ends up from the reference (ΔE76).")
                .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    static func price(_ area: LookCalibration.AreaCost) -> String {
        let cost = max(0, area.cost).formatted(.number.precision(.fractionLength(1)))
        if area.colours == .thisArea { return "Keeping its colours exact everywhere would cost \(cost)." }
        return "Keeping its colours \(area.colours == .exact ? "exact" : "close") everywhere costs \(cost)."
    }
}

struct CalibrationComparison: View {
    let fit: LookCalibration.Fit
    let review: LookCalibration.Review?
    let updating: Bool
    let sampling: Bool

    /// Each listed area takes a row, so the pictures give up that height and the sheet still fits a small screen.
    private var height: CGFloat { 300 - 32 * CGFloat(max(0, fit.areas.count - 1)) }

    var body: some View {
        HStack(spacing: 8) {
            frame(sampling ? fit.input : fit.saved, title: sampling ? "LUT input · sample here" : "Saved grade")
            frame(review?.proposed, title: "Calibrated", primary: true)
            frame(fit.reference, title: "Reference")
        }
    }

    private func frame(_ image: CGImage?, title: String, primary: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(primary ? Desk.accent : .white)
            ZStack {
                Desk.canvas
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .accessibilityLabel(title)
                }
                if primary && updating {
                    WorkspaceActivityIndicator().padding(10).background(.ultraThinMaterial, in: Circle())
                }
            }.frame(maxWidth: .infinity).frame(height: height).clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }
}

struct LocalContrastButton: View {
    @Binding var settings: LookCalibration.Settings
    let estimate: LocalContrast?
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Label("Local contrast · " + settings.detailMode.rawValue, systemImage: "circle.lefthalf.filled")
        }.buttonStyle(DeskButton()).popover(isPresented: $showing) {
            ContrastControls(settings: $settings, estimate: estimate)
        }
    }
}

struct ContrastControls: View {
    @Binding var settings: LookCalibration.Settings
    let estimate: LocalContrast?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskCaption("Local contrast")
            Picker("Local contrast", selection: $settings.detailMode) {
                ForEach(LookCalibration.DetailMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode).disabled(mode == .matched && estimate == nil)
                }
            }.labelsHidden().pickerStyle(.segmented)
            if settings.detailMode == .manual {
                channel("Shadows", $settings.manualDetail.shadows)
                channel("Midtones", $settings.manualDetail.midtones)
                channel("Highlights", $settings.manualDetail.highlights)
                if let estimate {
                    Button("Start from match") { settings.manualDetail = estimate }.buttonStyle(DeskButton())
                }
            } else if let estimate {
                Text("From aligned texture after the full colour fit")
                HStack {
                    value("Shadows", estimate.shadows)
                    value("Midtones", estimate.midtones)
                    value("Highlights", estimate.highlights)
                }
            } else {
                Text("Too little aligned texture to match. Use Manual to adjust fine detail.")
            }
            Text("Applies before region locks. Export as a rendered photo or movie. A .cube file cannot store local contrast.")
                .foregroundStyle(Desk.muted).font(.caption)
        }.fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(width: 325).preferredColorScheme(.dark)
    }

    private func channel(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(label).frame(width: 75, alignment: .leading)
            Slider(value: value, in: -0.65...0.85, step: 0.01).accessibilityLabel(label)
            Text(percent(value.wrappedValue)).font(Desk.mono).frame(width: 43, alignment: .trailing)
        }
    }

    private func value(_ label: String, _ number: Double) -> some View {
        VStack {
            Text(label).font(.caption).foregroundStyle(Desk.muted)
            Text(percent(number)).font(Desk.mono)
        }.frame(maxWidth: .infinity)
    }

    private func percent(_ number: Double) -> String {
        number.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)))
    }
}
