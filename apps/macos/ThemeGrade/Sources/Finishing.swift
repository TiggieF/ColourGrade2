import SwiftUI
import ThemeGradeContracts
import ThemeGradeCore

/// Noise reduction, added effects, crop and straighten for a photo (N33). Each change is a new version, like a slider.
extension Studio {
    var visibleFinish: FinishV1 { (draft ?? recipe)?.finish ?? FinishV1() }
    var visibleFrame: FrameV1 { (draft ?? recipe)?.frame ?? FrameV1() }

    func setFinish(_ key: WritableKeyPath<FinishV1, Double>, _ value: Double) {
        change { recipe in
            var finish = recipe.finish ?? FinishV1()
            finish[keyPath: key] = value
            recipe.finish = finish.isEmpty ? nil : finish
        }
        if key == \.noise, value == 0, showsRemovedNoise { showsRemovedNoise = false }
    }

    func setFrame(_ update: (inout FrameV1) -> Void) {
        change { recipe in
            var frame = recipe.frame ?? FrameV1()
            update(&frame)
            recipe.frame = frame.isWhole ? nil : frame
        }
    }

    func resetFinish() {
        guard var next = recipe, next.finish != nil else { return }
        draft = nil
        showsRemovedNoise = false
        next.finish = nil
        commit(next, label: "Remove Finish")
    }

    func resetFrame() {
        guard var next = recipe, next.frame != nil else { return }
        draft = nil
        next.frame = nil
        commit(next, label: "Remove Crop")
    }

    func toggleRemovedNoise() {
        showsRemovedNoise.toggle()
        try? renderViewer()
    }
}

/// The crop shapes offered, as width and height; 0:0 is the photo's own shape.
enum CropShape: String, CaseIterable, Identifiable {
    case original = "Original", square = "1:1", portrait = "4:5", story = "9:16", wide = "16:9", classic = "3:2", tall = "2:3"
    var id: String { rawValue }
    var aspect: (Int, Int) {
        switch self {
        case .original: (0, 0)
        case .square: (1, 1)
        case .portrait: (4, 5)
        case .story: (9, 16)
        case .wide: (16, 9)
        case .classic: (3, 2)
        case .tall: (2, 3)
        }
    }
    static func of(_ frame: FrameV1) -> CropShape {
        allCases.first { $0.aspect == (frame.aspectWidth, frame.aspectHeight) } ?? .original
    }
}

struct FinishSection: View {
    let studio: Studio

    var body: some View {
        let finish = studio.visibleFinish
        Group {
            HStack {
                DeskHeader("Noise and Finish", "circle.dotted")
                Spacer()
                if studio.recipe?.finish != nil {
                    Button("Remove") { studio.resetFinish() }.help("Take noise reduction and the added effects off this photo")
                }
            }
            AdjustmentSlider(label: "Noise Reduction", value: finish.noise, scale: .amount,
                             set: { studio.setFinish(\.noise, $0) }, commit: { studio.commitDraft(label: "Noise Reduction") })
            Toggle("Show What It Removes", isOn: Binding(get: { studio.showsRemovedNoise }, set: { _ in studio.toggleRemovedNoise() }))
                .disabled(finish.noise == 0)
                .help("Grey where nothing changed. If faces, hair or fabric show up, it is too strong.")
            DeskCaption("Added effects")
            AdjustmentSlider(label: "Glow", value: finish.glow, scale: .amount,
                             set: { studio.setFinish(\.glow, $0) }, commit: { studio.commitDraft(label: "Glow") })
            AdjustmentSlider(label: "Soft Highlights", value: finish.soft, scale: .amount,
                             set: { studio.setFinish(\.soft, $0) }, commit: { studio.commitDraft(label: "Soft Highlights") })
            AdjustmentSlider(label: "Grain", value: finish.grain, scale: .amount,
                             set: { studio.setFinish(\.grain, $0) }, commit: { studio.commitDraft(label: "Grain") })
            AdjustmentSlider(label: "Grain Size", value: finish.grainSize, scale: .amount,
                             set: { studio.setFinish(\.grainSize, $0) }, commit: { studio.commitDraft(label: "Grain Size") })
                .disabled(finish.grain == 0)
            DeskHint("Glow spreads light from the brightest parts, Soft Highlights rounds off near-white, and Grain adds fine texture that is the same each time. They are effects added to the photo, not a copy of any film.")
        }
    }
}

struct CropSection: View {
    let studio: Studio

    var body: some View {
        let frame = studio.visibleFrame
        Group {
            HStack {
                DeskHeader("Crop and Straighten", "crop.rotate")
                Spacer()
                if studio.recipe?.frame != nil {
                    Button("Reset") { studio.resetFrame() }.help("Show the whole photo again")
                }
            }
            Picker("Shape", selection: Binding(get: { CropShape.of(frame) }, set: { shape in
                studio.setFrame { $0.aspectWidth = shape.aspect.0; $0.aspectHeight = shape.aspect.1 }
                studio.commitDraft(label: "Crop \(shape.rawValue)")
            })) {
                ForEach(CropShape.allCases) { Text($0.rawValue).tag($0) }
            }
            AdjustmentSlider(label: "Straighten", value: frame.angle, scale: .straighten,
                             set: { value in studio.setFrame { $0.angle = value } }, commit: { studio.commitDraft(label: "Straighten") })
            AdjustmentSlider(label: "Crop Size", value: frame.scale, scale: .cropSize,
                             set: { value in studio.setFrame { $0.scale = value } }, commit: { studio.commitDraft(label: "Crop Size") })
            AdjustmentSlider(label: "Across", value: frame.centreX, scale: .place,
                             set: { value in studio.setFrame { $0.centreX = value } }, commit: { studio.commitDraft(label: "Move Crop") })
                .disabled(frame.isWhole)
            AdjustmentSlider(label: "Down", value: frame.centreY, scale: .place,
                             set: { value in studio.setFrame { $0.centreY = value } }, commit: { studio.commitDraft(label: "Move Crop") })
                .disabled(frame.isWhole)
            DeskHint("The frame on the photo shows what the export keeps. Straightening crops in just enough to leave no empty corners. Set a size for posting in Settings → Export.")
        }
    }
}

/// The crop drawn over the photo: the area left out is dimmed, with thirds inside the frame.
struct CropOverlay: View {
    let frame: FrameV1
    let photoWidth: Int
    let photoHeight: Int
    /// Where the photo sits in this view.
    let placed: CGRect

    var body: some View {
        Canvas { context, size in
            let crop = PhotoFrame.crop(width: photoWidth, height: photoHeight, frame: frame)
            let sx = placed.width / CGFloat(photoWidth), sy = placed.height / CGFloat(photoHeight)
            let corners = crop.corners.map { CGPoint(x: placed.minX + CGFloat($0.x) * sx, y: placed.minY + CGFloat($0.y) * sy) }
            var outline = Path()
            outline.addLines(corners)
            outline.closeSubpath()
            var outside = Path(placed)
            outside.addPath(outline)
            context.fill(outside, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
            context.stroke(outline, with: .color(.white), lineWidth: 1.5)
            func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
            var thirds = Path()
            for t in [CGFloat(1) / 3, CGFloat(2) / 3] {
                thirds.move(to: mix(corners[0], corners[1], t)); thirds.addLine(to: mix(corners[3], corners[2], t))
                thirds.move(to: mix(corners[0], corners[3], t)); thirds.addLine(to: mix(corners[1], corners[2], t))
            }
            context.stroke(thirds, with: .color(.white.opacity(0.45)), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
