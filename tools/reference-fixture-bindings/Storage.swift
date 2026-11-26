import CSQLite
import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

private struct SavedFixture {
    let project: ProjectRecord
    let clip: ClipRecord
    let grade: GradeRecord
}

func immutability(_ input: JSONValue) throws -> [String: Any] {
    let fixtureSource = URL(fileURLWithPath: try string(input, "source_path"))
    let sourceDigest = try string(input, "source_digest")
    let recipeBytes = try CanonicalJSON.encode(field(input, "recipe"))
    let recipe = try CanonicalJSON.decode(RecipeV1.self, from: recipeBytes)
    let folder = FileManager.default.temporaryDirectory.appending(path: "tg-f006-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let library = folder.appending(path: "library")
    let source = folder.appending(path: "source.png")
    try FileManager.default.copyItem(at: fixtureSource, to: source)
    let original = try Data(contentsOf: source)
    let image = try StillMedia.open(original)
    guard image.sourceDigest == sourceDigest, image.width == 2, image.height == 2, !image.profileWasDeclared else {
        throw FixtureError("Expected a tagged 2×2 sRGB source matching the generated fixture digest")
    }

    let before: SavedFixture = try {
        let coordinator = try ProjectCoordinator(root: library)
        let theme = try coordinator.createTheme(name: "Fixture Theme A")
        _ = try coordinator.createTheme(name: "Fixture Theme B")
        let project = try coordinator.createProject(name: "Fixture still", themeID: theme.id)
        let asset = StillAssetInput(id: recipe.sourceAssetID, clipID: recipe.clipInstanceID, url: source,
                                    width: image.width, height: image.height, profile: .sRGB,
                                    orientation: image.orientation, managed: true,
                                    declaredProfile: image.profileWasDeclared, expectedSourceDigest: sourceDigest)
        let receipt = try coordinator.importStill(projectID: project.id, expectedRevision: project.revision,
                                                  asset: asset, recipe: recipe)
        guard let gradeID = receipt.gradeID else { throw FixtureError("Still import did not save a grade") }
        return SavedFixture(project: try coordinator.project(id: project.id), clip: try coordinator.clip(id: asset.clipID),
                            grade: try coordinator.grade(id: gradeID))
    }()

    let database = library.appending(path: "themegrade.sqlite3")
    let id = before.grade.id.uuidString.lowercased()
    let sql = "SELECT * FROM grade_versions WHERE id='\(id)'"
    let rowBefore = try withSQLite(database) { try row($0, sql) }
    let attempted: [String] = try withSQLite(database) { connection in
        try execute(connection, "PRAGMA foreign_keys=ON")
        return [
            try triggeredMutation(connection, "UPDATE grade_versions SET created_at='fixture mutation' WHERE id='\(id)'"),
            try triggeredMutation(connection, "DELETE FROM grade_versions WHERE id='\(id)'")
        ]
    }
    // Inspect every column on fresh connections and check the coordinator's reopened state.
    let reopened = try ProjectCoordinator(root: library)
    let grades = try reopened.grades(clipID: before.clip.id)
    let recipeOnDisk = try reopened.artifact(digest: before.grade.recipeDigest)
    let rowAfter = try withSQLite(database) { try row($0, sql) }
    let sourceOnDisk = try reopened.sourceData(assetID: before.clip.sourceAssetID)
    let projectAfter = try reopened.project(id: before.project.id)
    let clipAfter = try reopened.clip(id: before.clip.id)
    return ["update": attempted[0], "delete": attempted[1],
            "row_unchanged": rowBefore == rowAfter && grades == [before.grade],
            "recipe_digest": ContentDigest.sha256(recipeOnDisk),
            "recorded_recipe_digest": before.grade.recipeDigest,
            "recipe_unchanged": recipeOnDisk == recipeBytes,
            "source_unchanged": try Data(contentsOf: source) == original && sourceOnDisk == original,
            "project_unchanged": projectAfter == before.project,
            "pointers_unchanged": clipAfter == before.clip && clipAfter.acceptedGradeID == nil,
            "grade_count": grades.count]
}

private func withSQLite<T>(_ url: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
    var database: OpaquePointer?
    defer { sqlite3_close(database) }
    guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let database else {
        throw FixtureError("Cannot open fixture database")
    }
    return try body(database)
}

private func execute(_ connection: OpaquePointer, _ sql: String) throws {
    guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
        throw FixtureError(String(cString: sqlite3_errmsg(connection)))
    }
}

private func triggeredMutation(_ connection: OpaquePointer, _ sql: String) throws -> String {
    let status = sqlite3_exec(connection, sql, nil, nil, nil)
    if status == SQLITE_OK { return "ok" }
    // SQLite's extended SQLITE_CONSTRAINT_TRIGGER macro is unavailable to Swift.
    let triggerConstraint = SQLITE_CONSTRAINT | (7 << 8)
    guard status == SQLITE_CONSTRAINT, sqlite3_extended_errcode(connection) == triggerConstraint else {
        throw FixtureError("Unexpected SQLite failure: \(String(cString: sqlite3_errmsg(connection)))")
    }
    return String(cString: sqlite3_errmsg(connection))
}

private func row(_ connection: OpaquePointer, _ sql: String) throws -> [String?] {
    var statement: OpaquePointer?
    defer { sqlite3_finalize(statement) }
    guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK,
          let statement, sqlite3_step(statement) == SQLITE_ROW else {
        throw FixtureError("Could not read grade fixture row")
    }
    let columns = (0..<sqlite3_column_count(statement)).map {
        sqlite3_column_text(statement, $0).map { String(cString: $0) }
    }
    guard sqlite3_step(statement) == SQLITE_DONE else { throw FixtureError("Expected one grade fixture row") }
    return columns
}
