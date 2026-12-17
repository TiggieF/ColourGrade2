import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers
@testable import ThemeGrade

@MainActor
struct PhoneStillImportTests {
    private func photo(_ type: UTType, space: CFString, orientation: Int) throws -> Data {
        let colourSpace = try #require(CGColorSpace(name: space))
        let context = try #require(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8,
            bytesPerRow: 0, space: colourSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let colour = try #require(CGColor(colorSpace: colourSpace, components: [0.65, 0.3, 0.2, 1]))
        context.setFillColor(colour)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let bytes = NSMutableData()
        let writer = try #require(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
        let image = try #require(context.makeImage())
        CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        try #require(CGImageDestinationFinalize(writer))
        return bytes as Data
    }

    @Test func p3PixelsConvertAndExistingSRGBStaysOnItsNormalRoute() throws {
        let png = try photo(.png, space: CGColorSpace.displayP3, orientation: 6)
        let converted = try StillMedia.phoneRendition(png)
        let p3 = try #require(converted)
        #expect(p3.input.contains("Display P3"))
        #expect(p3.photo.width == 48 && p3.photo.height == 64)
        // Independent conversion of quantised P3 codes through the D65
        // Display P3-to-linear-sRGB matrix, then the sRGB transfer function.
        let codes: [Double] = [166.0 / 255, 77.0 / 255, 51.0 / 255]
        let rgb = codes.map { pow(($0 + 0.055) / 1.055, 2.4) }
        let matrix = [[1.224940, -0.224940, 0.0], [-0.042057, 1.042057, 0.0], [-0.019638, -0.078636, 1.098274]]
        for channel in 0..<3 {
            let linear = zip(matrix[channel], rgb).reduce(0.0) { $0 + $1.0 * $1.1 }
            let expected = 1.055 * pow(linear, 1.0 / 2.4) - 0.055
            #expect(abs(Double(p3.photo.rgba[channel]) - expected) < 0.009)
        }
        let input = try photo(.png, space: CGColorSpace.sRGB, orientation: 1)
        #expect(try StillMedia.phoneRendition(input) == nil)
        let heic = try photo(.heic, space: CGColorSpace.sRGB, orientation: 1)
        #expect(try StillMedia.phoneRendition(heic)?.input.contains("HEIC · sRGB") == true)
        let p3JPEG = try photo(.jpeg, space: CGColorSpace.displayP3, orientation: 1)
        #expect(try StillMedia.phoneRendition(p3JPEG)?.input.contains("JPEG · Display P3") == true)
        // Adobe RGB is converted on import; the direct still route still refuses it.
        let adobe = try photo(.jpeg, space: CGColorSpace.adobeRGB1998, orientation: 1)
        #expect(try StillMedia.phoneRendition(adobe)?.input.contains("JPEG · Adobe RGB (1998)") == true)
        #expect(throws: StillMediaError.self) { try StillMedia.open(adobe) }
    }

    @available(macOS 15, *)
    private func hdrFiles(in folder: URL) throws -> (gain: URL, pq: URL) {
        func patches(_ values: [CGFloat]) throws -> CIImage {
            let space = try #require(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
            let images = try values.enumerated().map { i, value in
                let shade = try #require(CIColor(red: value, green: value, blue: value, alpha: 1, colorSpace: space))
                return CIImage(color: shade).cropped(to: CGRect(x: i * 16, y: 0, width: 16, height: 48))
            }
            let first = try #require(images.first)
            return images.dropFirst().reduce(first) { $0.composited(over: $1) }
        }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let hdr = try patches([0.05, 0.3, 1.4, 3])
        let sdr = try patches([0.05, 0.3, 0.55, 0.8])
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let pqSpace = try #require(CGColorSpace(name: CGColorSpace.itur_2100_PQ))
        let gain = folder.appending(path: "Gain Map.heic")
        let pq = folder.appending(path: "PQ.heic")
        try context.writeHEIFRepresentation(of: sdr, to: gain, format: .RGBA8, colorSpace: p3, options: [.hdrImage: hdr])
        try context.writeHEIF10Representation(of: hdr, to: pq, colorSpace: pqSpace, options: [:])
        return (gain, pq)
    }

