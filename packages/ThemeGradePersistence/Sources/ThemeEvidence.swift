import Foundation
import ThemeGradeContracts

public struct ThemeVersionRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let themeID: UUID
    public let parentID: UUID?
    public let ordinal: Int64
    public let createdAt: String
}

struct ThemeRuleManifest: Codable {
    struct CopyOrigin: Codable {
        let themeID: UUID
        let themeVersionID: UUID
        let ruleID: UUID
        let feedbackEventID: UUID
    }

    let id: UUID
    let sourceFeedbackID: UUID
    let input: ThemeRuleInput
    let copiedFrom: CopyOrigin?
    let supersedes: UUID?
}

/// A confirmed rule and the rule it is copied from, for a rules-only copy of a theme.
struct ThemeRuleCopy {
    let input: ThemeRuleInput
    let origin: ThemeRuleManifest.CopyOrigin
}

extension ProjectCoordinator {
    public func themeVersions(themeID: UUID) throws -> [ThemeVersionRecord] {
        try locked {
            _ = try theme(id: themeID)
            return try db.query("SELECT * FROM theme_versions WHERE theme_id=? ORDER BY ordinal DESC",
                                [.uuid(themeID)]).map {
                try ThemeVersionRecord(id: $0.id("id"), themeID: themeID, parentID: $0["parent_id"].id,
                                       ordinal: $0.int("ordinal"), createdAt: $0.text("created_at"))
            }
        }
    }

    public func approvedExamples(themeID: UUID, versionID: UUID) throws -> [ApprovedExampleRecord] {
        try locked {
            _ = try requireThemeVersion(versionID, themeID: themeID)
            return try db.query("""
                SELECT e.* FROM theme_example_members m JOIN approved_examples e
                    ON e.id=m.approved_example_id AND e.theme_id=m.theme_id
                WHERE m.theme_id=? AND m.theme_version_id=? ORDER BY e.id
                """, [.uuid(themeID), .uuid(versionID)]).map(approvedExample)
        }
    }

    public func themeEvidence(themeID: UUID, versionID: UUID) throws -> [FeedbackRecord] {
        try locked {
            _ = try requireThemeVersion(versionID, themeID: themeID)
            return try db.query("""
                SELECT f.* FROM theme_feedback_members m JOIN feedback_events f
                    ON f.id=m.feedback_event_id AND f.theme_id=m.theme_id
                WHERE m.theme_id=? AND m.theme_version_id=? ORDER BY f.created_at,f.id
                """, [.uuid(themeID), .uuid(versionID)]).map {
                try FeedbackRecord(id: $0.id("id"), kind: $0.text("kind"), scope: .theme,
                                   gradeID: $0["grade_version_id"].id, themeID: themeID,
                                   themeVersionID: $0.id("theme_version_id"), payloadDigest: $0.text("payload_sha256"))
            }
        }
    }

    public func themeRules(themeID: UUID, versionID: UUID) throws -> [ThemeRuleRecord] {
        try locked {
            let members = try themeMembers(themeID: themeID, versionID: versionID)
            return try members.rules.map {
                let rule = try ruleManifest(themeID: themeID, ruleID: $0)
                return ThemeRuleRecord(id: rule.id, confirmationID: rule.sourceFeedbackID, input: rule.input,
                                       copiedFromThemeID: rule.copiedFrom?.themeID, copiedFromRuleID: rule.copiedFrom?.ruleID)
            }
        }
    }

    private func ruleManifest(themeID: UUID, ruleID: UUID) throws -> ThemeRuleManifest {
        let row = try required("SELECT rule_sha256 FROM theme_rules WHERE id=? AND theme_id=?", [.uuid(ruleID), .uuid(themeID)],
                               label: "Theme rule")
        return try JSONDecoder().decode(ThemeRuleManifest.self, from: artifact(digest: row.text("rule_sha256")))
    }

