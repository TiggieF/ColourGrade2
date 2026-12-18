import Foundation
import ThemeGradeContracts

/// Something taken out of the library that can still be put back (N23).
public struct RemovedItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case project, clip, version, style, theme
        /// An example or a rule that a theme was taught.
        case lesson
    }

    public struct ID: Hashable, Sendable {
        public let kind: Kind
        public let item: UUID

        public init(_ kind: Kind, _ item: UUID) {
            self.kind = kind
            self.item = item
        }
    }

    /// Removed things are deleted for good after this many days.
    public static let daysKept = 30

    public let id: ID
    public let name: String
    /// The project of a photo, the photo of a version, or the theme of an example.
    public let origin: String?
    public let mediaKind: MediaKind?
    public let removedAt: Date

    public var deletedForGoodAt: Date { removedAt.addingTimeInterval(Double(Self.daysKept) * 86_400) }
}

extension ProjectCoordinator {
    static func notRemoved(_ kind: RemovedItem.Kind, _ column: String) -> String {
        "NOT EXISTS (SELECT 1 FROM removals x WHERE x.kind='\(kind.rawValue)' AND x.item_id=\(column))"
    }

    func isRemoved(_ kind: RemovedItem.Kind, _ id: UUID) throws -> Bool {
        try !db.query("SELECT 1 FROM removals WHERE kind=? AND item_id=?", [.text(kind.rawValue), .uuid(id)]).isEmpty
    }

    func markRemoved(_ kind: RemovedItem.Kind, _ id: UUID, at now: String) throws {
        try db.execute("INSERT OR REPLACE INTO removals(kind,item_id,removed_at) VALUES(?,?,?)", [.text(kind.rawValue), .uuid(id), .text(now)])
    }

    // MARK: Remove

    /// Takes photos and videos out of a project. Their grades, areas and versions stay with them until they are deleted for good.
    @discardableResult
    public func removeClips(projectID: UUID, expectedRevision: Int64, clipIDs: [UUID],
                            commandID: UUID = UUIDv7.make()) throws -> CommandReceipt {
        guard !clipIDs.isEmpty, Set(clipIDs).count == clipIDs.count else { throw PersistenceError.invalid("Choose a photo or video to remove.") }
        return try mutation(commandID: commandID, type: "RemoveClips", projectID: projectID, expectedRevision: expectedRevision,
                            payload: ["clip_instance_ids": .array(clipIDs.map(WireValue.uuid))]) { _, now in
            guard try !followsTimeline(projectID) else {
                throw PersistenceError.conflict("This project follows a Final Cut Pro timeline, so its clips stay together. Remove the whole project instead.")
            }
            for id in clipIDs {
                _ = try requireClip(id, projectID: projectID)
                try markRemoved(.clip, id, at: now)
            }
            return Mutation(bindings: Self.numbered(clipIDs), semantic: true)
        }
    }

    public func followsTimeline(_ projectID: UUID) throws -> Bool {
        try locked {
            try !db.query("SELECT 1 FROM project_events WHERE project_id=? AND event_type='ImportFCPXMLTimeline' LIMIT 1",
                          [.uuid(projectID)]).isEmpty
        }
    }

    private static func numbered(_ ids: [UUID]) -> [String: UUID] {
        Dictionary(uniqueKeysWithValues: ids.enumerated().map { ("clip_\($0.offset + 1)", $0.element) })
    }

    /// Takes versions out of a photo's history. The current version and the original always stay.
    public func removeVersions(clipID: UUID, gradeIDs: [UUID]) throws {
        guard !gradeIDs.isEmpty else { throw PersistenceError.invalid("Choose a version to delete.") }
        try locked {
            try db.transaction {
                let clip = try clip(id: clipID), now = Self.timestamp()
                for id in gradeIDs {
                    let version = try grade(id: id)
                    guard version.clipID == clipID, try !isRemoved(.version, id) else { throw PersistenceError.missing("Version") }
                    guard id != clip.workingGradeID else {
                        throw PersistenceError.conflict("This is the current version. Restore another version first, then delete this one.")
                    }
                    guard version.parentID != nil else {
                        throw PersistenceError.conflict("The original version stays, so you can always go back to it.")
                    }
                    try markRemoved(.version, id, at: now)
                }
            }
        }
    }

