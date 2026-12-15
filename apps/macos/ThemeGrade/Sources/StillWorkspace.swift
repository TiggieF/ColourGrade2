import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence
import ThemeGradePlanning

struct StillWorkspace: View {
    @Bindable var studio: Studio
    let video: VideoStudio
    @Environment(WorkspaceUI.self) private var ui
    @AppStorage(Preference.experimental) private var experimental = false
    @State private var showSafeArea = false
    @State private var showsOtherMatches = false

    private var compareReference: Bool {
        get { ui.sideBySide }
        nonmutating set { ui.sideBySide = newValue }
    }

    private var activeExample: CGImage? {
        guard let id = studio.activeCandidate, studio.candidates.contains(where: { $0.gradeID == id }) else { return nil }
        return studio.comparisonRequest?.exampleImage
    }

    private var comparisonTarget: CGImage? { activeExample ?? studio.referenceImage }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                if studio.asset != nil {
                    WorkflowSteps(studio: studio)
                    Divider()
                    viewerControls
                }
                viewer
                if studio.liveMatchGradeID != nil && !studio.candidates.isEmpty {
                    matchTray
                } else if !studio.candidates.isEmpty {
                    candidateTray
                }
                if ui.stillScopes, let result = studio.resultImage {
                    Divider()
                    ScopeStrip(image: result, reference: comparisonTarget,
                               label: studio.bypass ? "Bypass" : "Result",
                               sourceRegion: activeExample == nil ? studio.stillSourceRegion : nil,
                               referenceRegion: activeExample == nil ? studio.stillReferenceRegion : nil,
                               showsScore: studio.hasMatchedStill)
                }
            }.frame(minWidth: 414, maxWidth: .infinity, maxHeight: .infinity)
            // The start screen already explains the steps, so the inspector waits for something to work on (N10).
            if ui.showsInspector && studio.asset != nil {
                inspector.frame(minWidth: 305, idealWidth: 332, maxWidth: 362)
            }
        }
        .onChange(of: studio.clip?.id) { compareReference = false }
        // A fresh match is easiest to judge beside the reference, or against the original when there is none.
        .onChange(of: studio.comparisonSerial, initial: true) { _, serial in
            guard serial != ui.shownComparisonSerial else { return }
            ui.shownComparisonSerial = serial
            guard studio.comparisonRequest != nil, !studio.candidates.isEmpty else { return }
            if comparisonTarget != nil {
                if studio.fullResolution { studio.showPixels(false) }
                compareReference = true
            } else {
                studio.viewerMode = .split
            }
        }
        .onChange(of: activeExample != nil) {
            compareReference = activeExample != nil
            if !compareReference && studio.viewerMode == .reference && comparisonTarget == nil { studio.viewerMode = .result }
        }
        .onChange(of: studio.primaryReference?.id) {
            compareReference = studio.referenceImage != nil && studio.resultImage != nil
            if compareReference {
                studio.viewerMode = .result
                if studio.fullResolution { studio.showPixels(false) }
            }
        }
        .onChange(of: studio.viewerMode) { if studio.viewerMode != .result { compareReference = false } }
    }

    private var modePicker: some View {
        Picker("Viewer", selection: Binding(get: { compareReference ? "Pair" : studio.viewerMode.rawValue },
                                            set: { selectView($0) })) {
            Text("Original").tag("Original")
            Text("Before / After").tag("Split")
            Text("Result").tag("Result")
            if comparisonTarget != nil {
                Text("Reference").tag("Reference")
                Text("Side by Side").tag("Pair")
            }
            if studio.approvedExampleImage != nil { Text("Example").tag("Approved Example") }
        }.labelsHidden().accessibilityLabel("Viewer")
        .tint(Desk.accent)
    }

    private var previewLabel: String {
        if studio.bypass { return "Bypass" }
        if studio.pendingStillRegionFit != nil { return "Regional match · preview" }
        if studio.isPreviewingLiveMatch, let live = studio.liveMatch {
            return LiveMatch.label(live.label, strength: studio.strength) + " · preview"
        }
        if let id = studio.activeCandidate {
            let title = studio.candidates.first { $0.gradeID == id }?.label ?? studio.versions.first { $0.id == id }?.label
            return (title ?? "Grade") + " · preview"
        }
        return "Result"
    }

    private var viewerControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    modePicker.pickerStyle(.segmented).fixedSize()
                    modePicker.pickerStyle(.menu).fixedSize()
                }
                // A segment added to an existing control takes the system accent instead of the tint,
                // so build the control again whenever its segments change.
                .id("\(comparisonTarget != nil)-\(studio.approvedExampleImage != nil)")
                Spacer(minLength: 0)
                Button { ui.stillScopes.toggle() } label: { Image(systemName: "chart.bar.xaxis") }
                    .buttonStyle(DeskButton(selected: ui.stillScopes))
                    .help("Show or hide the colour readout").accessibilityLabel("Colour readout")
                    .accessibilityValue(ui.stillScopes ? "Shown" : "Hidden")
                Menu(studio.fullResolution ? "100%" : "Fit") {
                    Button("Fit to Window") { studio.showPixels(false) }
                    Button("Actual Pixels (100%)") { compareReference = false; studio.showPixels(true) }
                    Toggle("Show Phone Safe Area", isOn: $showSafeArea).disabled(compareReference)
                }.menuStyle(.borderlessButton).fixedSize().help("Zoom")
            }.padding(.horizontal, 13).frame(height: 48)
            if studio.bypass || studio.activeCandidate != nil || studio.pendingStillRegionFit != nil {
                HStack {
                    Label(previewLabel, systemImage: "eye").lineLimit(1)
                        .font(.caption).foregroundStyle(Desk.accent)
                    Spacer()
                    // A match preview ends with Keep Match or Discard in the tray, so it has no second way back (N11).
                    if !studio.isPreviewingLiveMatch || studio.bypass { backToCurrent }
                }.padding(.horizontal, 14).padding(.bottom, 9)
            }
        }
    }

    private var backToCurrent: some View {
                    Button("Back to Current Grade") {
                        if studio.bypass { studio.toggleBypass() }
                        studio.discardStillRegionFit()
                        studio.cancelDraft()
                        studio.viewerMode = .result
                    }.buttonStyle(.plain).foregroundStyle(Desk.accent)
    }

    private func selectView(_ name: String) {
        compareReference = name == "Pair"
        if compareReference && studio.fullResolution { studio.showPixels(false) }
        studio.viewerMode = Studio.ViewerMode(rawValue: name) ?? .result
    }

    private var viewer: some View {
        GeometryReader { canvas in
            ZStack {
                Desk.canvas
                if studio.asset == nil {
                    StartGrading(studio: studio, video: video)
                } else if compareReference, let ref = comparisonTarget, let result = studio.resultImage {
                    ReferenceComparison(reference: ref, result: result, resultLabel: studio.bypass ? "Bypass" : "Result")
                } else if studio.resultImage != nil || (studio.viewerMode == .reference && comparisonTarget != nil) ||
                    (studio.viewerMode == .approvedExample && studio.approvedExampleImage != nil) {
                    switch studio.viewerMode {
                    case .original: viewerPhoto(studio.originalImage)
                    case .result: viewerPhoto(studio.resultImage)
                    case .reference: viewerPhoto(comparisonTarget)
                    case .approvedExample: viewerPhoto(studio.approvedExampleImage)
                    case .split:
                        if let original = studio.originalImage, let result = studio.resultImage {
                            viewerPhoto(result, comparison: .init(original: original, fraction: studio.comparisonPosition))
                            VStack {
                                Spacer()
                                Slider(value: $studio.comparisonPosition, in: 0...1)
                                    .accessibilityLabel("Before and after divider")
                                    .accessibilityValue(Text("\(Int((studio.comparisonPosition * 100).rounded())) percent"))
                                    .frame(maxWidth: 220)
                                    .padding(12)
                            }
                        } else {
                            viewerPhoto(studio.resultImage ?? studio.originalImage)
                        }
                    }
                    if ui.stillPage == .protect, ui.showsInspector, !studio.fullResolution,
                       studio.viewerMode == .result || studio.viewerMode == .original,
                       let shown = studio.viewerMode == .result ? studio.resultImage : studio.originalImage {
                        ProtectionSuggestionOutlines(suggestions: studio.currentProtectionSuggestions,
                                                     imageWidth: shown.width, imageHeight: shown.height)
                    }
                    if studio.preparingStillPreview {
                        VStack {
                            HStack {
                                ProgressView("Updating preview…").controlSize(.small)
                                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                                Spacer()
                            }
                            Spacer()
                        }.padding(10).allowsHitTesting(false)
                    }
                    if showSafeArea {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                            .frame(width: min(canvas.size.width * 0.8, canvas.size.height * 9 / 16), height: canvas.size.height * 0.88)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                } else if studio.preparingStillPreview {
                    ProgressView("Preparing preview…")
                } else if studio.photo != nil {
                    Button("Retry preview") { studio.perform { _ in try studio.renderViewer() } }
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "link.badge.plus").font(.largeTitle).foregroundStyle(Desk.muted)
                        Text("The source file is unavailable.").font(.title3)
                        Button("Locate Original…") { studio.relink() }.buttonStyle(DeskButton(primary: true))
                    }
                }
            }
        }
    }

    @ViewBuilder private func viewerPhoto(_ image: CGImage?, comparison: StillPreview.Comparison? = nil) -> some View {
        if let image {
            let preview = StillPreview(image: image, sourcePixels: studio.fullResolution, comparison: comparison)
            if studio.fullResolution {
                ScrollView([.horizontal, .vertical]) {
                    preview
                }
                .defaultScrollAnchor(.center)
            } else {
                preview
            }
        }
    }

    private var inspector: some View {
        @Bindable var ui = ui
        return VStack(spacing: 0) {
            ToolTabs(selection: $ui.stillPage).disabled(studio.asset == nil)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if studio.asset == nil {
                        MatchGuide()
                    } else {
                        switch ui.stillPage {
                        case .adjust: adjustments
                        case .match: referenceControls
                        case .protect: StillReferenceRegionControls(studio: studio, protection: true)
                        case .history, .shots: history
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.id(ui.stillPage)
        }.background(Desk.panel)
    }

    private var adjustments: some View {
        Group {
            HStack {
                DeskHeader("Adjustments", "slider.horizontal.3")
                Spacer()
                Button(studio.bypass ? "Show Grade" : "Hide Grade") { studio.toggleBypass() }
                    .help("Compare with the original while you hold the grade aside")
                Button("Reset") { studio.reset() }.help("Remove all adjustments. Undo brings them back.")
                HelpLink(.adjust)
            }
            DeskHint("Each change is saved as a new version when you let go of a slider.")
            if let grade = studio.workingVersion { Text("Current: \(grade.label)").font(.caption).foregroundStyle(Desk.muted) }
            controls("Exposure", \.exposureEV, in: -4...4, unit: " EV")
            controls("Warmth", \.warmth, in: -1...1)
            controls("Tint", \.tint, in: -1...1)
            controls("Contrast", \.contrast, in: 0.5...1.5)
            controls("Saturation", \.saturation, in: 0...2)
            DisclosureGroup("Tone Curve") {
                ForEach(0..<5) { index in
                    adjustment("Point \(index + 1)", value: studio.visibleOps.curve[index], bounds: 0...1) {
                        let n = $0
                        studio.edit { ops in
                            let lower = index == 0 ? 0 : ops.curve[index - 1]
                            let upper = index == 4 ? 1 : ops.curve[index + 1]
                            ops.curve[index] = min(upper, max(lower, n))
                        }
                    }
                }
            }
            DisclosureGroup("Split Tone") {
                ForEach(0..<3) { index in
                    let channel = ["Red", "Green", "Blue"][index]
                    adjustment("Shadow " + channel, value: studio.visibleOps.shadowRGB[index], bounds: -0.1...0.1) { value in
                        studio.edit { $0.shadowRGB[index] = value }
                    }
                    adjustment("Highlight " + channel, value: studio.visibleOps.highlightRGB[index], bounds: -0.1...0.1) { value in
                        studio.edit { $0.highlightRGB[index] = value }
                    }
                }
            }
            HStack {
                Button("Apply a LUT File…") { studio.importLUT() }.help("Apply a .cube 3D LUT to this photo")
                if studio.recipe?.globalLUT != nil { Button("Remove LUT") { studio.removeLUT() } }
            }
            if let lookup = (studio.draft ?? studio.recipe)?.globalLUT {
                adjustment("LUT Strength", value: lookup.strength, bounds: 0...1, set: studio.setLUTStrength)
            }
        }.disabled(studio.recipe == nil || studio.photo == nil)
    }

    private func controls(
        _ label: String, _ key: WritableKeyPath<OpsV1, Double>, in range: ClosedRange<Double>, unit: String = ""
    ) -> some View {
        adjustment(label, value: studio.visibleOps[keyPath: key], bounds: range, unit: unit) { value in
            studio.edit { $0[keyPath: key] = value }
        }
    }

    private func adjustment(
        _ label: String, value: Double, bounds: ClosedRange<Double>, unit: String = "", set: @escaping (Double) -> Void
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(value.formatted(.number.precision(.fractionLength(2))) + unit)
                    .font(Desk.mono).foregroundStyle(Desk.accent)
            }.font(.subheadline)
            Slider(value: Binding(get: { value }, set: { set($0) }), in: bounds, onEditingChanged: { dragging in
                if !dragging { studio.commitDraft(label: label) }
            }).accessibilityLabel(label)
                .accessibilityValue(value.formatted(.number.precision(.fractionLength(2))) + unit)
        }
    }

    private var referenceControls: some View {
        Group {
            ReferenceControls(studio: studio, targetScope: "Whole photo") { matchActions }
            ReferenceOptions(studio: studio) {
                if studio.photo != nil {
                    Divider()
                    StillReferenceRegionControls(studio: studio)
                }
            }
        }
    }

    @ViewBuilder private var matchActions: some View {
        let usesEnhancedFit = studio.facets.contains(.shadowColour) || studio.recipe?.hasSpatialEdits == true
        Button {
            studio.fitSelectedReference()
        } label: {
            Label("Match to Reference", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
        }
        .buttonStyle(DeskButton(primary: true))
        .disabled(!studio.canFitStillReference || studio.pendingStillRegionFit != nil)
        .help(studio.matchUnavailableReason ?? "Match the whole photo to the selected reference at this strength")
        if let reason = studio.matchUnavailableReason, studio.reference != nil {
            DeskHint(reason)
        }
        if usesEnhancedFit {
            DeskHint("Uses the experimental look match because shadow colour or local edits are in use.")
        }
        DisclosureGroup(isExpanded: $showsOtherMatches) {
            VStack(alignment: .leading, spacing: 10) {
                CalibrateLookButton(studio: studio, video: nil)
                Button("Compare Treatments") { studio.compareTreatments() }
                    .buttonStyle(DeskButton()).disabled(!studio.canCompareTreatments)
                DeskHint("See other treatments beside your current grade and keep the one you prefer.")
                if experimental && !usesEnhancedFit {
                    Button("Look Match (Experimental)") { studio.fitSelectedReference(version: .enhanced) }
                        .buttonStyle(DeskButton()).disabled(!studio.canFitStillReference)
                }
            }.padding(.top, 8)
        } label: {
            Text("Other ways to match").font(.system(size: 13, weight: .semibold))
        }
    }

    private func approvedOutcomes(_ outcomes: [ApprovedOutcomeDetails], emptyMessage: String) -> some View {
        ApprovedOutcomesView(studio: studio, outcomes: outcomes, themeName: studio.currentTheme?.name ?? "Unavailable",
                             emptyMessage: emptyMessage) { outcome, resultAvailable in
            HStack {
                if outcome.source?.mediaKind == .still {
                    Button("Replay") { studio.replayExample(outcome.example) }
                        .disabled(outcome.grade == nil || studio.isBusy)
                }
                Button("Adapt") { studio.fitApprovedExample(outcome.example) }
                    .disabled(!resultAvailable || !studio.canFitStillReference)
            }
        }
    }

    private var history: some View {
        Group {
            HStack {
                DeskHeader("Approve and teach", "checkmark.seal")
                Spacer()
                HelpLink(.decisions)
            }
            Button("Approve") { studio.approveWorking() }
                .buttonStyle(DeskButton(primary: studio.approveIsProminent))
                .disabled(!studio.canReviewStillGrade)
                .help(studio.hasSavedGrade ? "Mark the current version as final for this photo"
                      : "The current version is the original. Approve it if it needs no grade.")
            DeskHint("Marks the current version as final for this photo. Saving or exporting never approves.")
            Button("Teach This Theme…") { ui.confirmTeach = true }.buttonStyle(DeskButton())
                .disabled(studio.isBusy || !studio.canReviewStillGrade)
            DeskHint("Approves this version and adds the photo and its result to \(studio.currentTheme?.name ?? "the current theme") as an example for future matches.")
            Divider()
            DeskHeader("Versions", "clock.arrow.circlepath")
            DeskHint("Every change is kept. Click a version to preview it.")
            VersionHistory(studio: studio)
            Divider()
            if studio.approvedOutcomes.isEmpty {
                DeskHeader("Theme examples", "bookmark")
                DeskHint("Teach This Theme adds this photo and its result as an example. Examples appear here, and future matches in this theme use them.")
            } else {
                HStack {
                    DeskHeader("Theme examples", "bookmark")
                    Spacer()
                    Button("Find Similar") { studio.suggestExamples() }.disabled(studio.photo == nil || studio.isBusy)
                        .help("Show the examples closest to this photo first")
                }
                DeskHint("Photos you taught \(studio.currentTheme?.name ?? "this theme"). Adapt one to give this photo the same look.")
                Button("Preview Closest Example") { studio.suggestExamples(previewClosest: true) }
                    .buttonStyle(DeskButton()).disabled(!studio.canFitStillReference)
            }
            if studio.approvedOutcomes.isEmpty {
                EmptyView()
            } else if let ranked = studio.relevantOutcomeIDs {
                Button("Show All Examples") { studio.relevantOutcomeIDs = nil }
                approvedOutcomes(ranked.compactMap { id in studio.approvedOutcomes.first { $0.id == id } },
                                 emptyMessage: "No similar examples.")
            } else {
                approvedOutcomes(studio.approvedOutcomes, emptyMessage: "No examples in this theme yet. Use Teach This Theme to add one.")
            }
        }
    }

    /// One decision for a match: the strength to keep it at, Discard or Keep Match (N11).
    private var matchTray: some View {
        let percent = studio.strength.formatted(.percent.precision(.fractionLength(0)))
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Text("Strength").fontWeight(.medium)
                Slider(value: Binding(get: { studio.strength }, set: { studio.setMatchStrength($0) }), in: 0...1)
                    .accessibilityLabel("Match strength").accessibilityValue(percent)
                    .disabled(studio.bypass)
                Text(percent).font(Desk.mono).foregroundStyle(Desk.accent).frame(width: 44, alignment: .trailing)
                Button("Discard") { studio.discardMatch() }
                    .buttonStyle(DeskButton())
                    .help("Close the preview. Nothing is saved.")
                Button("Keep Match") { studio.keepMatch() }
                    .buttonStyle(DeskButton(primary: true))
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(studio.bypass || studio.draft != nil || studio.isBusy)
                    .help(studio.bypass ? "Show the grade again to keep the match."
                          : "Save the match at \(percent) as a new version (⌘Return). Approving stays a separate step.")
            }
            if studio.comparisonPair != nil {
                comparisonButtons.disabled(studio.strength != studio.liveMatch?.storedStrength)
                if studio.strength != studio.liveMatch?.storedStrength {
                    DeskHint("A and B compare the match at the strength it was made at. Move Strength back to compare them.")
                }
            }
        }.padding(12).background(Desk.panel)
    }

    @ViewBuilder private var comparisonButtons: some View {
        HStack(spacing: 7) {
            Button("Prefer A") { studio.compare(.left) }
            Button("Prefer B") { studio.compare(.right) }
            Button("Equal") { studio.compare(.tie) }
            Button("Neither") { studio.compare(.neither) }
            Button("Skip") { studio.skipComparison() }
        }.controlSize(.small)
        HStack {
            TextField("Optional comparison reason", text: $studio.compareReason)
                .accessibilityLabel("Comparison reason")
            Toggle("Teach Theme", isOn: $studio.compareForTheme)
        }.controlSize(.small)
    }

    private var candidateTray: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                ForEach(studio.candidates) { candidate in
                    let side = studio.comparisonLabel(gradeID: candidate.gradeID)
                    let title = side.map { "\($0) · \(candidate.label)" } ?? candidate.label
                    Button {
                        studio.showComparisonCandidate(candidate.gradeID)
                    } label: {
                        Text(title).lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(DeskButton(selected: studio.activeCandidate == candidate.gradeID))
                    .accessibilityLabel("Preview \(title)").help(title)
                }
                Button("Use This") {
                    if let selected = studio.candidates.first(where: { $0.gradeID == studio.activeCandidate }) {
                        studio.applyCandidate(selected)
                    }
                }.buttonStyle(DeskButton(primary: true))
                    .help(studio.bypass ? "Show the grade again to use this option."
                          : studio.candidates.contains { $0.gradeID == studio.activeCandidate }
                            ? "Save the previewed option as a new version" : "Choose an option to preview first.")
                    .disabled(!studio.candidates.contains { $0.gradeID == studio.activeCandidate } || studio.bypass)
                Button("Keep Current") {
                    studio.keepCurrentTreatment()
                    studio.status = "Kept the current grade."
                }.buttonStyle(DeskButton())
            }
            if studio.comparisonPair != nil {
                comparisonButtons
            } else if studio.canCompareAgain {
                Button("Next Comparison") { studio.requestNextComparison() }
            }
        }.padding(12).background(Desk.panel)
    }
}
