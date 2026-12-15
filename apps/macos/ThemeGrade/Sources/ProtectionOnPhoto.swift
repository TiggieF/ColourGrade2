import SwiftUI
import ThemeGradeMasks

/// Protected areas drawn on the photo while Protect is open, and a drag that starts a new one (N13).
/// The drag only proposes a box: the area picker opens with it filled in, and saving still goes through
/// `protectStillRegion` from there.
struct ProtectedAreasOnPhoto: View {
    struct Area: Identifiable {
        let id: UUID
        let number: Int
        let label: String
        let box: StillReferenceRectangle
    }

    let areas: [Area]
    let imageWidth: Int
    let imageHeight: Int
    /// False when another area can't be added now, so a drag does nothing and pinch reaches the viewer.
    let canDraw: Bool
    let drew: (StillReferenceRectangle) -> Void
    @State private var dragging: CGRect?

    var body: some View {
        GeometryReader { layout in
            let viewport = MaskViewRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
            if let mapping = try? MaskPreviewMapping(aspectFitIn: viewport, orientedSourceWidth: imageWidth,
                                                     orientedSourceHeight: imageHeight) {
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle())
                    ForEach(areas) { area in outline(area, in: mapping) }
                    if let dragging {
                        Rectangle().strokeBorder(.black.opacity(0.75), lineWidth: 3)
                            .overlay(Rectangle().strokeBorder(Desk.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                            .frame(width: dragging.width, height: dragging.height)
                            .position(x: dragging.midX, y: dragging.midY)
                    }
                }
                .gesture(DragGesture(minimumDistance: 6).onChanged { value in
                    guard canDraw, mapping.sourcePoint(at: point(value.startLocation)) != nil else { return }
                    dragging = Self.visible(from: value.startLocation, to: value.location, in: mapping.displayBounds)
                }.onEnded { value in
                    defer { dragging = nil }
                    guard canDraw, let box = StillReferenceRectangle.dragged(
                        from: point(value.startLocation), to: point(value.location), using: mapping) else { return }
                    drew(box)
                })
                .allowsHitTesting(canDraw)
            }
        }
        .accessibilityHidden(true)
    }

    private func outline(_ area: Area, in mapping: MaskPreviewMapping) -> some View {
        let box = area.box.displayBounds(in: mapping.displayBounds)
        return Rectangle().strokeBorder(.black.opacity(0.7), lineWidth: 3.5)
            .overlay(Rectangle().strokeBorder(Desk.accent, lineWidth: 1.5))
            .overlay(alignment: .topLeading) {
                Label("\(area.number) · \(area.label)", systemImage: "lock.fill")
                    .font(Desk.micro).foregroundStyle(Desk.canvas).lineLimit(1)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Desk.accent, in: RoundedRectangle(cornerRadius: 3))
                    .offset(x: 3, y: 3)
            }
            .frame(width: box.width, height: box.height)
            .position(x: box.midX, y: box.midY)
            .allowsHitTesting(false)
    }

    private func point(_ location: CGPoint) -> MaskPoint { MaskPoint(x: location.x, y: location.y) }

    /// The drag rectangle as drawn, held inside the photo.
    static func visible(from start: CGPoint, to end: CGPoint, in image: MaskViewRect) -> CGRect {
        let clipped = CGPoint(x: min(max(end.x, image.x), image.x + image.width),
                              y: min(max(end.y, image.y), image.y + image.height))
        return CGRect(x: min(start.x, clipped.x), y: min(start.y, clipped.y),
                      width: abs(clipped.x - start.x), height: abs(clipped.y - start.y))
    }
}

extension Studio {
    /// The saved protected areas of the open photo in list order, for the outlines.
    var protectedAreasOnPhoto: [ProtectedAreasOnPhoto.Area] {
        (recipe?.appearanceLocks ?? []).enumerated().compactMap { index, lock in
            protectionBoxes[lock.id].map { .init(id: lock.id, number: index + 1,
                                                 label: protectionLabels[lock.id] ?? "Region", box: $0) }
        }
    }
}