    /// Takes a theme out of the library with everything it was taught.
    public func removeTheme(id: UUID) throws {
        try locked {
            try db.transaction {
                let theme = try theme(id: id)
                guard try !isRemoved(.theme, id) else { throw PersistenceError.missing("Theme") }
                let users = try db.query("SELECT name FROM projects WHERE theme_id=? AND deleted_at IS NULL ORDER BY name", [.uuid(id)])
                    .map { try "“\($0.text("name"))”" }
                guard users.isEmpty else {
                    throw PersistenceError.conflict("\(users.formatted(.list(type: .and))) \(users.count == 1 ? "uses" : "use") “\(theme.name)”. Choose another theme there first.")
                }
                try markRemoved(.theme, id, at: Self.timestamp())
            }
        }
    }

    // MARK: Recently Deleted

    /// What can still be put back, newest first. Things inside a removed project, photo or theme come back with it,
    /// so they are not listed on their own.
    public func removedItems() throws -> [RemovedItem] {
        try locked {
            try db.query("SELECT kind,item_id,removed_at FROM removals WHERE emptied_at IS NULL ORDER BY removed_at DESC,item_id").compactMap { row in
                guard let kind = try RemovedItem.Kind(rawValue: row.text("kind")),
                      let date = try Self.date(row.text("removed_at")) else { throw PersistenceError.corrupt("Invalid removal record") }
                return try describe(RemovedItem.ID(kind, row.id("item_id")), removedAt: date)
            }
        }
    }

