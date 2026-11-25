import XCTest
import ThemeGradeMasks

final class MaskGeometryTests: XCTestCase {
    func testAspectFitUsesOrientedDimensionsAndRejectsLetterbox() throws {
        let mapping = try MaskPreviewMapping(
            aspectFitIn: MaskViewRect(x: 10, y: 20, width: 200, height: 200),
            orientedSourceWidth: 4, orientedSourceHeight: 2
        )

        XCTAssertEqual(mapping.displayBounds, MaskViewRect(x: 10, y: 70, width: 200, height: 100))
        XCTAssertEqual(mapping.sourcePoint(at: MaskPoint(x: 60, y: 95)), MaskPoint(x: 0.25, y: 0.25))
        XCTAssertEqual(mapping.sourcePoint(at: MaskPoint(x: 10, y: 70)), MaskPoint(x: 0, y: 0))
        XCTAssertEqual(mapping.sourcePoint(at: MaskPoint(x: 210, y: 170)), MaskPoint(x: 1, y: 1))
        XCTAssertNil(mapping.sourcePoint(at: MaskPoint(x: 60, y: 69.999)))
        XCTAssertNil(mapping.sourcePoint(at: MaskPoint(x: 60, y: 170.001)))
        XCTAssertNil(mapping.sourcePoint(at: MaskPoint(x: 211, y: 170)))
        XCTAssertNil(mapping.sourcePoint(at: MaskPoint(x: .nan, y: 90)))

        let portrait = try MaskPreviewMapping(
            aspectFitIn: MaskViewRect(x: 0, y: 0, width: 200, height: 200),
            orientedSourceWidth: 2, orientedSourceHeight: 4
        )
        XCTAssertEqual(portrait.displayBounds, MaskViewRect(x: 50, y: 0, width: 100, height: 200))
        XCTAssertNil(portrait.sourcePoint(at: MaskPoint(x: 49, y: 100)))
        XCTAssertEqual(portrait.sourcePoint(at: MaskPoint(x: 75, y: 50)), MaskPoint(x: 0.25, y: 0.25))
    }

    func testDeclaredHostAffineMapsRotationAndCropAndFailsClosed() throws {
        let bounds = MaskViewRect(x: 100, y: 200, width: 200, height: 100)
        let rotation = MaskAffineTransform(xx: 0, xy: 0.01, yx: -0.005, yy: 0, tx: 0, ty: 1)
        let rotated = try MaskPreviewMapping(hostBounds: bounds, declaredViewToSource: rotation)
        XCTAssertEqual(rotated.sourcePoint(at: MaskPoint(x: 150, y: 225)), MaskPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(rotated.sourcePoint(at: MaskPoint(x: 100, y: 200)), MaskPoint(x: 0, y: 1))
        XCTAssertNil(rotated.sourcePoint(at: MaskPoint(x: 99, y: 225)))

        let crop = MaskAffineTransform(xx: 0.0025, xy: 0, yx: 0, yy: 0.005, tx: 0.25, ty: 0.25)
        let cropped = try MaskPreviewMapping(hostBounds: bounds, declaredViewToSource: crop)
        XCTAssertEqual(cropped.sourcePoint(at: MaskPoint(x: 100, y: 200)), MaskPoint(x: 0.25, y: 0.25))
        XCTAssertEqual(cropped.sourcePoint(at: MaskPoint(x: 300, y: 300)), MaskPoint(x: 0.75, y: 0.75))

        let offset = MaskAffineTransform(xx: 0.01, xy: 0, yx: 0, yy: 0.01, tx: -0.5, ty: 0)
        let outside = try MaskPreviewMapping(hostBounds: bounds, declaredViewToSource: offset)
        XCTAssertNil(outside.sourcePoint(at: MaskPoint(x: 100, y: 200)))
        XCTAssertNil(outside.sourcePoint(at: MaskPoint(x: 300, y: 200)))

        XCTAssertThrowsError(try MaskPreviewMapping(hostBounds: bounds, declaredViewToSource: nil)) {
            XCTAssertEqual($0 as? MaskGeometryError, .unknownTransform)
        }
        let singular = MaskAffineTransform(xx: 1, xy: 2, yx: 2, yy: 4, tx: 0, ty: 0)
        XCTAssertThrowsError(try MaskPreviewMapping(hostBounds: bounds, declaredViewToSource: singular)) {
            XCTAssertEqual($0 as? MaskGeometryError, .invalidTransform)
        }
    }
}
