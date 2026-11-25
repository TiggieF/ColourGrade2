import Foundation
import XCTest
import ThemeGradePlanning

final class ComparisonSelectionTests: XCTestCase {
    private let scope = String(repeating: "a", count: 64)

    func testBaselineKeepsBestRetrievedCandidateAndShowsTheFarthestPair() throws {
        let bestRetrieved = candidate(1, value: 0.5)
        let low = candidate(2, value: 0)
        let high = candidate(3, value: 1)
        let fourth = candidate(4, value: 0.25)
        var turn = ComparisonTurn()

        let selection = try turn.request(in: scope, candidates: [bestRetrieved, low, high, fourth])

        XCTAssertEqual(selection.visibleGradeIDs, [bestRetrieved.gradeID, low.gradeID, high.gradeID])
        XCTAssertEqual(selection.pair, ComparisonPair(low.gradeID, high.gradeID))
    }

    func testQualityAndConstraintFailuresAndRecipeDuplicatesAreExcluded() throws {
        let failed = candidate(1, value: 1, eligibility: .qualityFailure)
        let conflict = candidate(2, value: 1, eligibility: .constraintConflict)
        let bestRetrieved = candidate(3, value: 0.25)
        let duplicate = candidate(4, value: 0.25, recipeNumber: 3)
        let alternative = candidate(5, value: 0.5)
        var turn = ComparisonTurn()

        let selection = try turn.request(in: scope, candidates: [failed, conflict, bestRetrieved, duplicate, alternative])

        XCTAssertEqual(selection.visibleGradeIDs, [bestRetrieved.gradeID, alternative.gradeID])
        XCTAssertEqual(selection.pair, ComparisonPair(bestRetrieved.gradeID, alternative.gradeID))
    }

    func testMalformedFrozenInputCannotProduceASelection() throws {
        let valid = candidate(1, value: 0)
        let otherScope = String(repeating: "b", count: 64)
        var turn = ComparisonTurn()

        let invalidPools = [
            (1...9).map { candidate($0, value: 0) },
            [valid, valid],
            [valid, candidate(2, value: 1, scopeDigest: otherScope)],
            [valid, candidate(2, value: 1, eligibility: .eligible(features: [0]))],
            [valid, candidate(2, value: 1, eligibility: .eligible(features: Array(repeating: .nan, count: 32)))],
            [valid, candidate(2, value: 1, eligibility: .eligible(features: Array(repeating: 1.1, count: 32)))],
            [valid, candidate(2, value: 1, recipeNumber: 1)]
        ]
        for (index, pool) in invalidPools.enumerated() {
            XCTAssertThrowsError(try turn.request(in: scope, candidates: pool), "Accepted invalid pool \(index)")
        }
        XCTAssertThrowsError(try turn.request(in: "invalid scope", candidates: []))
        let alternative = candidate(2, value: 1)
        XCTAssertEqual(try turn.request(in: scope, candidates: [valid, alternative]).pair,
                       ComparisonPair(valid.gradeID, alternative.gradeID))
    }

    func testNearDuplicatesAreNotOfferedAndDistanceTiesUseGradeIDs() throws {
        let low = candidate(1, value: 0)
        let nearlyIdentical = candidate(2, value: 0.01)
        let earlier = candidate(3, value: 0.5)
        let later = candidate(4, value: 0.5)
        var turn = ComparisonTurn()

        XCTAssertNil(try turn.request(in: scope, candidates: [low, nearlyIdentical]).pair)
        let selection = try turn.request(in: scope, candidates: [later, earlier, low])
        XCTAssertEqual(selection.pair, ComparisonPair(low.gradeID, earlier.gradeID))
    }

