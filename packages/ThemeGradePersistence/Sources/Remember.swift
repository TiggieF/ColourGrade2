import Foundation
import ThemeGradeContracts

private struct RememberManifest: Codable {
    let projectID: UUID
    let startingRevision: Int64
    let themeID: UUID
    var expectedPredecessor: UUID
    var rebasedVersionID: UUID? = nil
    var rebasedValidationDigest: String? = nil
    let clipID: UUID
    let gradeID: UUID
    let sourceDigest: String
    let resultDigest: String
    let descriptorDigest: String
    let commandIDs: [UUID]
}

extension ProjectCoordinator {
    public func rememberGrade(projectID: UUID, expectedRevision: Int64, clipID: UUID, gradeID: UUID,
                              sourcePreview: Data, resultPreview: Data, descriptor: Data,
                              macroID: UUID = UUIDv7.make()) throws -> RememberResult {
        let sourceDimensions = try Self.pngDimensions(sourcePreview)
        let resultDimensions = try Self.pngDimensions(resultPreview)
        guard sourceDimensions == resultDimensions, descriptor.count <= 512 * 1024 else {
            throw PersistenceError.invalid("Original and result previews must share geometry and a bounded descriptor")
        }
        let descriptor = try CanonicalJSON.canonicalize(descriptor)
        try Self.validateID(macroID)
        return try locked {
            let sourceHash = ContentDigest.sha256(sourcePreview)
            let resultHash = ContentDigest.sha256(resultPreview)
            let descriptorHash = ContentDigest.sha256(descriptor)
            if let prior = try existingRemember(macroID) {
                guard prior.projectID == projectID, prior.clipID == clipID, prior.gradeID == gradeID,
                      prior.startingRevision == expectedRevision, prior.sourceDigest == sourceHash,
                      prior.resultDigest == resultHash, prior.descriptorDigest == descriptorHash else {
                    throw PersistenceError.conflict("IDEMPOTENCY_MISMATCH")
                }
            } else {
                try db.transaction {
                    let project = try self.project(id: projectID)
                    guard project.revision == expectedRevision else {
                        throw PersistenceError.stale(expected: expectedRevision, actual: project.revision)
                    }
                    let clip = try requireClip(clipID, projectID: projectID)
                    let grade = try self.grade(id: gradeID)
                    guard grade.clipID == clipID, grade.mappingID == clip.mappingID, grade.themeID == project.themeID else {
                        throw PersistenceError.invalid("Choose a grade from the project's theme and current source mapping")
                    }
                    _ = try recipe(gradeID: gradeID)
                    let predecessor = try theme(id: project.themeID).currentVersionID
                    let now = Self.timestamp()
                    let source = try register(sourcePreview, mediaType: "image/png", role: "source_preview", at: now)
                    let result = try register(resultPreview, mediaType: "image/png", role: "result_preview", at: now)
                    let profile = try register(descriptor, mediaType: "application/json", role: "source_descriptor", at: now)
                    let manifest = RememberManifest(projectID: projectID, startingRevision: expectedRevision,
                                                    themeID: project.themeID, expectedPredecessor: predecessor,
                                                    clipID: clipID, gradeID: gradeID, sourceDigest: source,
                                                    resultDigest: result, descriptorDigest: profile,
                                                    commandIDs: (0..<5).map { _ in Self.newID() })
                    let digest = try registerJSON(manifest, role: "workflow_macro", at: now)
                    for item in [source, result, profile] { try edge(digest, item, role: "pending_approved_example") }
                    try db.execute("""
                        INSERT INTO workflow_macros(id,macro_type,project_id,theme_id,source_grade_version_id,state,next_step,
                            manifest_sha256,created_at,updated_at) VALUES(?,'add_to_theme',?,?,?,'running',1,?,?,?)
                        """, [.uuid(macroID), .uuid(projectID), .uuid(project.themeID), .uuid(gradeID),
                              .text(digest), .text(now), .text(now)])
                }
            }
            return try continueRemember(macroID, pinRevision: nil)
        }
    }

    public func resumeRemember(macroID: UUID, expectedProjectRevision: Int64? = nil,
                               expectedThemeVersionID: UUID? = nil) throws -> RememberResult {
        try locked {
            let status = try rememberStatus(macroID: macroID)
            if status.state == .pendingPredecessor {
                guard let expectedThemeVersionID else { return status }
                try rebaseRemember(macroID, status: status, expectedThemeVersionID: expectedThemeVersionID)
            }
            return try continueRemember(macroID, pinRevision: expectedProjectRevision)
        }
    }