    private func validateRule(_ rule: ThemeRuleInput) throws {
        let targets = ["palette", "contrast", "saturation", "exposure", "skin_appearance", "highlight_detail", "specific_parameter"]
        guard targets.contains(rule.target), !rule.preference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              rule.preference.utf8.count <= 16000, !rule.preference.contains("\u{0}"),
              rule.mediaKind.map({ ["still", "video"].contains($0) }) ?? true,
              rule.luminance.map({ ["dark", "mid", "bright"].contains($0) }) ?? true,
              rule.tags.count <= 16, Set(rule.tags).count == rule.tags.count,
              rule.tags.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 &&
                  Array($0.utf8) == Array($0.precomposedStringWithCanonicalMapping.utf8) }) else {
            throw PersistenceError.invalid("Invalid rule target, preference or source conditions")
        }
        let bounds: [String: ClosedRange<Double>] = ["/global_ops/0/params/ev": -4...4,
            "/global_ops/1/params/warmth": -1...1, "/global_ops/1/params/tint": -1...1,
            "/global_ops/2/params/amount": 0.5...1.5, "/global_ops/5/params/amount": 0...2]
        if rule.target == "specific_parameter" || rule.parameterPath != nil || rule.constraintOperator != nil || rule.constraintValue != nil {
            guard let path = rule.parameterPath, let range = bounds[path], let op = rule.constraintOperator,
                  ["equal", "minimum", "maximum"].contains(op), let value = rule.constraintValue,
                  range.contains(value) else {
                throw PersistenceError.invalid("Specific parameter rule needs a supported scalar path, operator and in-range value")
            }
        }
    }

    private func checkRuleConflict(_ a: ThemeRuleInput, _ b: ThemeRuleInput, existingID: UUID) throws {
        func overlap<T: Equatable>(_ first: T?, _ second: T?) -> Bool {
            first == nil || second == nil || first == second
        }
        guard let path = a.parameterPath, path == b.parameterPath, let first = a.constraintValue, let second = b.constraintValue,
              overlap(a.mediaKind, b.mediaKind), overlap(a.luminance, b.luminance), overlap(a.sourceProfileID, b.sourceProfileID) else {
            return
        }
        func bounds(_ value: Double, _ op: String?) -> ClosedRange<Double> {
            switch op {
            case "minimum": value...Double.infinity
            case "maximum": -Double.infinity...value
            default: value...value
            }
        }
        guard bounds(first, a.constraintOperator).overlaps(bounds(second, b.constraintOperator)) else {
            throw PersistenceError.conflict("RULE_CONTRADICTION with rule \(existingID)")
        }
    }

    private func insertRule(themeID: UUID, evidenceVersionID: UUID, rule: ThemeRuleInput,
                            copied: ThemeRuleManifest.CopyOrigin?, supersedes: UUID?, at time: String) throws -> (ruleID: UUID, evidenceID: UUID) {
        try validateRule(rule)
        let ruleID = Self.newID()
        let evidenceID = Self.newID()
        let manifest = ThemeRuleManifest(id: ruleID, sourceFeedbackID: evidenceID, input: rule, copiedFrom: copied,
                                         supersedes: supersedes)
        let payload: [String: WireValue] = ["schema_version": "1.0.0", "kind": "theme_rule_confirmed",
            "rule_id": .uuid(ruleID), "rule": try WireValue.encode(manifest)]
        _ = try insertFeedback(kind: "theme_rule_confirmed", scope: .theme, project: nil, clipID: nil, gradeID: nil,
                               payload: payload, now: time, themeID: themeID, themeVersionID: evidenceVersionID, id: evidenceID)
        let hash = try registerJSON(manifest, role: "theme_rule", at: time)
        try db.execute("INSERT INTO theme_rules(id,theme_id,confirmation_event_id,rule_sha256) VALUES(?,?,?,?)",
                       [.uuid(ruleID), .uuid(themeID), .uuid(evidenceID), .text(hash)])
        return (ruleID, evidenceID)
    }

    public func duplicateTheme(sourceThemeID: UUID, sourceVersionID: UUID, name: String,
                               commandID: UUID = UUIDv7.make()) throws -> ThemeRecord {
        let destination = commandID
        let name = try Self.validatedName(name, max: 120)
        _ = try mutation(commandID: commandID, type: "DuplicateTheme", themeID: destination,
                         payload: ["source_theme_id": .uuid(sourceThemeID), "source_theme_version_id": .uuid(sourceVersionID),
                                   "theme_id": .uuid(destination), "name": .string(name), "duplicate_mode": "rules_only"]) { _, now in
            guard try findTheme(destination) == nil else { throw PersistenceError.conflict("Destination theme already exists") }
            let rules = try ruleCopies(themeID: sourceThemeID, versionID: sourceVersionID)
            let version = try insertRulesOnlyTheme(destination, name: name, rules: rules, now: now)
            return Mutation(bindings: ["theme": destination, "theme_version": version])
        }
        return try theme(id: destination)
    }

    /// Copies of a version's confirmed rules, each recording the rule and confirmation it came from.
    func ruleCopies(themeID: UUID, versionID: UUID) throws -> [ThemeRuleCopy] {
        try themeMembers(themeID: themeID, versionID: versionID).rules.map { ruleID in
            let rule = try ruleManifest(themeID: themeID, ruleID: ruleID)
            return ThemeRuleCopy(input: rule.input, origin: .init(themeID: themeID, themeVersionID: versionID,
                                                                  ruleID: ruleID, feedbackEventID: rule.sourceFeedbackID))
        }
    }

    /// Creates a theme in this library from rules copied out of another library, as in a rules-only duplicate.
    func createRulesOnlyCopy(name: String, sourceThemeID: UUID, sourceVersionID: UUID, rules: [ThemeRuleCopy],
                             commandID: UUID = UUIDv7.make()) throws -> ThemeRecord {
        let destination = commandID
        let name = try Self.validatedName(name, max: 120)
        _ = try mutation(commandID: commandID, type: "CopyThemeLook", themeID: destination,
                         payload: ["source_theme_id": .uuid(sourceThemeID), "source_theme_version_id": .uuid(sourceVersionID),
                                   "theme_id": .uuid(destination), "name": .string(name), "duplicate_mode": "rules_only"]) { _, now in
            guard try findTheme(destination) == nil else { throw PersistenceError.conflict("Destination theme already exists") }
            let version = try insertRulesOnlyTheme(destination, name: name, rules: rules, now: now)
            return Mutation(bindings: ["theme": destination, "theme_version": version])
        }
        return try theme(id: destination)
    }

    private func insertRulesOnlyTheme(_ destination: UUID, name: String, rules copies: [ThemeRuleCopy], now: String) throws -> UUID {
        try db.execute("INSERT INTO themes(id,name,created_at) VALUES(?,?,?)", [.uuid(destination), .text(name), .text(now)])
        let rootVersion = try insertThemeVersion(themeID: destination, parentID: nil, evidence: [], examples: [], rules: [],
                                                 revocations: [], now: now)
        var rules: [UUID] = []
        var evidence: [UUID] = []
        for copy in copies {
            let copied = try insertRule(themeID: destination, evidenceVersionID: rootVersion, rule: copy.input,
                                        copied: copy.origin, supersedes: nil, at: now)
            rules.append(copied.ruleID)
            evidence.append(copied.evidenceID)
        }
        let version = rules.isEmpty ? rootVersion
            : try insertThemeVersion(themeID: destination, parentID: rootVersion, evidence: evidence, examples: [],
                                     rules: rules, revocations: [], now: now)
        try db.execute("UPDATE themes SET current_version_id=? WHERE id=?", [.uuid(version), .uuid(destination)])
        return version
    }

    public func confirmThemeRule(themeID: UUID, expectedVersionID: UUID, rule: ThemeRuleInput, supersedesRuleID: UUID? = nil,
                                  commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try validateRule(rule)
        return try mutation(commandID: commandID, type: "ConfirmThemeRule", themeID: themeID,
                            payload: ["expected_theme_version_id": .uuid(expectedVersionID),
                                      "rule": WireValue.encode(rule), "supersedes_rule_id": .uuid(supersedesRuleID)]) { _, now in
            guard try theme(id: themeID).currentVersionID == expectedVersionID else {
                throw PersistenceError.conflict("The theme gained a newer version")
            }
            let members = try themeMembers(themeID: themeID, versionID: expectedVersionID)
            if let supersedesRuleID, !members.rules.contains(supersedesRuleID) {
                throw PersistenceError.invalid("Can only replace an active rule in this theme")
            }
            let retained = members.rules.filter { $0 != supersedesRuleID }
            for id in retained { try checkRuleConflict(rule, ruleManifest(themeID: themeID, ruleID: id).input, existingID: id) }
            let confirmation = try insertRule(themeID: themeID, evidenceVersionID: expectedVersionID, rule: rule,
                                              copied: nil, supersedes: supersedesRuleID, at: now)
            let version = try insertThemeVersion(themeID: themeID, parentID: expectedVersionID,
                                                 evidence: members.feedback + [confirmation.evidenceID],
                                                 examples: members.examples, rules: retained + [confirmation.ruleID],
                                                 revocations: members.revocations, now: now)
            try setThemeDefault(themeID: themeID, expected: expectedVersionID, target: version)
            return Mutation(bindings: ["theme": themeID, "theme_version": version, "feedback": confirmation.evidenceID,
                                       "rule": confirmation.ruleID])
        }
    }

    /// The approval that added an example to its theme. Withdrawing it takes the example out.
    public func feedbackID(ofExample id: UUID) throws -> UUID {
        try locked {
            try required("SELECT approval_event_id FROM approved_examples WHERE id=?", [.uuid(id)], label: "Theme example").id("approval_event_id")
        }
    }

    public func revokeFeedback(themeID: UUID, expectedVersionID: UUID, feedbackID: UUID, reason: String,
                               commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !reason.isEmpty, reason.utf8.count <= 8192, !reason.contains("\u{0}") else {
            throw PersistenceError.invalid("A concise revocation reason is required")
        }
        return try mutation(commandID: commandID, type: "RevokeFeedback", themeID: themeID,
                            payload: ["expected_theme_version_id": .uuid(expectedVersionID), "target_feedback_id": .uuid(feedbackID),
                                      "reason_text": .string(reason)]) { _, now in
            guard try theme(id: themeID).currentVersionID == expectedVersionID else {
                throw PersistenceError.conflict("The theme gained a newer version")
            }
            let members = try themeMembers(themeID: themeID, versionID: expectedVersionID)
            guard members.feedback.contains(feedbackID) else {
                throw PersistenceError.invalid("The target is not an eligible member of this theme version")
            }
            let target = try required("SELECT kind FROM feedback_events WHERE id=? AND theme_id=?",
                                      [.uuid(feedbackID), .uuid(themeID)], label: "Theme evidence")
            guard try target.text("kind") != "feedback_revoked" else {
                throw PersistenceError.invalid("A revocation cannot be revoked")
            }
            let payload: [String: WireValue] = ["schema_version": "1.0.0", "kind": "feedback_revoked",
                "target_feedback_id": .uuid(feedbackID), "reason_text": .string(reason)]
            let evidence = try insertFeedback(kind: "feedback_revoked", scope: .theme, project: nil, clipID: nil,
                                              gradeID: nil, payload: payload, now: now, themeID: themeID,
                                              themeVersionID: expectedVersionID)
            try db.execute("INSERT INTO feedback_revocations(revocation_event_id,target_event_id) VALUES(?,?)",
                           [.uuid(evidence), .uuid(feedbackID)])
            try markRemoved(.lesson, feedbackID, at: now)
            let removedExamples = Set(try db.query("SELECT id FROM approved_examples WHERE theme_id=? AND approval_event_id=?",
                                                   [.uuid(themeID), .uuid(feedbackID)]).map { try $0.id("id") })
            let removedRules = Set(try db.query("SELECT id FROM theme_rules WHERE theme_id=? AND confirmation_event_id=?",
                                                [.uuid(themeID), .uuid(feedbackID)]).map { try $0.id("id") })
            let version = try insertThemeVersion(themeID: themeID, parentID: expectedVersionID,
                                                 evidence: members.feedback.filter { $0 != feedbackID } + [evidence],
                                                 examples: members.examples.filter { !removedExamples.contains($0) },
                                                 rules: members.rules.filter { !removedRules.contains($0) },
                                                 revocations: members.revocations + [evidence], now: now)
            try setThemeDefault(themeID: themeID, expected: expectedVersionID, target: version)
            return Mutation(bindings: ["theme": themeID, "theme_version": version, "feedback": evidence])
        }
    }

    private func setThemeDefault(themeID: UUID, expected: UUID, target: UUID) throws {
        guard try db.execute("UPDATE themes SET current_version_id=? WHERE id=? AND current_version_id=?",
                             [.uuid(target), .uuid(themeID), .uuid(expected)]) == 1 else {
            throw PersistenceError.conflict("The theme gained a newer version")
        }
    }

    public func rollbackTheme(themeID: UUID, expectedVersionID: UUID, targetVersionID: UUID,
                              commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        try mutation(commandID: commandID, type: "ActivateThemeVersion", themeID: themeID,
                     payload: ["expected_theme_version_id": .uuid(expectedVersionID),
                               "theme_version_id": .uuid(targetVersionID), "mode": "rollback"]) { _, _ in
            let expected = try requireThemeVersion(expectedVersionID, themeID: themeID)
            let target = try requireThemeVersion(targetVersionID, themeID: themeID)
            guard try target.int("ordinal") < expected.int("ordinal") else {
                throw PersistenceError.invalid("Choose an earlier version from the same theme")
            }
            try setThemeDefault(themeID: themeID, expected: expectedVersionID, target: targetVersionID)
            // Whatever the earlier version was taught is in use again, so it leaves Recently Deleted.
            try db.execute("""
                DELETE FROM removals WHERE kind='lesson' AND item_id IN (
                    SELECT feedback_event_id FROM theme_feedback_members WHERE theme_version_id=?)
                """, [.uuid(targetVersionID)])
            return Mutation(bindings: ["theme": themeID, "theme_version": targetVersionID])
        }
    }
}
