import Testing
import ThemeGradeContracts
@testable import ThemeGrade

struct ReferenceShotSamplesTests {
    @Test func choosesDistinctSamplesInsideTheShot() {
        #expect(ReferenceShotSamples.representatives(in: 5..<6) == [5])
        #expect(ReferenceShotSamples.representatives(in: 5..<7) == [5, 6])
        #expect(ReferenceShotSamples.representatives(in: 5..<8) == [5, 6, 7])
        #expect(ReferenceShotSamples.representatives(in: 10..<28) == [13, 19, 24])
    }

    @Test func needsMajorityAtTheFitBoundaryAndChoosesARealCandidate() {
        var under = OpsV1.identity
        under.exposureEV = -0.2
        var typical = OpsV1.identity
        typical.exposureEV = -0.15
        var flash = OpsV1.identity
        flash.exposureEV = 0.9
        #expect(ReferenceShotSamples.representativeGrade([under], requested: 3) == nil)
        #expect(ReferenceShotSamples.representativeGrade([flash, under, typical], requested: 3) == typical)
        #expect(ReferenceShotSamples.representativeGrade([.identity], requested: 1) == .identity)
    }
}