    public func pendingRemember(projectID: UUID) throws -> [RememberResult] {
        try locked {
            try db.query("""
                SELECT w.id FROM workflow_macros w LEFT JOIN grade_versions g ON g.id=w.source_grade_version_id
                WHERE w.project_id=? AND w.state<>'succeeded' AND \(Self.notRemoved(.clip, "g.clip_instance_id")) ORDER BY w.created_at,w.id
                """, [.uuid(projectID)]).map { try rememberStatus(macroID: $0.id("id")) }
        }
    }

    public func rememberStatus(macroID: UUID) throws -> RememberResult {
        try locked {
            let row = try required("SELECT * FROM workflow_macros WHERE id=?", [.uuid(macroID)], label: "Remember workflow")
            guard let state = RememberResult.State(rawValue: try row.text("state")) else {
                throw PersistenceError.corrupt("Invalid Remember workflow state")
            }
            let draft = try rememberedStep(macroID, 4)?.themeVersionID
                ?? existingRemember(macroID)?.rebasedVersionID
                ?? rememberedStep(macroID, 2)?.themeVersionID
            let project = try self.project(id: row.id("project_id"))
            return try RememberResult(macroID: macroID, state: state, nextStep: Int(row.int("next_step")),
                                      themeVersionID: draft, projectRevision: project.revision)
        }
    }

    private func existingRemember(_ macroID: UUID) throws -> RememberManifest? {
        guard let row = try db.query("SELECT manifest_sha256 FROM workflow_macros WHERE id=?", [.uuid(macroID)]).first else {
            return nil
        }
        return try JSONDecoder().decode(RememberManifest.self, from: artifact(digest: row.text("manifest_sha256")))
    }

    private func rememberedStep(_ macroID: UUID, _ step: Int) throws -> CommandReceipt? {
        guard let row = try db.query("SELECT result_sha256 FROM workflow_macro_steps WHERE macro_id=? AND step_number=?",
                                     [.uuid(macroID), .int(Int64(step))]).first else { return nil }
        return try JSONDecoder().decode(CommandReceipt.self, from: artifact(digest: row.text("result_sha256")))
    }

    private func advanceRemember(_ macroID: UUID, step: Int, receipt: CommandReceipt) throws {
        try db.transaction {
            let result = try required("SELECT result_sha256 FROM command_results WHERE command_id=?", [.uuid(receipt.commandID)],
                                      label: "Committed workflow step").text("result_sha256")
            try db.execute("""
                INSERT OR IGNORE INTO workflow_macro_steps(macro_id,step_number,command_id,result_sha256) VALUES(?,?,?,?)
                """, [.uuid(macroID), .int(Int64(step)), .uuid(receipt.commandID), .text(result)])
            try db.execute("""
                UPDATE workflow_macros SET next_step=?,state=?,updated_at=? WHERE id=? AND next_step=?
                """, [.int(Int64(step + 1)), .text(step == 5 ? "succeeded" : "running"), .text(Self.timestamp()),
                      .uuid(macroID), .int(Int64(step))])
        }
        try faultInjector?(.afterThemeStep(step))
    }

    private func rebaseRemember(_ macroID: UUID, status: RememberResult, expectedThemeVersionID: UUID) throws {
        try db.transaction {
            guard var old = try existingRemember(macroID),
                  try theme(id: old.themeID).currentVersionID == expectedThemeVersionID else {
                throw PersistenceError.conflict("The theme gained a newer version before the review could apply")
            }
            let now = Self.timestamp()
            old.expectedPredecessor = expectedThemeVersionID
            if status.nextStep > 2 {
                // Already committed draft/validation receipts remain immutable. Rebase an explicit successor.
                let draft = try draftRememberVersion(macroID, manifest: old, at: now)
                try validateExampleClosure(themeID: old.themeID, versionID: draft)
                let validation = try registerJSON([
                    "schema_version": "1.0.0", "status": "validated", "theme_id": .uuid(old.themeID),
                    "theme_version_id": .uuid(draft), "expected_predecessor_id": .uuid(expectedThemeVersionID)
                ] as [String: WireValue], role: "theme_validation_report", at: now)
                old.rebasedVersionID = draft
                old.rebasedValidationDigest = validation
            }
            let digest = try registerJSON(old, role: "workflow_macro", at: now)
            for dependency in [old.sourceDigest, old.resultDigest, old.descriptorDigest] {
                try edge(digest, dependency, role: "pending_approved_example")
            }
            if let report = old.rebasedValidationDigest { try edge(digest, report, role: "theme_validation_report") }
            try db.execute("UPDATE workflow_macros SET manifest_sha256=?,state='running',updated_at=? WHERE id=?",
                           [.text(digest), .text(now), .uuid(macroID)])
        }
    }