    func testSkippedOfferDoesNotRepeatAndCountsAgainstTheTurnBudget() throws {
        let dark = candidate(1, value: 0)
        let light = candidate(2, value: 1)
        let alternate = candidate(3, value: 0.5)
        let rematerializedLight = candidate(4, value: 1, recipeNumber: 2)
        let rematerializedDark = candidate(5, value: 0, recipeNumber: 1)
        var turn = ComparisonTurn()

        // The caller discards the offer without responding.
        XCTAssertEqual(try turn.request(in: scope, candidates: [light, dark]).pair,
                       ComparisonPair(dark.gradeID, light.gradeID))
        XCTAssertNil(try turn.request(in: scope, candidates: [rematerializedDark, rematerializedLight]).pair)
        XCTAssertEqual(try turn.request(in: scope, candidates: [dark, alternate]).pair,
                       ComparisonPair(dark.gradeID, alternate.gradeID))

        let exhausted = try turn.request(in: scope, candidates: [light, alternate])
        XCTAssertNil(exhausted.pair)
        XCTAssertEqual(exhausted.visibleGradeIDs, [light.gradeID, alternate.gradeID])
    }

    func testAuthorizedProbabilitiesFavorTheMostInformativePairOnTheSamePool() throws {
        let low = candidate(1, value: 0)
        let mid = candidate(2, value: 0.5)
        let high = candidate(3, value: 1)
        let lowMid = try XCTUnwrap(ComparisonPair(low.gradeID, mid.gradeID))
        let lowHigh = try XCTUnwrap(ComparisonPair(low.gradeID, high.gradeID))
        let midHigh = try XCTUnwrap(ComparisonPair(mid.gradeID, high.gradeID))
        let pool = [high, mid, low]
        var baseline = ComparisonTurn()
        var informed = ComparisonTurn()

        XCTAssertEqual(try baseline.request(in: scope, candidates: pool).pair, lowHigh)
        let selection = try informed.request(
            in: scope, candidates: pool, authorizedProbabilities: [lowMid: 0.5, lowHigh: 0.99, midHigh: 0.9])
        XCTAssertEqual(selection.pair, lowMid)
        XCTAssertEqual(selection.visibleGradeIDs, pool.map(\.gradeID))
    }

    func testInvalidPredictionsAreRejectedWithoutConsumingAnOffer() throws {
        let low = candidate(1, value: 0)
        let mid = candidate(2, value: 0.5)
        let high = candidate(3, value: 1)
        let foreign = candidate(4, value: 1)
        let lowMid = try XCTUnwrap(ComparisonPair(low.gradeID, mid.gradeID))
        let lowHigh = try XCTUnwrap(ComparisonPair(low.gradeID, high.gradeID))
        let unknownPair = try XCTUnwrap(ComparisonPair(low.gradeID, foreign.gradeID))
        let pool = [low, mid, high]
        var turn = ComparisonTurn()

        XCTAssertThrowsError(try turn.request(in: scope, candidates: pool, authorizedProbabilities: [lowMid: 0.5]))
        XCTAssertThrowsError(try turn.request(in: scope, candidates: pool, authorizedProbabilities: [lowHigh: .nan]))
        XCTAssertThrowsError(try turn.request(in: scope, candidates: pool, authorizedProbabilities: [unknownPair: 0.5]))
        XCTAssertEqual(try turn.request(in: scope, candidates: pool).pair, lowHigh)
        XCTAssertEqual(try turn.request(in: scope, candidates: pool).pair, lowMid)
    }

    private func candidate(_ number: Int, value: Double, recipeNumber: Int? = nil,
                           eligibility: ComparisonEligibility? = nil, scopeDigest: String? = nil) -> ComparisonCandidate {
        let suffix = String(format: "%012x", number)
        let id = UUID(uuidString: "00000000-0000-7000-8000-" + suffix)!
        let recipeDigest = String(format: "%064x", recipeNumber ?? number)
        // A dark source with zero ranges has only the outcome block in its feature vector.
        let values = [Double](repeating: value, count: 4) + [Double](repeating: 0, count: 28)
        return ComparisonCandidate(gradeID: id, recipeDigest: recipeDigest, scopeDigest: scopeDigest ?? scope,
                                   eligibility: eligibility ?? .eligible(features: values))
    }
}
