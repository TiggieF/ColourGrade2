import Foundation
import ThemeGradeContracts

public enum ComparisonEligibility: Equatable, Sendable {
    /// A complete, verified outcome in the 32-feature space from spec 07 §6.
    case eligible(features: [Double])
    case qualityFailure
    case constraintConflict
}

public struct ComparisonCandidate: Sendable {
    public let gradeID: UUID
    public let recipeDigest: String
    /// Digest of the shared frozen rendering and candidate-validation context.
    public let scopeDigest: String
    public let eligibility: ComparisonEligibility

    public init(gradeID: UUID, recipeDigest: String, scopeDigest: String, eligibility: ComparisonEligibility) {
        self.gradeID = gradeID
        self.recipeDigest = recipeDigest
        self.scopeDigest = scopeDigest
        self.eligibility = eligibility
    }
}

/// An unordered identity with a canonical A/B presentation order.
public struct ComparisonPair: Hashable, Sendable {
    public let leftGradeID: UUID
    public let rightGradeID: UUID

    public init?(_ first: UUID, _ second: UUID) {
        guard first != second else { return nil }
        if first.uuidString < second.uuidString {
            leftGradeID = first
            rightGradeID = second
        } else {
            leftGradeID = second
            rightGradeID = first
        }
    }
}

public struct ComparisonSelection: Equatable, Sendable {
    public let visibleGradeIDs: [UUID]
    public let pair: ComparisonPair?
}

/// Own one instance per editing turn.
public struct ComparisonTurn: Sendable {
    private typealias Eligible = (gradeID: UUID, recipeDigest: String, features: [Double])
    private var offeredRecipePairs: Set<[String]> = []

    public init() {}

    /// Candidates arrive in deterministic retrieval order, best first.
    /// A returned pair consumes one offer. Skipping simply discards that offer.
    /// Pass predictions only from a ranker already authorized for this frozen scope.
    /// Every pair that can be offered must have a probability when predictions are supplied.
    public mutating func request(
        in scopeDigest: String, candidates: [ComparisonCandidate],
        authorizedProbabilities: [ComparisonPair: Double]? = nil
    ) throws -> ComparisonSelection {
        let valid = try eligibleCandidates(candidates, in: scopeDigest)
        if let authorizedProbabilities {
            let candidateIDs = Set(candidates.map(\.gradeID))
            guard authorizedProbabilities.allSatisfy({ pair, probability in
                candidateIDs.contains(pair.leftGradeID) && candidateIDs.contains(pair.rightGradeID)
                    && (0.0...1.0).contains(probability)
            }) else {
                throw ContractError.invalid("Invalid probability or grade ID in comparison predictions.")
            }
        }
        let offer = try nextOffer(from: valid, probabilities: authorizedProbabilities)
        if let offer {
            offeredRecipePairs.insert(offer.recipeDigests)
        }

        let gradeIDs = valid.map(\.gradeID)
        var required = Set(gradeIDs.prefix(1))
        if let pair = offer?.pair {
            required.formUnion([pair.leftGradeID, pair.rightGradeID])
        }
        for id in gradeIDs where required.count < 3 {
            required.insert(id)
        }
        return ComparisonSelection(visibleGradeIDs: gradeIDs.filter { required.contains($0) }, pair: offer?.pair)
    }

    private func nextOffer(from valid: [Eligible], probabilities: [ComparisonPair: Double]?)
        throws -> (pair: ComparisonPair, recipeDigests: [String])? {
        guard offeredRecipePairs.count < 2 else { return nil }
        var offer: (pair: ComparisonPair, recipeDigests: [String])?
        var bestScore = -Double.infinity
        // Visit lexical grade-ID pairs first so equal scores keep the first pair.
        let lexical = valid.sorted { $0.gradeID.uuidString < $1.gradeID.uuidString }
        for (index, left) in lexical.enumerated() {
            for right in lexical.dropFirst(index + 1) {
                let recipeDigests = [left.recipeDigest, right.recipeDigest].sorted()
                guard !offeredRecipePairs.contains(recipeDigests) else { continue }
                let squaredDistance = zip(left.features, right.features).reduce(0.0) { sum, elements in
                    let difference = elements.0 - elements.1
                    return sum + difference * difference
                }
                let distance = min(1, sqrt(squaredDistance) / sqrt(32.0))
                guard distance >= 0.02, let pair = ComparisonPair(left.gradeID, right.gradeID) else { continue }
                let score: Double
                if let probabilities {
                    guard let probability = probabilities[pair] else {
                        throw ContractError.invalid("Missing prediction for an eligible comparison pair.")
                    }
                    score = probability * (1 - probability) * distance
                } else {
                    score = distance
                }
                if score > bestScore {
                    bestScore = score
                    offer = (pair, recipeDigests)
                }
            }
        }
        return offer
    }

    private func eligibleCandidates(_ candidates: [ComparisonCandidate], in scopeDigest: String) throws -> [Eligible] {
        guard candidates.count <= 8, ContentDigest.isValid(scopeDigest) else {
            throw ContractError.invalid("Invalid comparison scope or candidate budget.")
        }
        var gradeIDs: Set<UUID> = []
        var eligibilityByRecipe: [String: ComparisonEligibility] = [:]
        var valid: [Eligible] = []
        for candidate in candidates {
            guard UUIDv7.isValid(candidate.gradeID), gradeIDs.insert(candidate.gradeID).inserted,
                  ContentDigest.isValid(candidate.recipeDigest), candidate.scopeDigest == scopeDigest else {
                throw ContractError.invalid("Comparison candidates must have unique grade IDs and share the frozen scope.")
            }
            if let previous = eligibilityByRecipe[candidate.recipeDigest] {
                guard previous == candidate.eligibility else {
                    throw ContractError.invalid("Identical recipes have conflicting comparison evidence.")
                }
                continue
            }
            eligibilityByRecipe[candidate.recipeDigest] = candidate.eligibility
            guard case .eligible(let features) = candidate.eligibility else { continue }
            guard features.count == 32, features.allSatisfy({ (-1.0...1.0).contains($0) }) else {
                throw ContractError.invalid("Expected 32 finite bounded preference features.")
            }
            valid.append((candidate.gradeID, candidate.recipeDigest, features))
        }
        return valid
    }
}
