import AppKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers

struct CameraDevelopmentSheet: View {
    let studio: Studio
    let video: VideoStudio
    @Environment(\.dismiss) private var dismiss
    @State private var route = CameraRoute.logPhoto
    @State private var reference = false
    @State private var keepReferences = true
    @State private var input: URL?
    @State private var cube: URL?
    @State private var profile = ""
    @State private var confirmed = false
    @State private var fps = 0
    @State private var fullRange: Bool?
    @State private var sequenceProgress: LocalizedStringKey?
    @State private var exposure: Float = 0
    @State private var recovery = CameraRecovery()
    @State private var result: CameraDevelopment?
    @State private var preview: CGImage?
    @State private var frame = 0
    @State private var issue: String?
    @State private var operation: Task<Void, Never>?
    @State private var originalProject: ProjectRecord?
    @State private var originalClip: UUID?
    @State private var committed = false

    private var appending: Bool { reference && keepReferences && !studio.selectedReferences.isEmpty }

    private var ready: Bool {
        guard input != nil, !appending || studio.selectedReferences.count < ProjectCoordinator.referenceLimit else { return false }
        if route.isLog {
            return cube != nil && !profile.isEmpty && confirmed && (route != .logVideo || fullRange != nil)
        }
        if route.isSDR { return recovery.enabled }
        return route != .rawVideo || (fps > 0 && confirmed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                DeskHeader("Develop camera media", "camera.aperture")
                Spacer()
                DeskCaption("Experimental · local")
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 13) {
                    Picker("Use as", selection: $reference) {
                        Text("Source").tag(false)
                        Text("Reference").tag(true).disabled(studio.project == nil)
                    }.pickerStyle(.segmented)
                    if reference && !studio.selectedReferences.isEmpty {
                        Toggle("Keep existing references", isOn: $keepReferences)
                        if appending && studio.selectedReferences.count >= ProjectCoordinator.referenceLimit {
                            Text("All three slots are full. Remove one in Match or uncheck to replace the set.")
                                .foregroundStyle(.orange).font(.caption).fixedSize(horizontal: false, vertical: true)
                        } else if !keepReferences {
                            Text("Approval will replace the full reference set.")
                                .foregroundStyle(.orange).font(.caption)
                        }
                    }
                    Picker("Format", selection: $route) {
                        ForEach(CameraRoute.allCases.filter { $0 != .phonePhoto }, id: \.self) { Text($0.title).tag($0) }
                    }
                    .onChange(of: route) {
                        input = nil
                        cube = nil
                        confirmed = false
                        issue = nil
                        profile = ""
                        exposure = 0
                        recovery = .init()
                        fps = 0
                        fullRange = nil
                    }
                    chooseButton(input?.lastPathComponent ?? (route == .rawVideo ? "Select DNG folder…" : "Select camera file…"),
                                 icon: "folder") { choose(lut: false) }
                    if route.isLog { logControls }
                    else if !route.isSDR { rawControls }
                    else {
                        Text(route.isMovie
                             ? "Adjust a tagged Rec.709 SDR movie. The app reads its container range and keeps the original timing."
                             : "Adjust a tagged sRGB PNG, TIFF or JPEG. Use standard import for an unchanged photo.")
                            .font(.callout).foregroundStyle(Desk.muted)
                    }
                    recoveryControls
                }
                .frame(width: 285, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .disabled(operation != nil || result != nil)

                VStack(alignment: .leading, spacing: 10) {
                    ZStack {
                        if let preview {
                            Image(decorative: preview, scale: 1).resizable().scaledToFit()
                                .accessibilityLabel("Developed preview, frame \(frame + 1)")
                        } else if operation != nil || result != nil && issue == nil {
                            WorkspaceActivityIndicator(sequenceProgress ?? (result == nil ? "Developing full resolution…" : "Reading frame…"))
                        } else {
                            ContentUnavailableView("SDR preview", systemImage: "viewfinder",
                                description: Text("Review colour and highlight detail before importing."))
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 252).background(Desk.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    if let result {
                        review(result)
                    } else {
                        Text("Development saves a separate \(route.isMovie ? "Rec.709 ProRes 422 HQ movie" : "16-bit sRGB PNG") and a settings record in your local library. Your original stays untouched.")
                            .foregroundStyle(Desk.muted).font(.callout)
                    }
                }
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            }
            Divider()
            HStack {
                Button("Cancel") { operation?.cancel(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if result != nil {
                    Button("Change settings") { reset() }.disabled(operation != nil)
                    Button(reference ? "Approve as reference" : "Approve as source") { approve() }
                        .buttonStyle(DeskButton(primary: true))
                        .disabled(operation != nil || preview == nil)
                } else {
                    Button("Develop preview") { develop() }
                        .buttonStyle(DeskButton(primary: true)).disabled(!ready || operation != nil)
                }
            }
        }
        .padding(20).frame(width: 790)
        .background(Desk.base)
        .interactiveDismissDisabled(operation != nil)
        .onAppear { originalProject = studio.project; originalClip = studio.clip?.id }
        .onDisappear {
            operation?.cancel()
            if !committed { result?.discardPreview() }
        }
    }

    private var logControls: some View {
        Group {
            Picker("Log", selection: $profile) {
                Text("Choose curve and gamut").tag("")
                ForEach(CameraDevelopment.profiles, id: \.self) { Text($0).tag($0) }
            }
            .onChange(of: profile) { confirmed = false; cube = nil }
            chooseButton(cube?.lastPathComponent ?? "Choose technical .cube…", icon: "cube") { choose(lut: true) }
            if route == .logVideo {
                Picker("Container range", selection: $fullRange) {
                    Text("Choose…").tag(Bool?.none)
                    Text("Video (limited)").tag(Bool?.some(false))
                    Text("Full").tag(Bool?.some(true))
                }
                .onChange(of: fullRange) { confirmed = false }
            }
            Text(route.isMovie
                ? "Use H.264 or ProRes 422 / HQ with Rec.709 tags. The decoder expands video range once. Use a cube for 0–1 RGB to Rec.709 gamma 2.4."
                : "Use a tagged sRGB PNG, TIFF or JPEG carrying Log code values. The cube must convert full-range RGB to sRGB.")
            .font(.callout).foregroundStyle(Desk.muted)
            Text("The app cannot verify a camera profile from these tags. Use a 17, 33 or 65 point cube with explicit 0–1 domain.")
                .font(.caption).foregroundStyle(Desk.muted)
            Toggle("I verified the profile, range and cube. No conversion is baked in.", isOn: $confirmed)
                .toggleStyle(.checkbox).disabled(input == nil || cube == nil || profile.isEmpty || (route == .logVideo && fullRange == nil))
        }
    }

    private var recoveryControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            recoverySlider("Highlight roll-off", $recovery.highlights)
            recoverySlider("Shadow lift", $recovery.shadows)
            if route.isSDR {
                Text("Choose an amount above zero. These controls reveal recorded tones. Fully clipped detail is lost.")
                    .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(route.isLog
                     ? "Shape Log codes before the technical cube. Fully clipped detail is lost."
                     : "Roll-off uses RAW headroom when available. Fully clipped detail is lost.")
                    .font(.caption).foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func recoverySlider(_ label: String, _ amount: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.callout)
            Slider(value: Binding(get: { Double(amount.wrappedValue) },
                                  set: { amount.wrappedValue = Int($0.rounded()) }), in: 0...100, step: 1)
                .accessibilityLabel(label)
            Text("\(amount.wrappedValue)%").font(Desk.mono).frame(width: 40, alignment: .trailing)
        }
    }

    private var rawControls: some View {
        Group {
            Text("Develop full-resolution mosaiced DNGs in Core Image using the camera’s white balance. Linear DNGs and embedded previews are excluded.")
                .foregroundStyle(Desk.muted).font(.callout)
            HStack {
                Text("Exposure")
                Slider(value: $exposure, in: -3...3, step: 0.1)
                Text(String(format: "%+.1f EV", exposure)).font(Desk.mono)
            }
            if route == .rawVideo {
                Picker("Frame rate", selection: $fps) {
                    Text("Choose…").tag(0)
                    ForEach(CameraRawFrame.rates, id: \.self) { Text("\($0) fps").tag($0) }
                }.onChange(of: fps) { confirmed = false }
                Text("Use one continuous numbered sequence with consistent camera metadata. Audio and additional files are unsupported.")
                    .font(.caption).foregroundStyle(Desk.muted)
                Toggle("I verified the fixed frame rate and silent recording.", isOn: $confirmed)
                    .toggleStyle(.checkbox).disabled(input == nil || fps == 0)
            }
        }
    }

    private func chooseButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).lineLimit(1).truncationMode(.middle)
        }.buttonStyle(DeskButton())
    }

    private func choose(lut: Bool) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = !lut && route == .rawVideo
        picker.canChooseFiles = !picker.canChooseDirectories
        if lut { picker.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data] }
        else if route == .rawPhoto { picker.allowedContentTypes = [UTType(filenameExtension: "dng") ?? .rawImage] }
        else if route == .logPhoto || route == .sdrPhoto { picker.allowedContentTypes = [.png, .tiff, .jpeg] }
        else if route == .logVideo || route == .sdrVideo { picker.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie] }
        picker.chooseWorkspaceURL { url in
            if lut { cube = url } else {
                input = url
                fullRange = nil
            }
            confirmed = false
            issue = nil
        }
    }

    @ViewBuilder
    private func review(_ result: CameraDevelopment) -> some View {
        let record = result.record
        if record.frames > 1 {
            HStack {
                Slider(value: Binding(get: { Double(frame) }, set: { value in
                    guard Int(value) != frame else { return }
                    preview = nil
                    frame = Int(value)
                }),
                       in: 0...Double(record.frames - 1), step: 1)
                    .accessibilityLabel(reference ? "Reference frame" : "Review frame")
                Text("\(frame + 1) / \(record.frames)").font(Desk.mono)
            }.disabled(operation != nil)
        }
        Text(record.transform.sourceEncoding).font(.caption).foregroundStyle(Desk.muted)
        if route.isLog {
            Text("Confirmed by you · \(record.transform.profile)").font(.caption)
        } else if let sensor = record.transform.sensor {
            Text("As shot · \(String(format: "%.0f", sensor.temperature)) K · \(String(format: "%+.1f", sensor.exposure)) EV")
                .font(.caption)
        }
        if let recovery = record.transform.recovery {
            Text(recovery.summary).font(.caption)
            if recovery.shadows > 0 {
                Text("Inspect the lifted shadows for noise.").font(.caption).foregroundStyle(Desk.muted)
            }
        }
        Text("\(record.width) × \(record.height) · \(record.transform.outputEncoding)").font(Desk.mono)
        Text(reference && route.isMovie
            ? "Scaled preview · Only the selected frame will be used as the reference."
            : "Scaled preview · Approve the full-resolution rendition for import.")
            .font(.caption).foregroundStyle(Desk.accent)
            .task(id: frame) {
                let index = frame
                do {
                    guard let renderer = studio.renderer else { throw ContractError.invalid("The renderer is unavailable.") }
                    let image = try await result.reviewImage(at: index, renderer: renderer)
                    try Task.checkCancellation()
                    if index == frame && self.result?.url == result.url {
                        issue = nil
                        preview = image
                    }
                } catch {
                    if !Task.isCancelled { issue = error.localizedDescription }
                }
            }
    }

    private func reset() {
        result?.discardPreview()
        preview = nil
        result = nil
        frame = 0
        issue = nil
        confirmed = false
    }

    private func checkSelection() throws {
        try Task.checkCancellation()
        guard studio.project == originalProject, studio.clip?.id == originalClip, studio.coordinator != nil else {
            throw ContractError.invalid("The selection changed. Reopen camera development for the current project.")
        }
    }

    private func develop() {
        guard let input, ready else { return }
        issue = nil
        operation = Task {
            defer {
                operation = nil
                sequenceProgress = nil
            }
            do {
                try checkSelection()
                let capabilities = try await NativeCapabilities.current()
                if route.isMovie { try NativeCapabilities.requireExport(preset: VideoEncodePreset.masterProRes422HQ.rawValue) }
                let developed = try await CameraDevelopment.prepare(input: input, route: route, library: studio.root,
                    cube: cube, profile: profile, fps: fps, exposure: exposure, capabilities: capabilities,
                    expectedFullRange: fullRange, recovery: recovery) { done, count in
                        sequenceProgress = "Developing full resolution · \(done) of \(count)"
                    }
                do { try checkSelection() }
                catch { developed.discardPreview(); throw error }
                result = developed
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    private func approve() {
        guard let result, preview != nil else { return }
        operation = Task {
            defer { operation = nil }
            do {
                try checkSelection()
                try await result.verifyForImport()
                try checkSelection()
                if let movie = result.movie {
                    if reference {
                        guard let state = studio.coordinator, let project = studio.project, let renderer = studio.renderer else {
                            throw ContractError.invalid("Open a project before choosing a reference.")
                        }
                        let capture = try await VideoReferenceCapture.prepare(source: movie, indices: [frame], renderer: renderer)
                        try checkSelection()
                        _ = try capture.publish(in: state, project: project, primary: frame,
                            facets: studio.facets.map(\.rawValue).sorted(), strength: studio.strength,
                            retaining: appending ? try studio.savedReferenceInputs(project: project, state: state) : [],
                            development: try CanonicalJSON.encode(result.record))
                        committed = true
                        try studio.refreshSavedReference()
                        studio.status = "Selected developed reference frame \(frame + 1)"
                    } else {
                        video.open(result.url, expectedDigest: result.record.outputSHA256,
                                   development: try CanonicalJSON.encode(result.record))
                    }
                } else {
                    studio.startStillImport(result.url, asReference: reference, appendReference: appending,
                                            expectedDigest: result.record.outputSHA256,
                                            development: try CanonicalJSON.encode(result.record))
                }
                committed = true
                dismiss()
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}

private extension CameraDevelopment {
    func reviewImage(at index: Int, renderer: ColorRenderer) async throws -> CGImage {
        let image: StillImage
        if let movie {
            image = try await VideoReferenceCapture.preview(source: movie, index: index, renderer: renderer)
        } else {
            image = try StillMedia.open(url)
        }
        let proxy = try image.preview(maxEdge: 1024, checkCancellation: Task.checkCancellation)
        return try StillMedia.displayImage(proxy.rgba, width: proxy.width, height: proxy.height)
    }
}
