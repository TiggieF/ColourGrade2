import Foundation
import ThemeGradeMasks
import XCTest

final class MaskRasterTests: XCTestCase {
    func testManualBoxesProduceV06FullCoverageAndV07TopLeftPlane() throws {
        let size = try MaskRasterSize(width: 2, height: 2)
        let full = try ManualMaskAnchor(sampleIndex: 3, edits: [
            ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 1, y: 1), to: MaskPoint(x: 0, y: 0)))
        ]).rasterize(size: size)
        for x in [0.25, 0.75] {
            for y in [0.25, 0.75] {
                XCTAssertEqual(full.coverage(at: MaskPoint(x: x, y: y)), 1)
            }
        }

        let topLeft = try ManualMaskAnchor(sampleIndex: 3, edits: [
            ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0, y: 0), to: MaskPoint(x: 0.5, y: 0.5)))
        ]).rasterize(size: size)
        XCTAssertEqual(topLeft.littleEndianBytes, Data([255, 255, 0, 0, 0, 0, 0, 0]))
        XCTAssertEqual(topLeft.sha256, "3d73c71ad63f39a8a47bee131c1705f2b8c446a26c36ce5a9b6e6e4162fc9f86")
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 0.25, y: 0.25)), 1)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 0.75, y: 0.25)), 0)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 0.25, y: 0.75)), 0)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 0.75, y: 0.75)), 0)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 0.5, y: 0.5)), 0.25)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 0, y: 0)), 1)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 1, y: 1)), 0)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: -0.001, y: 0.25)), 0)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: 0.25, y: 1.001)), 0)
        XCTAssertEqual(topLeft.coverage(at: MaskPoint(x: .infinity, y: 0)), 0)

        let local = try topLeft.applyingLocalAdjustment(to: SIMD4(0.2, 0.2, 0.2, 0.75),
                                                       adjustedRGB: SIMD3(repeating: 0.4), opacity: 0.8,
                                                       at: MaskPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(local.x, 0.24, accuracy: 0.0000001)
        XCTAssertEqual(local.w, 0.75)
    }

    func testPolygonAndBrushCorrectionsApplyInOrderOnOneSourceSample() throws {
        let size = try MaskRasterSize(width: 4, height: 4)
        let base = try ManualMaskAnchor(sampleIndex: 17, edits: [
            ManualMaskEdit(operation: .add, shape: .polygon(vertices: [
                MaskPoint(x: 0, y: 0), MaskPoint(x: 1, y: 0), MaskPoint(x: 0, y: 1)
            ]))
        ])
        let corrected = try ManualMaskAnchor(sampleIndex: base.sampleIndex, edits: base.edits + [
            ManualMaskEdit(operation: .subtract, shape: .brush(points: [
                MaskPoint(x: 0.125, y: 0.375), MaskPoint(x: 0.875, y: 0.375)
            ], radius: 0.1)),
            ManualMaskEdit(operation: .add,
                           shape: .brush(points: [MaskPoint(x: 0.625, y: 0.375)], radius: 0.1)),
            ManualMaskEdit(operation: .subtract,
                           shape: .box(from: MaskPoint(x: 0.75, y: 0), to: MaskPoint(x: 1, y: 0.25)))
        ])
        let original = try base.rasterize(size: size)
        let revised = try corrected.rasterize(size: size)

        XCTAssertEqual(base.sampleIndex, corrected.sampleIndex)
        XCTAssertEqual(original.littleEndianBytes, Data([
            255, 255, 255, 255, 255, 255, 255, 255,
            255, 255, 255, 255, 255, 255, 0, 0,
            255, 255, 255, 255, 0, 0, 0, 0,
            255, 255, 0, 0, 0, 0, 0, 0
        ]))
        XCTAssertEqual(revised.littleEndianBytes, Data([
            255, 255, 255, 255, 255, 255, 0, 0,
            0, 0, 0, 0, 255, 255, 0, 0,
            255, 255, 255, 255, 0, 0, 0, 0,
            255, 255, 0, 0, 0, 0, 0, 0
        ]))
        XCTAssertEqual(try corrected.rasterize(size: size).sha256, revised.sha256)
    }

    func testFeatherUsesNormalizedGaussianWithZeroOutside() throws {
        let size = try MaskRasterSize(width: 3, height: 3)
        let anchor = try ManualMaskAnchor(sampleIndex: 0, edits: [
            ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0, y: 0), to: MaskPoint(x: 0.3, y: 0.3)))
        ])
        let original = try anchor.rasterize(size: size)
        let feathered = try anchor.rasterize(size: size, featherRadius: 3)
        XCTAssertEqual(try anchor.rasterize(size: size, featherRadius: 0), original)
        XCTAssertEqual(try anchor.rasterize(size: size, featherRadius: .leastNonzeroMagnitude), original)
        XCTAssertEqual(feathered.littleEndianBytes, Data([
            196, 40, 186, 24, 132, 5,
            186, 24, 255, 14, 89, 3,
            132, 5, 89, 3, 191, 0
        ]))
        XCTAssertEqual(feathered.sha256, "603d560ed74d6e40bf84c02c96ad0f96ea421ac1527b7d421be4123f96c8088e")
        XCTAssertEqual(feathered.coverage(at: MaskPoint(x: 0, y: 0)), 10436.0 / 65535.0)
        XCTAssertEqual(feathered.coverage(at: MaskPoint(x: -0.0001, y: 0)), 0)
        for invalid in [Double.nan, -.infinity, -0.01, 32.0001] {
            XCTAssertThrowsError(try anchor.rasterize(size: size, featherRadius: invalid)) {
                XCTAssertEqual($0 as? MaskRasterError, .invalidFeatherRadius)
            }
        }
    }

    func testPlaneRoundTripsExactLittleEndianSamplesAndPreservesSourceAlpha() throws {
        let size = try MaskRasterSize(width: 2, height: 2)
        let bytes = Data([52, 18, 0, 0, 128, 128, 255, 255])
        let framed = Data([77]) + bytes + Data([88])
        let plane = try MaskPlane(size: size, littleEndianBytes: framed[1..<9])
        XCTAssertEqual(plane.littleEndianBytes, bytes)
        XCTAssertEqual(plane.sha256, "9a63d0c003083fdb8bacfa9760633d40b8aba3676120732048961386c763c7c6")
        XCTAssertEqual(plane.coverage(at: MaskPoint(x: 0.25, y: 0.25)), 0x1234 / 65535.0)
        XCTAssertThrowsError(try MaskPlane(size: size, littleEndianBytes: framed)) {
            XCTAssertEqual($0 as? MaskRasterError, .invalidPlaneLength)
        }
        XCTAssertThrowsError(try MaskPlane(size: size, littleEndianBytes: bytes.dropLast())) {
            XCTAssertEqual($0 as? MaskRasterError, .invalidPlaneLength)
        }

        let source = SIMD4<Float>(0.25, 0.5, 0.75, -0.0)
        let adjusted = SIMD3<Float>(0.75, 0, 0.25)
        let fullPoint = MaskPoint(x: 0.75, y: 0.75)
        let blended = try plane.applyingLocalAdjustment(to: source, adjustedRGB: adjusted,
                                                        opacity: 0.5, at: fullPoint)
        XCTAssertEqual(blended, SIMD4<Float>(0.5, 0.25, 0.5, -0.0))
        XCTAssertEqual(blended.w.bitPattern, source.w.bitPattern)
        let fullyAdjusted = try plane.applyingLocalAdjustment(to: source, adjustedRGB: adjusted,
                                                             opacity: 1, at: fullPoint)
        XCTAssertEqual(fullyAdjusted, SIMD4<Float>(adjusted.x, adjusted.y, adjusted.z, source.w))
        XCTAssertEqual(fullyAdjusted.w.bitPattern, source.w.bitPattern)
        XCTAssertEqual(try plane.applyingLocalAdjustment(to: source, adjustedRGB: adjusted, opacity: 1,
                                                         at: MaskPoint(x: 2, y: 0.75)), source)
        XCTAssertEqual(try plane.applyingLocalAdjustment(to: source, adjustedRGB: adjusted,
                                                         opacity: 0, at: fullPoint), source)
        XCTAssertThrowsError(try plane.applyingLocalAdjustment(to: source, adjustedRGB: adjusted,
                                                              opacity: .nan, at: fullPoint)) {
            XCTAssertEqual($0 as? MaskRasterError, .invalidOpacity)
        }
    }

    func testBaselineDimensionsPreserveAspectAndRejectOversizePlanes() throws {
        XCTAssertEqual(try MaskRasterSize(orientedSourceWidth: 1920, orientedSourceHeight: 1080),
                       try MaskRasterSize(width: 512, height: 288))
        XCTAssertEqual(try MaskRasterSize(orientedSourceWidth: 1080, orientedSourceHeight: 1920),
                       try MaskRasterSize(width: 288, height: 512))
        XCTAssertEqual(try MaskRasterSize(orientedSourceWidth: 1024, orientedSourceHeight: 3),
                       try MaskRasterSize(width: 512, height: 2))
        XCTAssertEqual(try MaskRasterSize(orientedSourceWidth: 1, orientedSourceHeight: Int.max),
                       try MaskRasterSize(width: 1, height: 512))
        XCTAssertEqual(try MaskRasterSize(orientedSourceWidth: Int.max, orientedSourceHeight: Int.max),
                       try MaskRasterSize(width: 512, height: 512))
        XCTAssertEqual(try MaskRasterSize(orientedSourceWidth: 4, orientedSourceHeight: 2),
                       try MaskRasterSize(width: 4, height: 2))
        for (width, height) in [(0, 1), (1, -1), (513, 1), (Int.max, Int.max)] {
            XCTAssertThrowsError(try MaskRasterSize(width: width, height: height)) {
                XCTAssertEqual($0 as? MaskRasterError, .invalidDimensions)
            }
        }
        XCTAssertThrowsError(try MaskRasterSize(orientedSourceWidth: 1920, orientedSourceHeight: 0)) {
            XCTAssertEqual($0 as? MaskRasterError, .invalidDimensions)
        }
    }

    func testRejectsInvalidSourceGeometryAndBoundsRasterWork() throws {
        let size = try MaskRasterSize(width: 512, height: 512)
        let start = MaskPoint(x: 0, y: 0)
        let right = MaskPoint(x: 1, y: 0)
        let bottom = MaskPoint(x: 0, y: 1)
        let box = ManualMaskEdit(operation: .add, shape: .box(from: right, to: bottom))
        XCTAssertThrowsError(try ManualMaskAnchor(sampleIndex: -1, edits: [box])) {
            XCTAssertEqual($0 as? MaskRasterError, .invalidSampleIndex)
        }
        XCTAssertThrowsError(try ManualMaskAnchor(sampleIndex: 0, edits: Array(repeating: box, count: 4097))) {
            XCTAssertEqual($0 as? MaskRasterError, .resourceLimit)
        }

        let manyVertices = Array(repeating: [start, right, bottom], count: 100).flatMap { $0 }
        let expensive = try ManualMaskAnchor(sampleIndex: 0, edits: [
            ManualMaskEdit(operation: .add, shape: .polygon(vertices: manyVertices))
        ])
        XCTAssertThrowsError(try expensive.rasterize(size: size)) {
            XCTAssertEqual($0 as? MaskRasterError, .resourceLimit)
        }

        let invalidShapes: [ManualMaskShape] = [
            .box(from: start, to: MaskPoint(x: 1.01, y: 1)),
            .box(from: start, to: right),
            .brush(points: [], radius: 0.1),
            .brush(points: [start], radius: .infinity),
            .brush(points: [MaskPoint(x: .nan, y: 0)], radius: 0.5),
            .polygon(vertices: [start, MaskPoint(x: 0.5, y: 0), right])
        ]
        for shape in invalidShapes {
            let anchor = try ManualMaskAnchor(sampleIndex: 0, edits: [ManualMaskEdit(operation: .add, shape: shape)])
            XCTAssertThrowsError(try anchor.rasterize(size: size)) {
                XCTAssertEqual($0 as? MaskRasterError, .invalidShape)
            }
        }
    }
}