    static func date(_ timestamp: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: timestamp)
    }

    private func describe(_ id: RemovedItem.ID, removedAt: Date) throws -> RemovedItem? {
        func item(_ name: String, _ origin: String? = nil, _ media: MediaKind? = nil) -> RemovedItem {
            RemovedItem(id: id, name: name, origin: origin, mediaKind: media, removedAt: removedAt)
        }
        let key = [SQLValue.uuid(id.item)]
        switch id.kind {
        case .project:
            return try item(required("SELECT name FROM projects WHERE id=?", key, label: "Project").text("name"))
        case .style:
            return try item(required("SELECT name FROM styles WHERE id=?", key, label: "Style").text("name"))
        case .theme:
            return try item(theme(id: id.item).name)
        case .clip:
            guard let row = try db.query("""
                SELECT c.source_asset_id,p.name FROM clip_instances c JOIN projects p ON p.id=c.project_id WHERE c.id=? AND p.deleted_at IS NULL
                """, key).first else { return nil }
            let source = try asset(id: row.id("source_asset_id"))
            return try item(source.name, row.text("name"), source.mediaKind)
        case .version:
            let version = try grade(id: id.item)
            guard let clip = try? clip(id: version.clipID) else { return nil }
            let source = try asset(id: clip.sourceAssetID)
            return item(version.label, source.name, source.mediaKind)
        case .lesson:
            let row = try required("SELECT * FROM feedback_events WHERE id=?", key, label: "Theme example")
            let owner = try theme(id: row.id("theme_id"))
            guard try !isRemoved(.theme, owner.id) else { return nil }
            if let gradeID = row["grade_version_id"].id, let source = try? asset(id: grade(id: gradeID).sourceAssetID) {
                return item(source.name, owner.name, source.mediaKind)
            }
            let rule = try jsonArtifact(row.text("payload_sha256")).objectValue?["rule"]?.objectValue?["input"]?.objectValue
            return item(rule?["preference"]?.stringValue ?? "A comparison", owner.name)
        }
    }

    // MARK: Put back

    public func restore(_ items: [RemovedItem.ID]) throws {
        try locked {
            for id in items {
                guard try !db.query("SELECT 1 FROM removals WHERE kind=? AND item_id=? AND emptied_at IS NULL",
                                    [.text(id.kind.rawValue), .uuid(id.item)]).isEmpty else {
                    throw PersistenceError.missing("It isn’t in Recently Deleted any more.")
                }
            }
            let clips = items.filter { $0.kind == .clip }.map(\.item)
            for (projectID, group) in try Dictionary(grouping: clips, by: { try retainedClipBinding($0).projectID }) {
                let project = try self.project(id: projectID)
                _ = try mutation(commandID: UUIDv7.make(), type: "RestoreClips", projectID: projectID, expectedRevision: project.revision,
                                 payload: ["clip_instance_ids": .array(group.map(WireValue.uuid))]) { _, _ in
                    for id in group { try unmark(.init(.clip, id)) }
                    return Mutation(bindings: Self.numbered(group), semantic: true)
                }
            }
            for id in items where id.kind == .lesson { try restoreLesson(id.item) }
            try db.transaction {
                for id in items {
                    switch id.kind {
                    case .clip, .lesson: continue
                    case .project:
                        try db.execute("UPDATE projects SET deleted_at=NULL,updated_at=? WHERE id=?", [.text(Self.timestamp()), .uuid(id.item)])
                    case .style: try restoreStyle(id.item)
                    case .theme, .version: break
                    }
                    try unmark(id)
                }
            }
        }
    }

    private func unmark(_ id: RemovedItem.ID) throws {
        try db.execute("DELETE FROM removals WHERE kind=? AND item_id=?", [.text(id.kind.rawValue), .uuid(id.item)])
    }

    /// A style that was given the same name in the meantime keeps it, and the restored one gets a number.
    private func restoreStyle(_ id: UUID) throws {
        let name = try required("SELECT name FROM styles WHERE id=?", [.uuid(id)], label: "Style").text("name")
        let taken = Set(try styles().map { $0.name.lowercased() })
        var restored = name, number = 2
        while taken.contains(restored.lowercased()) {
            restored = String(name.prefix(76)) + " \(number)"
            number += 1
        }
        try db.execute("UPDATE styles SET removed_at=NULL,name=? WHERE id=?", [.text(restored), .uuid(id)])
    }

    /// Adds what was withdrawn to the theme again, as a new version of the theme.
    private func restoreLesson(_ feedbackID: UUID) throws {
        let target = try required("SELECT theme_id FROM feedback_events WHERE id=?", [.uuid(feedbackID)], label: "Theme example")
        let themeID = try target.id("theme_id")
        _ = try mutation(commandID: UUIDv7.make(), type: "RestoreFeedback", themeID: themeID,
                         payload: ["target_feedback_id": .uuid(feedbackID)]) { _, now in
            let current = try theme(id: themeID).currentVersionID
            let members = try themeMembers(themeID: themeID, versionID: current)
            let revocations = Set(try db.query("SELECT revocation_event_id FROM feedback_revocations WHERE target_event_id=?",
                                               [.uuid(feedbackID)]).map { try $0.id("revocation_event_id") })
            func owned(_ table: String, _ column: String) throws -> [UUID] {
                try db.query("SELECT id FROM \(table) WHERE theme_id=? AND \(column)=?", [.uuid(themeID), .uuid(feedbackID)]).map { try $0.id("id") }
            }
            let version = try insertThemeVersion(
                themeID: themeID, parentID: current, evidence: members.feedback.filter { !revocations.contains($0) } + [feedbackID],
                examples: members.examples + owned("approved_examples", "approval_event_id"),
                rules: members.rules + owned("theme_rules", "confirmation_event_id"),
                revocations: members.revocations.filter { !revocations.contains($0) }, now: now)
            try db.execute("UPDATE themes SET current_version_id=? WHERE id=?", [.uuid(version), .uuid(themeID)])
            try unmark(.init(.lesson, feedbackID))
            return Mutation(bindings: ["theme": themeID, "theme_version": version, "feedback": feedbackID])
        }
    }
}
