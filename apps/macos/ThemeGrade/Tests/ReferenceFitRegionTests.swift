import Foundation
import Testing
import ThemeGradeContracts
@testable import ThemeGrade

struct ReferenceFitRegionTests {
    @Test func excludesCoveredAndFeatheredPixelsAndKeepsUnprotectedChannelsExact() throws {
        let mask = try coverage([.max, 0])
        let pixels: [Float] = [0.1, 0.2, 0.3, 1, 0.4, 0.5, 0.6, 1, 0.7, 0.8, 0.9, 1, 0.2, 0.4, 0.6, 1]
        let result = try ReferenceFitRegion.excludingRegions(in: pixels, width: 4, height: 1, planes: [mask])
        #expect(result == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.2, 0.4, 0.6, 1])
        #expect(try ReferenceFitRegion.excludingRegions(in: pixels, width: 4, height: 1, planes: []) == pixels)
    }

    @Test func excludesThinCoverageBetweenCoarseProxyPixelCentres() throws {
        let mask = try coverage([.max] + Array(repeating: 0, count: 8))
        let pixels: [Float] = [0.1, 0.2, 0.3, 1, 0.4, 0.5, 0.6, 1]
        #expect(try ReferenceFitRegion.excludingRegions(in: pixels, width: 2, height: 1, planes: [mask])
                == [0, 0, 0, 0, 0.4, 0.5, 0.6, 1])
    }

    @Test func rejectsFitWhenCombinedMasksLeaveNoAvailablePixels() throws {
        let left = try coverage([.max, 0])
        let right = try coverage([0, .max])
        #expect(throws: ContractError.self) {
            try ReferenceFitRegion.excludingRegions(in: [0.1, 0.2, 0.3, 1, 0.4, 0.5, 0.6, 1],
                                                    width: 2, height: 1, planes: [left, right])
        }
    }

    private func coverage(_ values: [UInt16]) throws -> ReferenceFitRegion.CoveragePlane {
        let bytes = values.map(\.littleEndian).withUnsafeBytes { Data($0) }
        return try ReferenceFitRegion.CoveragePlane(width: values.count, height: 1, bytes: bytes)
    }
}
