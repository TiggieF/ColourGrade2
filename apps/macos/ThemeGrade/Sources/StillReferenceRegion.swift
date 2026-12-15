import SwiftUI
import ThemeGradeContracts
import ThemeGradeMasks

struct StillReferenceRectangle: Equatable, Sendable {
    static let maximum = 1_000_000
    let minX: Int
    let minY: Int
    let maxX: Int
    let maxY: Int

    init(_ minX: Int, _ minY: Int, _ maxX: Int, _ maxY: Int) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    var boundsPPM: [Int] { [minX, minY, maxX, maxY] }

    var isValid: Bool {
        minX >= 0 && minY >= 0 && minX < maxX && minY < maxY
            && maxX <= Self.maximum && maxY <= Self.maximum
    }

    static func dragged(from start: MaskPoint, to end: MaskPoint,
                        using mapping: MaskPreviewMapping) -> Self? {
        guard let first = mapping.sourcePoint(at: start) else { return nil }
        let bounds = mapping.displayBounds
        let clipped = MaskPoint(x: min(max(end.x, bounds.x), bounds.x + bounds.width),
                                y: min(max(end.y, bounds.y), bounds.y + bounds.height))
        guard let last = mapping.sourcePoint(at: clipped) else { return nil }
        let scale = Double(maximum)
        func ppm(_ value: Double) -> Int { Int((value * scale).rounded()) }
        let rectangle = Self(ppm(min(first.x, last.x)), ppm(min(first.y, last.y)),
                             ppm(max(first.x, last.x)), ppm(max(first.y, last.y)))
        return rectangle.isValid ? rectangle : nil
    }