    private func draftRememberVersion(_ macroID: UUID, manifest: RememberManifest, at time: String) throws -> UUID {
        guard let evidence = try rememberedStep(macroID, 1)?.feedbackID,
              let example = try rememberedStep(macroID, 1)?.bindings["example"] else {
            throw PersistenceError.corrupt("Remember workflow lost approval evidence")
        }
        let previous = try themeMembers(themeID: manifest.themeID, versionID: manifest.expectedPredecessor)
        return try insertThemeVersion(themeID: manifest.themeID, parentID: manifest.expectedPredecessor,
                                      evidence: previous.feedback + [evidence], examples: previous.examples + [example],
                                      rules: previous.rules, revocations: previous.revocations, now: time)
    }

    private func validateExampleClosure(themeID: UUID, versionID: UUID) throws {
        let members = try themeMembers(themeID: themeID, versionID: versionID)
        for id in members.examples {
            let example = try approvedExample(required("SELECT * FROM approved_examples WHERE id=? AND theme_id=?",
                                                        [.uuid(id), .uuid(themeID)], label: "Theme example"))
            _ = try artifact(digest: example.sourcePreviewDigest)
            _ = try artifact(digest: example.resultPreviewDigest)
            _ = try artifact(digest: example.descriptorDigest)
            _ = try recipe(gradeID: example.gradeID)
        }
    }

    private func continueRemember(_ macroID: UUID, pinRevision: Int64?) throws -> RememberResult {
        guard let manifest = try existingRemember(macroID), manifest.commandIDs.count == 5 else {
            throw PersistenceError.missing("Remember workflow")
        }
        let status = try rememberStatus(macroID: macroID)
        if status.state == .succeeded { return status }
        if status.state == .pendingAdoption, pinRevision == nil { return status }
        for step in status.nextStep...5 {
            do {
                let receipt = try executeRememberStep(macroID, step: step, manifest: manifest, pinRevision: pinRevision)
                try advanceRemember(macroID, step: step, receipt: receipt)
            } catch let error as PersistenceError {
                let state: RememberResult.State
                switch (step, error) {
                case (5, .stale), (5, .conflict): state = .pendingAdoption
                case (2...4, .conflict): state = .pendingPredecessor
                default: throw error
                }
                try db.execute("UPDATE workflow_macros SET state=?,updated_at=? WHERE id=?",
                               [.text(state.rawValue), .text(Self.timestamp()), .uuid(macroID)])
                return try rememberStatus(macroID: macroID)
            }
        }
        return try rememberStatus(macroID: macroID)
    }

