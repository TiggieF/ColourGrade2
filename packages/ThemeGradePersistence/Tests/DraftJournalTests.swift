import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
@testable import ThemeGradePersistence
import XCTest

final class DraftJournalTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        let drafts = root.appending(path: DraftJournal.folderName)
        _ = chmod(drafts.path, 0o700)
        try? FileManager.default.removeItem(at: root)
    }

    private func base(grade: UUID? = UUID(), digest: String? = nil) -> DraftJournalEntry.Base {
        DraftJournalEntry.Base(projectID: UUID(), projectRevision: 7, clipID: UUID(), mappingID: UUID(),
                               baseGradeID: grade, frameIndexDigest: digest)
    }

    private func still(exposure: Double = 1, base: DraftJournalEntry.Base? = nil) -> DraftJournalEntry {
        var ops = OpsV1.identity
        ops.exposureEV = exposure
        ops.saturation = 0.1 + 0.2
        return .still(base ?? self.base(), .init(ops: ops, lutStrength: 0.7))
    }

    private func video() -> DraftJournalEntry {
        .video(base(digest: String(repeating: "a", count: 64)),
               .init(scope: "This Clip", frames: 1..<3, anchor: 2, rangeStart: 1, rangeStartWasSet: true, rangeEnd: 3,
                     exposureTrim: 1, saturationTrim: -0.6000000000000001))
    }

    private func mask() throws -> DraftJournalEntry {
        let base = base(grade: nil, digest: String(repeating: "b", count: 64))
        let frame = ManualMaskFrame(clipID: base.clipID, mappingID: base.mappingID, sourceAssetID: UUID(),
                                    sourceMediaDigest: String(repeating: "c", count: 64),
                                    frameIndexDigest: String(repeating: "b", count: 64), orientation: 1,
                                    orientedWidth: 64, orientedHeight: 36, sampleIndex: 4,
                                    pts: try RationalTime(ticks: 4004, timescale: 24000))
        let edits = [ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0.1, y: 0.2), to: MaskPoint(x: 0.6, y: 0.7))),
                     ManualMaskEdit(operation: .subtract, shape: .brush(points: [MaskPoint(x: 0.3, y: 0.3)], radius: 0.05))]
        let values = DraftJournalEntry.Mask(frame: frame, edits: edits, vertices: [MaskPoint(x: 0.9, y: 0.1)],
                                            viewport: MaskViewRect(x: 0, y: 0, width: 640, height: 360),
                                            featherRadius: 3, name: "Face", correction: nil)
        return .mask(base, values)
    }

    func testRoundTripAfterAbandonedSessionRestoresExactValues() throws {
        let drafts = [still(), video(), try mask()]
        var journal: DraftJournal? = try DraftJournal(root: root)
        journal?.record(drafts)
        journal?.flush()
        let session = try XCTUnwrap(journal?.sessionID)
        journal = nil // The lock is released as it would be on process death.

        let next = try DraftJournal(root: root)
        let recovery = next.recover()
        XCTAssertEqual(recovery.drafts.map(\.sessionID), [session, session, session])
        let restored = recovery.drafts.map(\.entry)
        XCTAssertEqual(restored.count, 3)
        for (original, entry) in zip(drafts, restored) {
            XCTAssertTrue(entry.sameDraft(as: original))
            XCTAssertFalse(entry.savedAt.isEmpty)
        }
        XCTAssertEqual(restored[0].still?.ops.saturation, 0.1 + 0.2)
        XCTAssertEqual(restored[1].video?.saturationTrim, -0.6000000000000001)
        XCTAssertEqual(restored[1].video?.frames, 1..<3)
        let drawing = try XCTUnwrap(restored[2].mask)
        XCTAssertEqual(try drawing.edits(), [
            ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: 0.1, y: 0.2), to: MaskPoint(x: 0.6, y: 0.7))),
            ManualMaskEdit(operation: .subtract, shape: .brush(points: [MaskPoint(x: 0.3, y: 0.3)], radius: 0.05))
        ])
        XCTAssertEqual(try drawing.vertices(), [MaskPoint(x: 0.9, y: 0.1)])
        XCTAssertEqual(drawing.frame(restored[2].base)?.pts, try RationalTime(ticks: 4004, timescale: 24000))
    }

    func testLiveSessionIsNotClaimedByASecondOpener() throws {
        let live = try DraftJournal(root: root)
        live.record([still()])
        live.flush()
        let second = try DraftJournal(root: root)
        XCTAssertTrue(second.recover().drafts.isEmpty)
        XCTAssertEqual(live.entries.count, 1)
    }

    func testChangesCoalesceToOneWritePerIntervalAndRemovalClearsAtOnce() throws {
        let journal = try DraftJournal(root: root, interval: 0.5)
        let target = root.appending(path: "Drafts/\(journal.sessionID.uuidString.lowercased()).json")
        let fixed = base()
        journal.record([still(exposure: 0, base: fixed)])
        journal.flush()
        XCTAssertEqual(journal.writes, 1)
        // Twenty changes inside one interval become a single write of the newest values.
        for step in 1...20 { journal.record([still(exposure: Double(step) / 10, base: fixed)]) }
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertEqual(journal.writes, 1)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(journal.writes, 2)
        let recorded = try CanonicalJSON.decode(JSONValue.self, from: Data(contentsOf: target))
        let exposure = recorded["entries"]?.arrayValue?.first?["still"]?["ops"]?.arrayValue?.first?["params"]?["ev"]
        XCTAssertEqual(exposure, .number(2))

        // After a quiet interval the next change is written at once.
        Thread.sleep(forTimeInterval: 0.5)
        journal.record([still(exposure: 2.25, base: fixed)])
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(journal.writes, 3)

        // Saving or discarding removes the draft without waiting for the interval.
        journal.record([still(exposure: 2.5, base: fixed)])
        journal.record([])
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(journal.writes, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        journal.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "Drafts/\(journal.sessionID.uuidString.lowercased()).lock").path))
    }

    func testUnchangedDraftKeepsItsTimestamp() throws {
        let journal = try DraftJournal(root: root, interval: 0)
        let entry = still()
        journal.record([entry])
        journal.flush()
        let first = try XCTUnwrap(journal.entries.first?.savedAt)
        Thread.sleep(forTimeInterval: 0.01)
        journal.record([entry, video()])
        journal.flush()
        XCTAssertEqual(journal.entries.first?.savedAt, first)
    }

    func testOutdatedBaseIsReported() throws {
        let entry = video()
        let digest = entry.base.frameIndexDigest
        let asset = AssetRecord(id: UUID(), sha256: String(repeating: "c", count: 64), byteLength: 1, probeDigest: "",
                                name: "Clip", profile: .rec709, width: 64, height: 36, orientation: 1, mediaKind: .video,
                                frameIndexDigest: digest, sourceRange: nil)
        func clip(grade: UUID?, mapping: UUID? = nil) -> ClipRecord {
            ClipRecord(id: entry.base.clipID, projectID: entry.base.projectID, sourceAssetID: asset.id,
                       mappingID: mapping ?? entry.base.mappingID, workingGradeID: grade ?? UUID(),
                       acceptedGradeID: nil, acceptedFeedbackID: nil)
        }
        XCTAssertNil(entry.outdatedReason(clip: clip(grade: entry.base.baseGradeID), asset: asset))
        XCTAssertEqual(entry.outdatedReason(clip: clip(grade: UUID()), asset: asset),
                       "The saved grade changed after these edits.")
        XCTAssertNotNil(entry.outdatedReason(clip: clip(grade: entry.base.baseGradeID, mapping: UUID()), asset: asset))
        XCTAssertNotNil(entry.outdatedReason(clip: nil, asset: nil))
        let reindexed = AssetRecord(id: asset.id, sha256: asset.sha256, byteLength: 1, probeDigest: "", name: "Clip",
                                    profile: .rec709, width: 64, height: 36, orientation: 1, mediaKind: .video,
                                    frameIndexDigest: String(repeating: "d", count: 64), sourceRange: nil)
        XCTAssertNotNil(entry.outdatedReason(clip: clip(grade: entry.base.baseGradeID), asset: reindexed))
    }

    func testCorruptJournalIsSetAsideNotDeleted() throws {
        let folder = root.appending(path: DraftJournal.folderName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let damaged = Data("{\"schema_version\":\"1.0.0\",\"entries\":[".utf8)
        let name = UUID().uuidString.lowercased() + ".json"
        try damaged.write(to: folder.appending(path: name))
        let unsupported = UUID()
        try Data("{\"schema_version\":\"9.0.0\",\"session_id\":\"\(unsupported.uuidString)\",\"written_at\":\"\",\"entries\":[]}".utf8)
            .write(to: folder.appending(path: unsupported.uuidString.lowercased() + ".json"))

        let journal = try DraftJournal(root: root)
        let recovery = journal.recover()
        XCTAssertTrue(recovery.drafts.isEmpty)
        XCTAssertEqual(recovery.setAside.count, 2)
        XCTAssertEqual(recovery.unreadable, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: name).path))
        let moved = try XCTUnwrap(recovery.setAside.first { $0.lastPathComponent.hasPrefix(String(name.dropLast(5))) })
        XCTAssertEqual(moved.deletingLastPathComponent().lastPathComponent, "Unreadable")
        XCTAssertEqual(try Data(contentsOf: moved), damaged)
        // A later launch does not offer the set-aside files again.
        XCTAssertTrue(try DraftJournal(root: root).recover().setAside.isEmpty)
    }

    func testWriteFailureIsReportedAndEditingRecordsContinue() throws {
        let failures = Failures()
        let journal = try DraftJournal(root: root, interval: 0) { failures.add($0) }
        let folder = root.appending(path: DraftJournal.folderName)
        XCTAssertEqual(chmod(folder.path, 0o500), 0)
        journal.record([still()])
        journal.flush()
        XCTAssertEqual(failures.values.last, false)
        XCTAssertEqual(journal.writes, 0)
        XCTAssertEqual(journal.entries.count, 1)

        XCTAssertEqual(chmod(folder.path, 0o700), 0)
        journal.record([still(exposure: 1.5)])
        journal.flush()
        XCTAssertEqual(failures.values.last, true)
        XCTAssertEqual(journal.writes, 1)
        XCTAssertEqual(journal.entries.first?.still?.ops.exposureEV, 1.5)
    }

    func testResolveClearsRestoredAndDiscardedEntries() throws {
        var journal: DraftJournal? = try DraftJournal(root: root)
        journal?.record([still(), video()])
        journal?.flush()
        let session = try XCTUnwrap(journal?.sessionID)
        journal = nil
        let folder = root.appending(path: DraftJournal.folderName)
        let file = folder.appending(path: session.uuidString.lowercased() + ".json")

        let next = try DraftJournal(root: root)
        let recovered = next.recover().drafts
        XCTAssertEqual(recovered.count, 2)
        try next.resolve(recovered[0])
        let remaining = try CanonicalJSON.decode(JSONValue.self, from: Data(contentsOf: file))
        XCTAssertEqual(remaining["entries"]?.arrayValue?.count, 1)
        try next.resolve(recovered[1])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: session.uuidString.lowercased() + ".lock").path))
        XCTAssertTrue(try DraftJournal(root: root).recover().drafts.isEmpty)
    }

    func testDecideLaterLeavesDraftsForTheNextLaunch() throws {
        var journal: DraftJournal? = try DraftJournal(root: root)
        journal?.record([still()])
        journal?.close()
        journal = nil
        let next = try DraftJournal(root: root)
        XCTAssertEqual(next.recover().drafts.count, 1)
        // While this session holds the recovered journal, another opener cannot claim it.
        XCTAssertTrue(try DraftJournal(root: root).recover().drafts.isEmpty)
        next.releaseRecovered()
        XCTAssertEqual(try DraftJournal(root: root).recover().drafts.count, 1)
    }
}

private final class Failures: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Bool] = []
    var values: [Bool] { lock.withLock { results } }
    func add(_ error: Error?) { lock.withLock { results.append(error == nil) } }
}