    /// The smallest box holding every covered sample of a saved mask, so a protected area can be outlined (N13).
    static func covering(_ plane: MaskPlane) -> Self? {
        let width = plane.size.width
        let height = plane.size.height
        var minX = width, minY = height, maxX = -1, maxY = -1
        plane.littleEndianBytes.withUnsafeBytes { raw in
            for y in 0..<height {
                for x in 0..<width {
                    let at = (y * width + x) * 2
                    guard raw[at] != 0 || raw[at + 1] != 0 else { continue }
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= 0 else { return nil }
        func ppm(_ value: Int, of count: Int) -> Int { Int((Double(value) / Double(count) * Double(maximum)).rounded()) }
        let box = Self(ppm(minX, of: width), ppm(minY, of: height), ppm(maxX + 1, of: width), ppm(maxY + 1, of: height))
        return box.isValid ? box : nil
    }

    func displayBounds(in image: MaskViewRect) -> CGRect {
        let scale = Double(Self.maximum)
        return CGRect(x: image.x + Double(minX) * image.width / scale,
                      y: image.y + Double(minY) * image.height / scale,
                      width: Double(maxX - minX) * image.width / scale,
                      height: Double(maxY - minY) * image.height / scale)
    }
}

enum StillReferenceRegionTarget: Sendable {
    case source, reference
}

struct StillReferenceRegionControls: View {
    let studio: Studio
    var protection = false
    @Environment(WorkspaceUI.self) private var ui
    @State private var request: Request?

    private enum Action {
        case matchSource, matchReference, protect(ProtectionSubject)

        var checksSkin: Bool {
            if case .protect(.skin) = self { return true }
            return false
        }

        var title: String {
            switch self {
            case .matchSource: "Source Region"
            case .matchReference: "Reference Region"
            case .protect(let subject): "Protect " + subject.rawValue.lowercased()
            }
        }
    }

    private struct Request: Identifiable {
        let id = UUID()
        let action: Action
        let picture: CGImage
        let initial: StillReferenceRectangle?
        let projectID: UUID
        let clipID: UUID
        let sourceDigest: String
        let workingGradeID: UUID
        let referenceID: UUID?
        let referenceDigest: String?
        let suggestion: ProtectionSuggestion?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if protection {
                protectionControls
            } else {
                DeskHeader("Match a region", "viewfinder")
                DeskHint("Mark an area in your photo and the matching area in the reference. Only that part of the photo changes.")
                HStack {
                    Button(studio.stillSourceRegion == nil ? "Select Source Region…" : "Edit Source Region…") {
                        open(.matchSource, picture: studio.originalImage, initial: studio.stillSourceRegion)
                    }.disabled(studio.originalImage == nil || studio.isBusy)
                    if studio.stillSourceRegion != nil {
                        Button("Clear") { studio.setStillReferenceRegion(nil, for: .source) }
                            .accessibilityLabel("Clear source region")
                    }
                }
                HStack {
                    Button(studio.stillReferenceRegion == nil ? "Select Reference Region…" : "Edit Reference Region…") {
                        open(.matchReference, picture: studio.referenceImage, initial: studio.stillReferenceRegion)
                    }.disabled(studio.referenceImage == nil || studio.isBusy)
                    if studio.stillReferenceRegion != nil {
                        Button("Clear") { studio.setStillReferenceRegion(nil, for: .reference) }
                            .accessibilityLabel("Clear reference region")
                    }
                }
                if let source = studio.stillSourceRegion, let target = studio.stillReferenceRegion,
                   let result = studio.resultImage, let ref = studio.referenceImage {
                    PreviewSample(image: result, region: source) { current in
                        PreviewSample(image: ref, region: target) { wanted in
                            if let current, let wanted {
                                VStack(alignment: .leading, spacing: 7) {
                                    DeskCaption("Average colours · sRGB")
                                    HStack {
                                        ColourReadout(value: current.mean)
                                        Image(systemName: "arrow.right").foregroundStyle(Desk.muted)
                                        ColourReadout(value: wanted.mean)
                                    }
                                    Text("Result − ref   " + current.mean.offset(from: wanted.mean)).font(Desk.mono)
                                }
                            }
                        }
                    }
                }
                Button("Match Selected Areas") { studio.fitSelectedStillRegions() }
                    .disabled(studio.stillSourceRegion == nil || studio.stillReferenceRegion == nil
                              || studio.isBusy || studio.draft != nil)
                if studio.pendingStillRegionFit != nil {
                    HStack {
                        Button("Use Region Match") {
                            do { try studio.applyStillRegionFit() }
                            catch { studio.error = error.localizedDescription }
                        }.buttonStyle(.borderedProminent)
                        Button("Discard") { studio.discardStillRegionFit() }
                    }.disabled(studio.isBusy || studio.draft != nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A box drawn on the photo opens the same picker with that box filled in (N13).
        .onChange(of: ui.protectBox) { _, box in
            guard protection, let box else { return }
            ui.protectBox = nil
            open(.protect(.custom), picture: studio.resultImage, initial: box)
        }
        .sheet(item: $request) { request in
            StillReferenceRegionPicker(image: request.picture, title: request.action.title,
                protecting: protection, initial: request.initial,
                originalSkin: request.action.checksSkin ? studio.originalImage : nil) {
                try save($0, request: request)
            }
        }
    }

    @ViewBuilder private var protectionControls: some View {
        let locks = studio.recipe?.appearanceLocks ?? []
        HStack {
            DeskHeader("Protect colours", "shield")
            Spacer()
            HelpLink(.protect)
        }
        DeskHint("Drag a box on the photo, or choose what to protect below. Everything inside keeps its current colours as you grade.")
        ForEach(ProtectionSubject.allCases, id: \.self) { subject in
            Button {
                open(.protect(subject), picture: studio.resultImage)
            } label: {
                HStack {
                    Label(subject.rawValue, systemImage: subject.symbol)
                    Spacer()
                    Image(systemName: "plus")
                }
            }.buttonStyle(DeskButton()).disabled(!studio.canProtectStill)
        }
        if !studio.canProtectStill && locks.count < 4 {
            DeskHint("Go back to the current version and let its preview finish before protecting an area.")
        }
        ProtectionSuggestionList(studio: studio) { suggestion in
            guard let checked = studio.checkedProtectionSuggestion(suggestion.id) else { return }
            open(.protect(checked.subject), picture: studio.resultImage, initial: checked.bounds, suggestion: checked)
        }
        Divider()
        DeskCaption("Protected areas   \(locks.count) / 4")
        ForEach(Array(locks.enumerated()), id: \.element.id) { index, lock in
            let label = studio.protectionLabels[lock.id] ?? "Region"
            HStack {
                Image(systemName: "lock.fill").foregroundStyle(Desk.accent)
                Text("\(index + 1) · \(label)")
                Spacer()
                Button("Remove") {
                    do { try studio.removeStillProtection(lock.id) }
                    catch { studio.error = error.localizedDescription }
                }.accessibilityLabel("Remove protection \(label) \(index + 1)")
            }.disabled(studio.isBusy || studio.draft != nil || studio.activeCandidate != nil || studio.pendingStillRegionFit != nil)
        }
        DeskHint("Keep each box tight so nearby colours can still change.")
    }

    private func open(_ action: Action, picture: CGImage?, initial: StillReferenceRectangle? = nil,
                      suggestion: ProtectionSuggestion? = nil) {
        guard let picture, let project = studio.project, let clip = studio.clip,
              let digest = studio.asset?.sha256 else { return }
        request = Request(action: action, picture: picture, initial: initial,
            projectID: project.id, clipID: clip.id, sourceDigest: digest, workingGradeID: clip.workingGradeID,
            referenceID: studio.primaryReference?.id, referenceDigest: studio.primaryReference?.imageDigest,
            suggestion: suggestion)
    }

    private func save(_ rectangle: StillReferenceRectangle, request: Request) throws {
        guard studio.project?.id == request.projectID, studio.clip?.id == request.clipID,
              studio.asset?.sha256 == request.sourceDigest else {
            throw ContractError.invalid("The source changed. Open the region picker again.")
        }
        switch request.action {
        case .matchSource:
            studio.setStillReferenceRegion(rectangle, for: .source)
        case .matchReference:
            guard studio.primaryReference?.id == request.referenceID,
                  studio.primaryReference?.imageDigest == request.referenceDigest else {
                throw ContractError.invalid("The reference changed. Open the region picker again.")
            }
            studio.setStillReferenceRegion(rectangle, for: .reference)
        case .protect(let subject):
            guard studio.clip?.workingGradeID == request.workingGradeID, studio.canProtectStill,
                  studio.resultImage === request.picture else {
                throw ContractError.invalid("The saved treatment changed. Open the region picker again.")
            }
            if let suggestion = request.suggestion {
                try studio.protectSuggestedArea(rectangle, suggestion: suggestion)
            } else {
                try studio.protectStillRegion(rectangle, subject: subject)
            }
        }
    }
}

struct StillReferenceRegionPicker: View {
    let image: CGImage
    let title: String
    let protecting: Bool
    let originalSkin: CGImage?
    private let confirmLabel: String
    let onSave: (StillReferenceRectangle) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var region: StillReferenceRectangle
    @State private var issue: String?
    @State private var hexTarget = ""

    init(image: CGImage, title: String, protecting: Bool, initial: StillReferenceRectangle?,
         originalSkin: CGImage? = nil, confirmLabel: String? = nil,
         onSave: @escaping (StillReferenceRectangle) throws -> Void) {
        self.image = image
        self.title = title
        self.protecting = protecting
        self.originalSkin = originalSkin
        self.confirmLabel = confirmLabel ?? (protecting ? "Protect Region" : "Use Region")
        self.onSave = onSave
        _region = State(initialValue: initial ?? StillReferenceRectangle(250_000, 250_000, 750_000, 750_000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(protecting ? "Choose the part of the photo that will keep its currently saved appearance."
                            : "Drag a rectangle on the image or adjust its edges below.")
                .foregroundStyle(Desk.muted)
            GeometryReader { layout in
                let viewport = MaskViewRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
                if let mapping = try? MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: image.width,
                                                         orientedSourceHeight: image.height) {
                    let bounds = mapping.displayBounds
                    ZStack {
                        Color.black
                        Image(decorative: image, scale: 1).resizable()
                            .frame(width: bounds.width, height: bounds.height)
                            .position(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
                        if region.isValid {
                            let display = region.displayBounds(in: bounds)
                            Rectangle().strokeBorder(.black, lineWidth: 3)
                                .overlay(Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5))
                                .frame(width: display.width, height: display.height)
                                .position(x: display.midX, y: display.midY)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3).onChanged { value in
                        let start = MaskPoint(x: value.startLocation.x, y: value.startLocation.y)
                        let end = MaskPoint(x: value.location.x, y: value.location.y)
                        if let dragged = StillReferenceRectangle.dragged(from: start, to: end, using: mapping) {
                            region = dragged
                        }
                    })
                    .accessibilityHidden(true)
                }
            }.frame(height: 300)
            if region.isValid {
                PreviewSample(image: image, region: region) { measured in
                    HStack(spacing: 9) {
                        Text("Average colour").font(.caption)
                        if let measured { ColourReadout(value: measured.mean) }
                        if protecting {
                            Spacer()
                            TextField("Target #RRGGBB", text: $hexTarget).frame(width: 130)
                                .accessibilityLabel("Optional sRGB target for comparison only")
                            if let target = PreviewColour(hex: hexTarget), let measured {
                                Text(measured.mean.offset(from: target)).font(Desk.mono)
                            } else if !hexTarget.isEmpty {
                                Text("Use six hex digits").font(.caption)
                            }
                        }
                    }.frame(height: 24)
                    if let originalSkin, let measured {
                        PreviewSample(image: originalSkin, region: region) { baseline in
                            if let baseline, measured.mean.hasLargeCastShift(from: baseline.mean) {
                                Label("Skin colour shifted from the original. Check the grade before locking it.",
                                      systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
                if protecting {
                    Text("The optional target checks the preview only. The lock keeps the saved colours inside the box.")
                        .font(.caption).foregroundStyle(Desk.muted)
                }
            }
            edge("Left edge", at: 0)
            edge("Top edge", at: 1)
            edge("Right edge", at: 2)
            edge("Bottom edge", at: 3)
            if !region.isValid {
                Text("Keep the right and bottom edges beyond the left and top edges.")
                    .font(.caption)
                    .foregroundStyle(Desk.muted)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirmLabel) {
                    do { try onSave(region); dismiss() }
                    catch { issue = error.localizedDescription }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!region.isValid)
            }
        }.padding(16).frame(width: 560)
    }

    private func edge(_ label: String, at index: Int) -> some View {
        let scale = Double(StillReferenceRectangle.maximum)
        let location = Double(region.boundsPPM[index]) / scale
        let percentage = location.formatted(.percent.precision(.fractionLength(0)))
        return HStack {
            Text(label).frame(width: 80, alignment: .leading).accessibilityHidden(true)
            Slider(value: Binding(get: { location }, set: { value in
                var bounds = region.boundsPPM
                bounds[index] = Int((value * scale).rounded())
                region = StillReferenceRectangle(bounds[0], bounds[1], bounds[2], bounds[3])
            }), in: 0...1, step: 0.01)
                .accessibilityLabel(label)
                .accessibilityValue(percentage)
            Text(percentage).monospacedDigit().frame(width: 42, alignment: .trailing).accessibilityHidden(true)
        }
    }
}
