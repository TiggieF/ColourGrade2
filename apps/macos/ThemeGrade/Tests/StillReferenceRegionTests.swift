import Testing
import ThemeGradeMasks
@testable import ThemeGrade

struct StillReferenceRegionTests {
    @Test func draggedRegionUsesLetterboxedImageCoordinatesAndClipsToImageEdges() throws {
        let mapping = try MaskPreviewMapping(aspectFitIn: MaskViewRect(x: 0, y: 0, width: 200, height: 200),
                                            orientedSourceWidth: 50, orientedSourceHeight: 100)
        let start = MaskPoint(x: 100, y: 50)
        let end = MaskPoint(x: 170, y: 210)
        let rectangle = try #require(StillReferenceRectangle.dragged(from: start, to: end, using: mapping))
        #expect(rectangle.boundsPPM == [500_000, 250_000, 1_000_000, 1_000_000])
        let display = rectangle.displayBounds(in: mapping.displayBounds)
        #expect(display.minX == 100 && display.maxX == 150 && display.minY == 50 && display.maxY == 200)
        #expect(StillReferenceRectangle.dragged(from: end, to: start, using: mapping) == nil)
    }

    @Test func reverseDragKeepsCanonicalEdgesAndZeroAreaIsRejected() throws {
        let mapping = try MaskPreviewMapping(aspectFitIn: MaskViewRect(x: 0, y: 0, width: 100, height: 100),
                                            orientedSourceWidth: 100, orientedSourceHeight: 100)
        let start = MaskPoint(x: 75, y: 85)
        let end = MaskPoint(x: 15, y: 25)
        #expect(StillReferenceRectangle.dragged(from: start, to: end, using: mapping)?.boundsPPM
                == [150_000, 250_000, 750_000, 850_000])
        #expect(StillReferenceRectangle.dragged(from: start, to: start, using: mapping) == nil)
        #expect(!StillReferenceRectangle(0, 0, 1_000_001, 500_000).isValid)
    }
}
