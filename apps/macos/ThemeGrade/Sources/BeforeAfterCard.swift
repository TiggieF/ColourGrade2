import AppKit
import ImageIO
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import UniformTypeIdentifiers

/// One picture to share: the original and the graded photo side by side, with a title underneath (N27).
///
/// The halves touch, so ThemeGrade's own Learn Style reads a card as two copies of one shot.
enum BeforeAfterCard {
    static let maxHalfWidth = 1200

    /// The halves' size and the band's height for a photo of this shape.
    static func layout(width: Int, height: Int) -> (half: (width: Int, height: Int), band: Int) {
        let scale = min(1, Double(maxHalfWidth) / Double(max(1, width)))
        let half = (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
        return (half, max(44, half.1 / 12))
    }

    static func make(before: CGImage, after: CGImage, title: String) throws -> CGImage {
        let (half, band) = layout(width: after.width, height: after.height)
        let width = half.width * 2, height = half.height + band
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ContractError.invalid("The card couldn't be drawn.")
        }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(gray: 0.11, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(before, in: CGRect(x: 0, y: band, width: half.width, height: half.height))
        context.draw(after, in: CGRect(x: half.width, y: band, width: half.width, height: half.height))
        let size = CGFloat(band) * 0.36
        /// Draws one line from `x`, or ending at `x` when `fromRight`, cut short with … past `limit`.
        func draw(_ text: String, x: CGFloat, weight: NSFont.Weight, grey: CGFloat, limit: CGFloat, fromRight: Bool = false) {
            let attributed = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: grey, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(attributed)
            let shown = CTLineGetTypographicBounds(line, nil, nil, nil) > limit
                ? CTLineCreateTruncatedLine(line, limit, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: grey, alpha: 1),
                ]))) ?? line
                : line
            let shownWidth = CGFloat(CTLineGetTypographicBounds(shown, nil, nil, nil))
            context.textPosition = CGPoint(x: fromRight ? x - shownWidth : x, y: (CGFloat(band) - size) / 2 + size * 0.18)
            CTLineDraw(shown, context)
        }
        let margin = CGFloat(band) * 0.4, halfWidth = CGFloat(half.width)
        draw("Before", x: margin, weight: .regular, grey: 0.65, limit: halfWidth * 0.3)
        draw("After", x: halfWidth + margin, weight: .regular, grey: 0.65, limit: halfWidth * 0.3)
        // The photo's name ends at the right edge, under the graded half, clear of the After label.
        draw(title, x: halfWidth * 2 - margin, weight: .semibold, grey: 0.95, limit: halfWidth * 0.62 - margin, fromRight: true)
        guard let image = context.makeImage() else { throw ContractError.invalid("The card couldn't be drawn.") }
        return image
    }

    static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ContractError.invalid("The card couldn't be saved.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ContractError.invalid("The card couldn't be saved.") }
        return data as Data
    }
}

extension Studio {
    /// The open photo's card from its saved grade, at viewer size, with the crop.
    func beforeAfterCard() throws -> CGImage {
        guard let recipe, let sample = preview, let clip, let asset, let renderer else {
            throw ContractError.invalid("Open a photo first.")
        }
        let lookup = try lut(for: recipe)
        let plan = try stillPreviewPlan(for: recipe, gradeID: clip.workingGradeID)
        let graded = try StillGradeFramePlan.render(sample, recipe: recipe, lut: lookup, renderer: renderer, plan: plan).rgba
        let original = try renderer.render(sample.rgba, width: sample.width, height: sample.height,
                                           recipe: RecipeV1(sourceAssetID: recipe.sourceAssetID, clipInstanceID: recipe.clipInstanceID,
                                                            inputProfileID: recipe.inputProfileID),
                                           viewProfile: .sRGB).rgba
        var before = (rgba: original, width: sample.width, height: sample.height), after = (rgba: graded, width: sample.width, height: sample.height)
        if let frame = recipe.frame, !frame.isWhole {
            before = PhotoFrame.apply(original, width: sample.width, height: sample.height, frame: frame)
            after = PhotoFrame.apply(graded, width: sample.width, height: sample.height, frame: frame)
        }
        let title = (asset.name as NSString).deletingPathExtension
        return try BeforeAfterCard.make(before: StillMedia.displayImage(before.rgba, width: before.width, height: before.height),
                                        after: StillMedia.displayImage(after.rgba, width: after.width, height: after.height),
                                        title: title)
    }

    func exportBeforeAfter() {
        guard canExportStill, let asset else { return }
        do {
            let card = try beforeAfterCard()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.jpeg]
            panel.nameFieldStringValue = (asset.name as NSString).deletingPathExtension + " before and after.jpg"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try BeforeAfterCard.jpeg(card).write(to: url, options: .atomic)
            status = "Saved the before-and-after card."
        } catch {
            self.error = error.localizedDescription
        }
    }
}
