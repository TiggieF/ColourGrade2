import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence
import ThemeGradePlanning

struct StillWorkspace: View {
    @Bindable var studio: Studio
    let video: VideoStudio
    @Binding var confirmRemember: Bool
    let showsInspector: Bool
    @State private var section = ToolPage.match
    @State private var showSafeArea = false
    @State private var showScopes = true
    @State private var compareReference = false

    private var activeExample: CGImage? {
        guard let id = studio.activeCandidate, studio.candidates.contains(where: { $0.gradeID == id }) else { return nil }
        return studio.comparisonRequest?.exampleImage
    }

    private var comparisonTarget: CGImage? { activeExample ?? studio.referenceImage }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                if studio.asset != nil { viewerControls }
                viewer
                if !studio.candidates.isEmpty { candidateTray }
                if showScopes, let result = studio.resultImage {
                    Divider()
                    ScopeStrip(image: result, reference: comparisonTarget,
                               label: studio.bypass ? "Bypass" : "Result",
                               sourceRegion: activeExample == nil ? studio.stillSourceRegion : nil,
                               referenceRegion: activeExample == nil ? studio.stillReferenceRegion : nil)
                }
            }.frame(minWidth: 414, maxWidth: .infinity, maxHeight: .infinity)
            if showsInspector {
                inspector.frame(minWidth: 305, idealWidth: 332, maxWidth: 362)
            }
        }
        .onChange(of: studio.clip?.id) { compareReference = false }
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
            Text("Split").tag("Split")
            Text("Result").tag("Result")
            if comparisonTarget != nil {
                Text("Ref").tag("Reference")
                Text("Pair").tag("Pair")
            }
            if studio.approvedExampleImage != nil { Text("Example").tag("Approved Example") }
        }.labelsHidden()
    }

    private var previewLabel: String {
        if studio.bypass { return "Bypass" }
        if studio.pendingStillRegionFit != nil { return "Regional match · preview" }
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
                Spacer(minLength: 0)
                Button { showScopes.toggle() } label: { Image(systemName: "chart.bar.xaxis") }
                    .buttonStyle(DeskButton(selected: showScopes))
                    .help("Toggle colour scopes").accessibilityLabel("Toggle colour scopes")
                Menu(studio.fullResolution ? "100%" : "Fit") {
                    Button("Fit Preview") { studio.showPixels(false) }
                    Button("Inspect Source Pixels") { compareReference = false; studio.showPixels(true) }
                    Toggle("Mobile Safe Area", isOn: $showSafeArea).disabled(compareReference)
                }.menuStyle(.borderlessButton).fixedSize()
            }.padding(.horizontal, 13).frame(height: 48)
            if studio.bypass || studio.activeCandidate != nil || studio.pendingStillRegionFit != nil {
                HStack {
                    Label(previewLabel, systemImage: "eye").lineLimit(1)
                        .font(.caption).foregroundStyle(Desk.accent)
                    Spacer()
                    Button("Return to grade") {
                        if studio.bypass { studio.toggleBypass() }
                        studio.discardStillRegionFit()
                        studio.cancelDraft()
                        studio.viewerMode = .result
                    }.buttonStyle(.plain).foregroundStyle(Desk.accent)
                }.padding(.horizontal, 14).padding(.bottom, 9)
            }
        }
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
        VStack(spacing: 0) {
            ToolTabs(selection: $section).disabled(studio.asset == nil)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if studio.asset == nil {
                        MatchGuide()
                    } else {
                        switch section {
                        case .adjust: adjustments
                        case .match: referenceControls
                        case .protect: StillReferenceRegionControls(studio: studio, protection: true)
                        case .history, .shots: history
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.id(section)
        }.background(Desk.panel)
    }

    private var adjustments: some View {
        Group {
            HStack {
                DeskHeader("Global grade", "slider.horizontal.3")
                Spacer()
                Button(studio.bypass ? "Show Grade" : "Bypass") { studio.toggleBypass() }
                Button("Reset") { studio.reset() }
            }
            if let grade = studio.workingVersion { Text(grade.label).font(.caption).foregroundStyle(Desk.muted) }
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
                Button("Import 3D LUT…") { studio.importLUT() }
                if studio.recipe?.globalLUT != nil { Button("Remove LUT") { studio.removeLUT() } }
            }
            if let lookup = (studio.draft ?? studio.recipe)?.globalLUT {
                adjustment("LUT Strength", value: lookup.strength, bounds: 0...1, set: studio.setLUTStrength)
            }
            Divider()
            DeskHeader("Decisions", "checkmark.seal")
            Button("Approve This Grade") { studio.approveWorking() }.buttonStyle(DeskButton())
                .disabled(!studio.canReviewStillGrade)
            Button("Remember for This Theme…") { confirmRemember = true }
                .disabled(studio.isBusy || !studio.canReviewStillGrade)
            Text("Only Remember adds evidence to the pinned theme.").font(.caption).foregroundStyle(Desk.muted)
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
        }
    }

    private var referenceControls: some View {
        Group {
            ReferenceControls(studio: studio, targetScope: "Whole photo")
            if studio.photo != nil {
                Button { section = .protect } label: {
                    HStack {
                        Label("Protect colours", systemImage: "shield")
                        Spacer()
                        let count = studio.recipe?.appearanceLocks.count ?? 0
                        Text("\(count) / 4").font(Desk.mono)
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }.buttonStyle(DeskButton(selected: studio.recipe?.appearanceLocks.isEmpty == false))
            }
            if studio.reference != nil {
                let usesEnhancedFit = studio.facets.contains(.shadowColour) || studio.recipe?.hasSpatialEdits == true
                Button {
                    studio.fitSelectedReference()
                } label: {
                    Label(usesEnhancedFit ? "Match Look (Experimental)" : "Match Reference", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                    .buttonStyle(DeskButton(primary: true)).disabled(!studio.canFitStillReference || studio.pendingStillRegionFit != nil)
                Button("Preview Three Strengths") { studio.fitSelectedReference(alternatives: true) }
                    .buttonStyle(DeskButton()).disabled(!studio.canFitStillReference)
                    .help("Compare 40%, 70% and 100% against this saved grade. Identical fits are shown once. Your strength slider stays unchanged.")
                if !usesEnhancedFit {
                    Button("Match Look (Experimental)") { studio.fitSelectedReference(version: .enhanced) }
                        .disabled(!studio.canFitStillReference)
                }
            }
            if studio.photo != nil && studio.reference != nil {
                Divider()
                StillReferenceRegionControls(studio: studio)
            }
            Divider()
            HStack {
                DeskHeader("Theme memory", "bookmark")
                Spacer()
                Button("Find Relevant") { studio.suggestExamples() }.disabled(studio.photo == nil || studio.isBusy)
            }
            Text("Only grades you explicitly remember for this theme appear here. Preview adapts the closest saved example to this photo. Apply keeps the result.")
                .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            Button("Preview Closest Look") { studio.suggestExamples(previewClosest: true) }
                .buttonStyle(DeskButton()).disabled(!studio.canFitStillReference || studio.approvedOutcomes.isEmpty)
            Button("Remember for This Theme…") { confirmRemember = true }
                .disabled(studio.isBusy || !studio.canReviewStillGrade)
            if let ranked = studio.relevantOutcomeIDs {
                Button("Show All Approved Examples") { studio.relevantOutcomeIDs = nil }
                approvedOutcomes(ranked.compactMap { id in studio.approvedOutcomes.first { $0.id == id } },
                                 emptyMessage: "No relevant approved examples.")
            } else {
                approvedOutcomes(studio.approvedOutcomes, emptyMessage: "No approved examples in the pinned theme.")
            }
            Divider()
            Button("Compare Treatments") { studio.compareTreatments() }
                .disabled(!studio.canCompareTreatments)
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
            DeskHeader("Saved grades", "clock.arrow.circlepath")
            Text("Preview any version, then apply it to make it your working grade.").font(.callout).foregroundStyle(Desk.muted)
            ForEach(studio.versions, id: \.id) { grade in
                VStack(alignment: .leading, spacing: 6) {
                    Text(grade.label).font(.headline)
                    if grade.id == studio.clip?.workingGradeID { Label("Working grade", systemImage: "circle.fill").font(.caption).foregroundStyle(Desk.accent) }
                    if grade.id == studio.clip?.acceptedGradeID { Label("Approved", systemImage: "checkmark.seal").font(.caption).foregroundStyle(Desk.accent) }
                    HStack {
                        Button("Preview") { studio.viewerMode = .result; studio.previewVersion(grade.id) }
                        Button("Apply") { studio.applyVersion(grade.id) }
                    }
                    Divider()
                }
            }
        }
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
                Button("Apply") {
                    if let selected = studio.candidates.first(where: { $0.gradeID == studio.activeCandidate }) {
                        studio.applyCandidate(selected)
                    }
                }.buttonStyle(DeskButton(primary: true))
                    .disabled(!studio.candidates.contains { $0.gradeID == studio.activeCandidate } || studio.bypass)
                Button("Keep Current") { studio.keepCurrentTreatment() }.buttonStyle(DeskButton())
            }
            if studio.comparisonPair != nil {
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
                    Toggle("Remember for Theme", isOn: $studio.compareForTheme)
                }.controlSize(.small)
            } else if studio.canCompareAgain {
                Button("Next Comparison") { studio.requestNextComparison() }
            }
        }.padding(12).background(Desk.panel)
    }
}
