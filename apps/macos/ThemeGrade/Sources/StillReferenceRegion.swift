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
    @State private var request: Request?

    private enum Action {
        case matchSource, matchReference, protect

        var title: String {
            switch self {
            case .matchSource: "Source Region"
            case .matchReference: "Reference Region"
            case .protect: "Region to Protect"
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
    }

    var body: some View {
        GroupBox("Reference Regions") {
            VStack(alignment: .leading, spacing: 8) {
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
                Button("Match Selected Regions") { studio.fitSelectedStillRegions() }
                    .disabled(studio.stillSourceRegion == nil || studio.stillReferenceRegion == nil
                              || studio.isBusy || studio.draft != nil)
                if studio.pendingStillRegionFit != nil {
                    HStack {
                        Button("Apply Region Match") {
                            do { try studio.applyStillRegionFit() }
                            catch { studio.error = error.localizedDescription }
                        }.buttonStyle(.borderedProminent)
                        Button("Discard") { studio.discardStillRegionFit() }
                    }.disabled(studio.isBusy || studio.draft != nil)
                }
                Divider()
                let locks = studio.recipe?.appearanceLocks ?? []
                Button("Protect Source Region…") {
                    open(.protect, picture: studio.originalImage)
                }.disabled(studio.originalImage == nil || studio.isBusy || studio.draft != nil || locks.count >= 4)
                ForEach(Array(locks.enumerated()), id: \.element.id) { index, lock in
                    HStack {
                        Text("Protected region \(index + 1)")
                        Spacer()
                        Button("Unlock") {
                            do { try studio.removeStillProtection(lock.id) }
                            catch { studio.error = error.localizedDescription }
                        }.accessibilityLabel("Unlock protected region \(index + 1)")
                    }.disabled(studio.isBusy || studio.draft != nil)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $request) { request in
            StillReferenceRegionPicker(image: request.picture, title: request.action.title,
                protecting: request.action == .protect, initial: request.initial) {
                try save($0, request: request)
            }
        }
    }

    private func open(_ action: Action, picture: CGImage?, initial: StillReferenceRectangle? = nil) {
        guard let picture, let project = studio.project, let clip = studio.clip,
              let digest = studio.asset?.sha256 else { return }
        request = Request(action: action, picture: picture, initial: initial,
            projectID: project.id, clipID: clip.id, sourceDigest: digest, workingGradeID: clip.workingGradeID,
            referenceID: studio.primaryReference?.id, referenceDigest: studio.primaryReference?.imageDigest)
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
        case .protect:
            guard studio.clip?.workingGradeID == request.workingGradeID else {
                throw ContractError.invalid("The saved treatment changed. Open the region picker again.")
            }
            try studio.protectStillRegion(rectangle)
        }
    }
}

struct StillReferenceRegionPicker: View {
    let image: CGImage
    let title: String
    let protecting: Bool
    let onSave: (StillReferenceRectangle) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var region: StillReferenceRectangle
    @State private var issue: String?

    init(image: CGImage, title: String, protecting: Bool, initial: StillReferenceRectangle?,
         onSave: @escaping (StillReferenceRectangle) throws -> Void) {
        self.image = image
        self.title = title
        self.protecting = protecting
        self.onSave = onSave
        _region = State(initialValue: initial ?? StillReferenceRectangle(250_000, 250_000, 750_000, 750_000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(protecting ? "Choose the part of the photo that will keep its currently saved appearance."
                            : "Drag a rectangle on the image or adjust its edges below.")
                .foregroundStyle(.secondary)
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
                            Rectangle().fill(.orange.opacity(0.16)).overlay(Rectangle().strokeBorder(.orange, lineWidth: 2))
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
            edge("Left edge", at: 0)
            edge("Top edge", at: 1)
            edge("Right edge", at: 2)
            edge("Bottom edge", at: 3)
            if !region.isValid {
                Text("Keep the right and bottom edges beyond the left and top edges.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button(protecting ? "Protect Region" : "Use Region") {
                    do { try onSave(region); dismiss() }
                    catch { issue = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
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