    private func executeRememberStep(_ macroID: UUID, step: Int, manifest: RememberManifest,
                                     pinRevision: Int64?) throws -> CommandReceipt {
        let commandID = manifest.commandIDs[step - 1]
        switch step {
        case 1:
            return try approve(projectID: manifest.projectID, expectedRevision: manifest.startingRevision, clipID: manifest.clipID,
                               gradeID: manifest.gradeID, scope: .theme, label: nil,
                               example: (manifest.sourceDigest, manifest.resultDigest, manifest.descriptorDigest), commandID: commandID)
        case 2:
            guard let evidenceID = try rememberedStep(macroID, 1)?.feedbackID,
                  let exampleID = try rememberedStep(macroID, 1)?.bindings["example"] else {
                throw PersistenceError.corrupt("Remember workflow lost example evidence")
            }
            return try mutation(commandID: commandID, type: "CreateThemeDraft", themeID: manifest.themeID,
                                payload: ["expected_theme_version_id": .uuid(manifest.expectedPredecessor),
                                          "feedback_id": .uuid(evidenceID), "approved_example_id": .uuid(exampleID)]) { _, now in
                guard try theme(id: manifest.themeID).currentVersionID == manifest.expectedPredecessor else {
                    throw PersistenceError.conflict("The theme gained a newer version")
                }
                let version = try draftRememberVersion(macroID, manifest: manifest, at: now)
                return Mutation(bindings: ["theme": manifest.themeID, "theme_version": version])
            }
        case 3:
            guard let version = try manifest.rebasedVersionID ?? rememberedStep(macroID, 2)?.themeVersionID else {
                throw PersistenceError.corrupt("Remember workflow lost its drafted version")
            }
            return try mutation(commandID: commandID, type: "ValidateThemeVersion", themeID: manifest.themeID,
                                payload: ["theme_version_id": .uuid(version)]) { _, _ in
                try validateExampleClosure(themeID: manifest.themeID, versionID: version)
                return Mutation(bindings: ["theme": manifest.themeID, "theme_version": version])
            }
        case 4:
            guard let version = try manifest.rebasedVersionID ?? rememberedStep(macroID, 3)?.themeVersionID else {
                throw PersistenceError.corrupt("Remember workflow lost validation receipt")
            }
            return try activateTheme(themeID: manifest.themeID, expectedVersionID: manifest.expectedPredecessor,
                                     newVersionID: version, validationCommandID: manifest.commandIDs[2],
                                     rebasedValidation: manifest.rebasedValidationDigest, commandID: commandID)
        case 5:
            guard let version = try rememberedStep(macroID, 4)?.themeVersionID,
                  let originalRevision = try rememberedStep(macroID, 1)?.afterRevision else {
                throw PersistenceError.corrupt("Remember workflow lost activation or approval receipt")
            }
            // A reviewed adoption may use a fresh revision while preserving its original evidence.
            guard try project(id: manifest.projectID).themeID == manifest.themeID else {
                throw PersistenceError.conflict("The project now uses another theme")
            }
            return try pinTheme(projectID: manifest.projectID, expectedRevision: pinRevision ?? originalRevision,
                                themeID: manifest.themeID, themeVersionID: version, commandID: commandID)
        default:
            throw PersistenceError.corrupt("Unrecognized Remember workflow step")
        }
    }

    private func activateTheme(themeID: UUID, expectedVersionID: UUID, newVersionID: UUID,
                               validationCommandID: UUID, rebasedValidation: String? = nil,
                               commandID: UUID) throws -> CommandReceipt {
        try mutation(commandID: commandID, type: "ActivateThemeVersion", themeID: themeID,
                     payload: ["expected_theme_version_id": .uuid(expectedVersionID), "theme_version_id": .uuid(newVersionID),
                               "validation_command_id": .uuid(validationCommandID),
                               "rebased_validation_sha256": .text(rebasedValidation)]) { _, _ in
            if let rebasedValidation {
                guard let report = try jsonArtifact(rebasedValidation).objectValue,
                      report["status"]?.stringValue == "validated", report["theme_id"]?.uuidValue == themeID,
                      report["theme_version_id"]?.uuidValue == newVersionID,
                      report["expected_predecessor_id"]?.uuidValue == expectedVersionID else {
                    throw PersistenceError.conflict("Rebase report belongs to another theme version")
                }
            } else {
                let report = try required("""
                    SELECT result_sha256 FROM command_results WHERE command_id=? AND command_type='ValidateThemeVersion' AND theme_id=?
                    """, [.uuid(validationCommandID), .uuid(themeID)], label: "Theme validation report")
                let validated = try JSONDecoder().decode(CommandReceipt.self, from: artifact(digest: report.text("result_sha256")))
                guard validated.themeVersionID == newVersionID else {
                    throw PersistenceError.conflict("Validation report belongs to another theme version")
                }
            }
            let version = try requireThemeVersion(newVersionID, themeID: themeID)
            guard version["parent_id"].id == expectedVersionID,
                  try db.execute("UPDATE themes SET current_version_id=? WHERE id=? AND current_version_id=?",
                                 [.uuid(newVersionID), .uuid(themeID), .uuid(expectedVersionID)]) == 1 else {
                throw PersistenceError.conflict("The theme gained a newer version")
            }
            return Mutation(bindings: ["theme": themeID, "theme_version": newVersionID])
        }
    }
}
