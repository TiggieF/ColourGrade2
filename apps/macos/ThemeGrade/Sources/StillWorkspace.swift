import SwiftUI
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradePersistence
import ThemeGradePlanning

struct StillWorkspace: View {
    @Bindable var studio: Studio
    let video: VideoStudio
    @Environment(WorkspaceUI.self) private var ui
    @AppStorage(Preference.experimental) private var experimental = false
    @State private var showSafeArea = false
    @State private var showsOtherMatches = false
    @State private var pinchStart: Double?
    @State private var referenceDrop = false
    @State private var shadowHue = 210.0
    @State private var highlightHue = 40.0
    @AppStorage(Preference.toneCurveOpen) private var toneCurveOpen = false
    @AppStorage(Preference.splitToneOpen) private var splitToneOpen = false
    @Environment(\.displayScale) private var displayScale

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
        @Bindable var ui = ui
        return content.sheet(item: $ui.fourChoices) { FourChoicesSheet(studio: studio, session: $0) }
    }

    private var content: some View {
        HSplitView {
            VStack(spacing: 0) {
                if studio.asset != nil {
                    WorkflowSteps(studio: studio)
                    Divider()
                    viewerControls
                }
                viewer
                if studio.preview?.isConvertedDifferently == true {
                    Label("macOS now reads this photo slightly differently than when you added it, so its colours may have moved a little. Your grades are unchanged.",
                          systemImage: "info.circle")
                        .font(.callout).foregroundStyle(Desk.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8)
                }
                if let live = studio.liveStyle {
                    StyleTray(studio: studio, live: live)
                } else if studio.liveLook != nil || (studio.liveMatchGradeID != nil && !studio.candidates.isEmpty) {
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
        if let live = studio.liveStyle { return live.label + " · preview" }
        if let live = studio.liveLook { return live.title + " · preview" }
        if studio.isPreviewingLiveMatch, let live = studio.liveMatch {
            let title = LiveMatch.label(live.label, strength: studio.strength, colour: studio.colourStrength)
            return title + (live.reading.map { " · \($0.title)" } ?? "") + " · preview"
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
                    .help("Show or hide the scopes").accessibilityLabel("Scopes")
                    .accessibilityValue(ui.stillScopes ? "Shown" : "Hidden")
                Menu(ViewerZoom.label(studio.fullResolution ? ui.zoom : nil)) {
                    Button("Zoom In") { ui.zoom(in: true, studio: studio) }
                    Button("Zoom Out") { ui.zoom(in: false, studio: studio) }.disabled(!studio.fullResolution)
                    Divider()
                    Button("Fit to Window") { studio.showPixels(false) }
                    Button("Actual Pixels (100%)") { ui.setZoom(1, studio: studio) }
                    ForEach(ViewerZoom.steps.filter { $0 != 1 && $0 > ui.fitScale }, id: \.self) { step in
                        Button(ViewerZoom.label(step)) { ui.setZoom(step, studio: studio) }
                    }
                    Divider()
                    Toggle("Show Phone Safe Area", isOn: $showSafeArea).disabled(compareReference)
                }.menuStyle(.borderlessButton).fixedSize()
                    .help("Zoom: ⌘+ and ⌘− step, ⌘0 fits, ⌥⌘0 shows 100%. Pinch to zoom. Hold \\ to see the original.")
            }.padding(.horizontal, 13).frame(height: 48)
            if studio.bypass || studio.isPreviewing || studio.pendingStillRegionFit != nil {
                HStack {
                    Label(previewLabel, systemImage: "eye").lineLimit(1)
                        .font(.caption).foregroundStyle(Desk.accent)
                    Spacer()
                    // A match or style preview ends with Keep or Discard in the tray, so it has no second way back (N11).
                    if !(studio.isPreviewingMatch || studio.liveStyle != nil) || studio.bypass { backToCurrent }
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
                } else if ui.holdingOriginal, let original = studio.originalImage {
                    viewerPhoto(original)
                    VStack {
                        Text("Original").font(.callout.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.regularMaterial, in: Capsule()).padding(12)
                        Spacer()
                    }.allowsHitTesting(false)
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
                        ProtectedAreasOnPhoto(areas: studio.protectedAreasOnPhoto, imageWidth: shown.width,
                                              imageHeight: shown.height,
                                              canDraw: studio.canProtectStill) {
                            ui.protectBox = $0
                        }
                        ProtectionSuggestionOutlines(suggestions: studio.currentProtectionSuggestions,
                                                     imageWidth: shown.width, imageHeight: shown.height)
                    }
                    if ui.stillPage == .adjust, ui.showsInspector, !studio.fullResolution, !studio.bypass,
                       studio.viewerMode == .result, let shown = studio.resultImage, let chosen = studio.shownArea {
                        AreaOnPhoto(studio: studio, area: chosen.area, plane: chosen.plane,
                                    imageWidth: shown.width, imageHeight: shown.height).id(studio.selectedAreaID)
                    }
                    if ui.stillPage == .adjust, !studio.fullResolution, !studio.bypass, studio.viewerMode == .result,
                       let shown = studio.resultImage, !studio.visibleFrame.isWhole {
                        // The crop the export keeps (N33), over the whole photo.
                        GeometryReader { layout in
                            let viewport = MaskViewRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
                            if let mapping = try? MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: shown.width,
                                                                     orientedSourceHeight: shown.height) {
                                let bounds = mapping.displayBounds
                                CropOverlay(frame: studio.visibleFrame, photoWidth: shown.width, photoHeight: shown.height,
                                            placed: CGRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height))
                            }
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
                } else if studio.preview != nil {
                    Button("Retry preview") { studio.perform { _ in try studio.renderViewer() } }
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "link.badge.plus").font(.largeTitle).foregroundStyle(Desk.muted)
                        Text("The source file is unavailable.").font(.title3)
                        Button("Locate Original…") { studio.relink() }.buttonStyle(DeskButton(primary: true))
                    }
                }
            }
            .onChange(of: canvas.size, initial: true) { measureFit(canvas.size) }
            .onChange(of: studio.asset?.id) { measureFit(canvas.size) }
            .simultaneousGesture(MagnifyGesture()
                .onChanged { pinch in
                    guard studio.preview != nil, studio.asset?.mediaKind == .still else { return }
                    let start = pinchStart ?? (studio.fullResolution ? ui.zoom : ui.fitScale)
                    pinchStart = start
                    ui.setZoom(ViewerZoom.pinch(start * pinch.magnification, fit: ui.fitScale), studio: studio)
                }
                .onEnded { _ in pinchStart = nil })
        }
    }

    /// The zoom at which the full photo fits, which sets where Zoom Out returns to Fit.
    private func measureFit(_ size: CGSize) {
        guard studio.preview != nil, let photo = studio.asset else { return }
        ui.fitScale = ViewerZoom.fitScale(width: photo.width, height: photo.height, in: size, displayScale: displayScale)
    }

    @ViewBuilder private func viewerPhoto(_ image: CGImage?, comparison: StillPreview.Comparison? = nil) -> some View {
        if let image {
            let preview = StillPreview(image: image, sourcePixels: studio.fullResolution, comparison: comparison, zoom: ui.zoom)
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
            AreaList(studio: studio)
            if let item = studio.selectedArea { AreaShapeControls(studio: studio, item: item).id(item.id) }
            Divider()
            HStack {
                DeskHeader(studio.selectedArea.map { "Adjust \($0.name)" } ?? "Adjustments", "slider.horizontal.3")
                Spacer()
                Button(studio.bypass ? "Show Grade" : "Hide Grade") { studio.toggleBypass() }
                    .help("Compare with the original while you hold the grade aside")
                Button("Reset") { studio.reset() }
                    .help(studio.selectedAreaID == nil ? "Remove all adjustments. Undo brings them back."
                          : "Remove this area’s adjustments. Undo brings them back.")
                HelpLink(.adjust)
            }
            DeskHint("Each change is saved as a new version when you let go. Click a number to type one; double-click a name to reset it.")
            if let grade = studio.workingVersion { Text("Current: \(grade.label)").font(.caption).foregroundStyle(Desk.muted) }
            sliders.disabled(studio.areaTouchesProtection)
            if studio.selectedAreaID == nil {
                Button { ui.fourChoices = studio.startFourChoices() } label: {
                    Label("Four Choices…", systemImage: "square.grid.2x2").frame(maxWidth: .infinity)
                }
                .help("Pick the best of four versions a few times to find a grade without the sliders")
                Divider()
                ClaritySection(studio: studio)
                Divider()
                FinishSection(studio: studio)
                Divider()
                CropSection(studio: studio)
                Divider()
                lookupTable
            }
        }.disabled(studio.recipe == nil || studio.preview == nil)
    }

    private var sliders: some View {
        Group {
            control("Exposure", \.exposureEV, scale: .exposure)
            control("Warmth", \.warmth, scale: .warmth, track: .warmth)
            control("Tint", \.tint, scale: .tint, track: .tint)
            control("Contrast", \.contrast, scale: .contrast)
            control("Saturation", \.saturation, scale: .saturation)
            DisclosureGroup("Tone Curve", isExpanded: $toneCurveOpen) {
                CurveEditor(curve: studio.visibleOps.curve,
                            set: { curve in studio.edit { $0.curve = curve } },
                            commit: { studio.commitDraft(label: "Tone Curve") })
                    .padding(.top, 6)
                Button("Reset Curve") {
                    studio.edit { $0.curve = OpsV1.identity.curve }
                    studio.commitDraft(label: "Tone Curve")
                }.disabled(studio.visibleOps.curve == OpsV1.identity.curve)
            }
            DisclosureGroup("Split Tone", isExpanded: $splitToneOpen) {
                VStack(alignment: .leading, spacing: 12) {
                    SplitToneControls(title: "Shadows", offsets: studio.visibleOps.shadowRGB, lastHue: $shadowHue,
                                      set: { offsets in studio.edit { $0.shadowRGB = offsets } },
                                      commit: { studio.commitDraft(label: "Split Tone") })
                    SplitToneControls(title: "Highlights", offsets: studio.visibleOps.highlightRGB, lastHue: $highlightHue,
                                      set: { offsets in studio.edit { $0.highlightRGB = offsets } },
                                      commit: { studio.commitDraft(label: "Split Tone") })
                }.padding(.top, 6)
            }
        }
    }

    private var lookupTable: some View {
        Group {
            HStack {
                Button("Apply a LUT File…") { studio.importLUT() }.help("Apply a .cube 3D LUT to this photo")
                if studio.recipe?.globalLUT != nil { Button("Remove LUT") { studio.removeLUT() } }
            }
            if let lookup = (studio.draft ?? studio.recipe)?.globalLUT {
                AdjustmentSlider(label: "LUT Strength", value: lookup.strength, scale: .lutStrength,
                                 set: studio.setLUTStrength, commit: { studio.commitDraft(label: "LUT Strength") })
            }
        }
    }

    private func control(
        _ label: String, _ key: WritableKeyPath<OpsV1, Double>, scale: AdjustmentScale, track: Gradient? = nil
    ) -> some View {
        AdjustmentSlider(label: label, value: studio.visibleOps[keyPath: key], scale: scale, track: track,
                         set: { value in studio.edit { $0[keyPath: key] = value } },
                         commit: { studio.commitDraft(label: label) })
    }

    private var referenceControls: some View {
        Group {
            ReferenceControls(studio: studio, targetScope: "Whole photo") { matchActions }
                .dropDestination(for: URL.self) { urls, _ in
                    studio.dropReference(urls, video: video)
                } isTargeted: { referenceDrop = $0 }
                .modifier(DropHighlight(active: referenceDrop, label: "Drop to use as the reference"))
            ReferenceOptions(studio: studio) {
                if studio.preview != nil {
                    Divider()
                    StillReferenceRegionControls(studio: studio)
                }
            }
            Divider()
            StyleSection(studio: studio)
        }
    }

    @ViewBuilder private var matchActions: some View {
        Button {
            studio.fitSelectedReference()
        } label: {
            Label("Match to Reference", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
        }
        .buttonStyle(DeskButton(primary: true))
        .disabled(!studio.canFitStillReference || studio.pendingStillRegionFit != nil)
        .help(studio.matchUnavailableReason ?? "Match the whole photo to the selected reference at this strength")
        Button { studio.copyMood() } label: {
            Label("Copy the Mood", systemImage: "paintpalette").frame(maxWidth: .infinity)
        }
        .buttonStyle(DeskButton()).disabled(studio.moodUnavailableReason != nil)
        .help(studio.moodUnavailableReason ?? "Give the photo the reference’s light and colours, even from a different scene")
        DeskHint("For a reference of something else. Brings over its warmth and colours too, and changes skin least.")
        if studio.liveLook == nil, let note = studio.matchNote { DeskHint(note) }
        if let reason = studio.matchUnavailableReason, studio.reference != nil {
            DeskHint(reason)
        }
        DisclosureGroup(isExpanded: $showsOtherMatches) {
            VStack(alignment: .leading, spacing: 10) {
                adjustableMatch
                DeskHint("Match with the sliders even when the reference shows the same scene.")
                CalibrateLookButton(studio: studio, video: nil)
                Button("Compare Treatments") { studio.compareTreatments() }
                    .buttonStyle(DeskButton()).disabled(!studio.canCompareTreatments)
                DeskHint("See other treatments beside your current grade and keep the one you prefer.")
                if experimental {
                    Button("Look Match (Experimental)") { studio.fitSelectedReference(version: .enhanced) }
                        .buttonStyle(DeskButton()).disabled(!studio.canFitStillReference)
                }
            }.padding(.top, 8)
        } label: {
            Text("Other ways to match").font(.system(size: 13, weight: .semibold))
        }
    }

    private var adjustableMatch: some View {
        Button("Adjustable Match") { studio.fitSelectedReference(adjustable: true) }
            .buttonStyle(DeskButton()).disabled(!studio.canFitStillReference)
            .help(studio.matchUnavailableReason ?? "Match with sliders you can change afterwards. It gets less close than the whole look.")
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
                Button("Withdraw") { studio.withdraw(outcome.example) }.disabled(studio.isBusy)
                    .help("The theme forgets this example. You can put it back.")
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
            HStack {
                DeskHeader("Versions", "clock.arrow.circlepath")
                Spacer()
                VersionHistory.Cleaning(studio: studio)
            }
            DeskHint("Every change is kept. Click a version to preview it, or right-click to delete it.")
            VersionHistory(studio: studio)
            Divider()
            if studio.approvedOutcomes.isEmpty {
                DeskHeader("Theme examples", "bookmark")
                DeskHint("Teach This Theme adds this photo and its result as an example. Examples appear here, and future matches in this theme use them.")
            } else {
                HStack {
                    DeskHeader("Theme examples", "bookmark")
                    Spacer()
                    Button("Find Similar") { studio.suggestExamples() }.disabled(studio.preview == nil || studio.isBusy)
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

    /// One decision for a match: how strong its light and colour are, which reading, then Discard or Keep Match (N11, N31).
    private var matchTray: some View {
        let percent = studio.shownStrength.formatted(.percent.precision(.fractionLength(0)))
        let colour = studio.shownColour.formatted(.percent.precision(.fractionLength(0)))
        let separate = studio.hasColourStrength
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text(separate ? "Light" : "Strength").fontWeight(.medium).frame(width: 58, alignment: .leading)
                        Slider(value: Binding(get: { studio.shownStrength }, set: { studio.setMatchStrength($0) }), in: 0...1)
                            .accessibilityLabel(separate ? "Light strength" : "Match strength").accessibilityValue(percent)
                            .disabled(studio.bypass)
                            .help(separate ? "How far brightness, contrast and the curve follow the reference" : "How strong the match is")
                        Text(percent).font(Desk.mono).foregroundStyle(Desk.accent).frame(width: 44, alignment: .trailing)
                    }
                    if separate {
                        HStack(spacing: 10) {
                            Text("Colour").fontWeight(.medium).frame(width: 58, alignment: .leading)
                            Slider(value: Binding(get: { studio.shownColour }, set: { studio.setColourStrength($0) }), in: 0...1)
                                .accessibilityLabel("Colour strength").accessibilityValue(colour)
                                .disabled(studio.bypass)
                                .help("How far warmth, tint and colour strength follow the reference")
                            Text(colour).font(Desk.mono).foregroundStyle(Desk.accent).frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                Button("Discard") { studio.discardMatch() }
                    .buttonStyle(DeskButton())
                    .help("Close the preview. Nothing is saved.")
                Button("Keep Match") { studio.keepMatch() }
                    .buttonStyle(DeskButton(primary: true))
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(studio.bypass || studio.draft != nil || studio.isBusy || studio.liveLook?.isCurrent == false)
                    .help(studio.bypass ? "Show the grade again to keep the match."
                          : "Save the match at \(LiveMatch.amounts(strength: studio.shownStrength, colour: separate ? studio.shownColour : nil)) as a new version (⌘Return). Approving stays a separate step.")
            }
            if studio.isPreviewingLiveMatch, let live = studio.liveMatch, !live.readings.isEmpty {
                readingChoices(live)
            }
            if studio.liveLook != nil {
                HStack(spacing: 10) {
                    Text(studio.liveLook?.note ?? "").font(.system(size: 12)).foregroundStyle(Desk.muted).lineLimit(2)
                    Spacer(minLength: 0)
                    if studio.liveLook?.isMood == false { adjustableMatch }
                }
            } else if studio.comparisonPair != nil {
                comparisonButtons.disabled(!studio.showsStoredMatch)
                if !studio.showsStoredMatch {
                    DeskHint("A and B compare the first answer at the strength it was made at. Choose it again and move Light back to compare them.")
                }
            }
        }.padding(12).background(Desk.panel)
    }

    /// Other readings of a reference of another scene, when one photo can't decide (N31).
    private func readingChoices(_ live: LiveMatch) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let reason = live.choiceReason { Text(reason).font(.system(size: 12)).foregroundStyle(Desk.muted) }
            HStack(spacing: 6) {
                Button("First Answer") { studio.chooseReading(nil) }
                    .buttonStyle(DeskButton(selected: live.reading == nil))
                    .help("The match as it was made")
                ForEach(live.readings) { reading in
                    Button(reading.kind.title) { studio.chooseReading(reading.kind) }
                        .buttonStyle(DeskButton(selected: live.reading == reading.kind))
                        .help(reading.kind.help)
                }
            }.controlSize(.small)
        }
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