    @Test @available(macOS 15, *)
    func phoneSourceAndHDRReferencesReplayFromPortableProject() async throws {
        _ = try await NativeCapabilities.current()
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let library = root.appending(path: "Library")
        let studio = Studio(root: library, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let state = try #require(studio.coordinator)
        let original = root.appending(path: "Portrait.heic")
        let p3 = try photo(.heic, space: CGColorSpace.displayP3, orientation: 6)
        try p3.write(to: original)
        let hdr = try hdrFiles(in: root)
        await studio.startStillImport(original)?.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let asset = try #require(studio.asset)
        #expect(asset.width == 48 && asset.height == 64)
        let sourceRecord = try #require(MatchInput(library: state, asset: asset).development)
        #expect(sourceRecord.originalSHA256 == ContentDigest.sha256(p3))
        #expect(sourceRecord.transform.sourceEncoding.contains("HEIC · Display P3"))
        var saved: [UUID: Data] = [:]
        for (url, input, treatment) in [(hdr.gain, "gain map", "Used the SDR"), (hdr.pq, "PQ", "tone mapped")] {
            let bytes = try Data(contentsOf: url)
            await studio.startStillImport(url, asReference: true, appendReference: true)?.value
            try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
            let select = try #require(studio.selectedReferences.first)
            let record = try #require(MatchInput(library: state, asset: state.asset(id: select.sourceAssetID)).development)
            #expect(record.originalSHA256 == ContentDigest.sha256(bytes))
            #expect(record.transform.sourceEncoding.contains(input))
            #expect(record.transform.profile.contains(treatment))
            // The library holds no copy of it, only the original's place and a checksum of its pixels (N23).
            #expect(try state.sourceData(assetID: select.sourceAssetID) == bytes)
            #expect(try state.sourceURL(assetID: select.sourceAssetID).resolvingSymlinksInPath() == url.resolvingSymlinksInPath())
            let asset = try state.asset(id: select.sourceAssetID)
            #expect(record.outputSHA256 == asset.convertedPixels)
            let image = try Studio.SourceLibrary(state).readStill(asset)
            #expect(!image.isConvertedDifferently)
            let levels = [8, 24, 40, 56].map { image.rgba[(24 * image.width + $0) * 4] }
            #expect(zip(levels, levels.dropFirst()).allSatisfy { $1 - $0 > 0.015 })
            #expect(levels.allSatisfy { (0...1).contains($0) })
            #expect(try Data(contentsOf: url) == bytes)
            saved[select.sourceAssetID] = bytes
        }
        #expect(try Data(contentsOf: original) == p3)
        let out = root.appending(path: "Export.png")
        studio.exportStill(.png, to: out)
        await studio.nativeExport?.task.value
        try #require(studio.error == nil, Comment(rawValue: studio.error ?? ""))
        let project = try #require(studio.project)
        let bundle = root.appending(path: "Phone.themegrade")
        _ = try state.exportProjectBundle(projectID: project.id, to: bundle, mediaPolicy: .includeSources)
        let destination = root.appending(path: "Recipient")
        let recipient = try ProjectCoordinator(root: destination)
        let result = try recipient.importBundle(from: bundle)
        #expect(result.linkedAssetIDs.isEmpty)
        for (assetID, bytes) in saved {
            #expect(try recipient.sourceData(assetID: assetID) == bytes)
        }
        let reopened = Studio(root: destination, acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let replay = root.appending(path: "Replay.png")
        reopened.exportStill(.png, to: replay)
        await reopened.nativeExport?.task.value
        try #require(reopened.error == nil, Comment(rawValue: reopened.error ?? ""))
        #expect(try Data(contentsOf: replay) == Data(contentsOf: out))
        try recipient.verifyIntegrity()
    }
}
