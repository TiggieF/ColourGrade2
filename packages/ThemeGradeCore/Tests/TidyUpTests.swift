import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ThemeGradeCore

/// N27-T05: blurred photos and near copies are suggested, and few originals are marked.
struct TidyUpTests {
    /// A photo-like picture: soft gradients with some edges.
    private func picture(_ width: Int, _ height: Int, seed: Int) -> [Float] {
        var out = [Float](repeating: 1, count: width * height * 4)
        let s = Float(seed)
        for y in 0..<height {
            for x in 0..<width {
                let i = 4 * (y * width + x), u = Float(x) / Float(width), v = Float(y) / Float(height)
                let edge: Float = ((x + seed * 37) / 23 + (y + seed * 11) / 17) % 3 == 0 ? 0.2 : 0
                out[i] = 0.2 + 0.4 * u + 0.15 * sin(7 * v + s) + edge
                out[i + 1] = 0.3 + 0.3 * v + 0.1 * cos(5 * u + 2 * s) + edge
                out[i + 2] = 0.35 + 0.2 * (1 - u) * v + edge
            }
        }
        return out
    }

    @Test func copiesOfMadeUpPicturesAreFound() {
        let width = 320, height = 240
        let pictures = (0..<6).map { picture(width, height, seed: $0) }
        var prints = pictures.map { TidyUp.fingerprint($0, width: width, height: height) }
        // A brighter copy of the third and a cropped copy of the fifth.
        let brighter = pictures[2].enumerated().map { $0.offset % 4 == 3 ? 1 : min(1, $0.element * 1.2 + 0.03) }
        prints.append(TidyUp.fingerprint(brighter, width: width, height: height))
        let cropped = Self.crop(pictures[4], width, height, by: 0.05, shift: 0.3)
        prints.append(TidyUp.fingerprint(cropped.rgba, width: cropped.width, height: cropped.height))
        #expect(TidyUp.nearCopies(prints) == [6: 2, 7: 4])
        // When the later one is the better photo, it is kept and the earlier one is the copy.
        #expect(TidyUp.nearCopies(prints, better: { $0 > $1 }) == [2: 6, 4: 7])
    }

    static func crop(_ rgba: [Float], _ width: Int, _ height: Int, by fraction: Double, shift: Double)
        -> (rgba: [Float], width: Int, height: Int) {
        let w = Int(Double(width) * (1 - fraction)), h = Int(Double(height) * (1 - fraction))
        let left = Int(Double(width - w) * shift), top = Int(Double(height - h) * (1 - shift))
        var out = [Float](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { for c in 0..<4 { out[4 * (y * w + x) + c] = rgba[4 * ((y + top) * width + x + left) + c] } } }
        return (out, w, h)
    }

    static func blurred(_ rgba: [Float], _ width: Int, _ height: Int, sigma: Double) -> [Float] {
        let radius = Int((3 * sigma).rounded(.up))
        let weights = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let total = weights.reduce(0, +)
        let kernel = weights.map { Float($0 / total) }
        var across = rgba, out = rgba
        for y in 0..<height { for x in 0..<width { for c in 0..<3 {
            var sum: Float = 0
            for k in -radius...radius { sum += kernel[k + radius] * rgba[4 * (y * width + min(width - 1, max(0, x + k))) + c] }
            across[4 * (y * width + x) + c] = sum
        } } }
        for y in 0..<height { for x in 0..<width { for c in 0..<3 {
            var sum: Float = 0
            for k in -radius...radius { sum += kernel[k + radius] * across[4 * (min(height - 1, max(0, y + k)) * width + x) + c] }
            out[4 * (y * width + x) + c] = sum
        } } }
        return out
    }

    /// The free photos at 1,600 pixels wide: 40 originals, 10 blurred and 10 near copies. Runs when
    /// THEMEGRADE_FREE_PHOTOS names the folder that tools/evaluation/free_photos.py downloaded them to.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_FREE_PHOTOS"] != nil))
    func freePhotos() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["THEMEGRADE_FREE_PHOTOS"]!)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        // Every third photo, so all six kinds are in.
        let chosen = stride(from: 0, to: files.count, by: 3).prefix(40).map { files[$0] }
        try #require(chosen.count == 40)
        func open(_ url: URL) throws -> (rgba: [Float], width: Int, height: Int) {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary))
            let w = image.width, h = image.height
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            let context = try #require(CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return (bytes.enumerated().map { $0.offset % 4 == 3 ? 1 : Float($0.element) / 255 }, w, h)
        }
        let originals = try chosen.map(open)
        var blurs: [Double] = [], prints: [TidyUp.Fingerprint] = []
        for photo in originals {
            blurs.append(try PhotoDetail.measure(photo.rgba, width: photo.width, height: photo.height).blur)
            prints.append(TidyUp.fingerprint(photo.rgba, width: photo.width, height: photo.height))
        }
        var blurredBlurs: [Double] = []
        for index in stride(from: 1, to: 40, by: 4) {
            let photo = originals[index]
            let soft = Self.blurred(photo.rgba, photo.width, photo.height, sigma: 3)
            blurredBlurs.append(try PhotoDetail.measure(soft, width: photo.width, height: photo.height).blur)
        }
        for (n, index) in stride(from: 3, to: 40, by: 4).enumerated() {
            let photo = originals[index]
            let cropped = Self.crop(photo.rgba, photo.width, photo.height, by: 0.05, shift: Double(n % 3) / 2)
            let stop: Float = n % 2 == 0 ? pow(2, 0.3) : pow(2, -0.3)
            // ±0.3 EV in linear light.
            let moved = cropped.rgba.enumerated().map { item -> Float in
                guard item.offset % 4 != 3 else { return 1 }
                let c = item.element, l = c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
                let m = min(1, l * stop)
                return m <= 0.0031308 ? m * 12.92 : 1.055 * pow(m, 1 / 2.4) - 0.055
            }
            prints.append(TidyUp.fingerprint(moved, width: cropped.width, height: cropped.height))
        }
        let copies = TidyUp.nearCopies(prints)
        let foundCopies = (40..<50).filter { copies[$0] == 3 + 4 * ($0 - 40) }.count
        let foundBlurred = blurredBlurs.filter { $0 >= TidyUp.blurLimit }.count
        let markedOriginals = Set(blurs.indices.filter { blurs[$0] >= TidyUp.blurLimit } + copies.keys.filter { $0 < 40 }).count
        print("N27-T05 blur of the originals: \(blurs.sorted())")
        print("N27-T05 blur of the blurred copies: \(blurredBlurs.sorted())")
        let closest = (0..<40).flatMap { a in (0..<40).filter { $0 > a }.map { TidyUp.likeness(prints[a], prints[$0]) } }.max() ?? 0
        let weakest = (40..<50).map { TidyUp.likeness(prints[3 + 4 * ($0 - 40)], prints[$0]) }.min() ?? 0
        print("N27-T05 near copies found \(foundCopies) of 10 (weakest likeness \(weakest)), blurred found \(foundBlurred) of 10, originals marked \(markedOriginals) of 40 (closest two originals \(closest))")
        #expect(foundCopies >= 9 && foundBlurred >= 9 && markedOriginals <= 2)
    }
}
