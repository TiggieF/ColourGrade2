import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeMasks

/// An unsaved adjustment and the saved state it was made against.
/// A draft is never a grade version, approval or theme evidence. Restoring one keeps it a draft.
public struct DraftJournalEntry: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case still, video, mask }

    /// The A2 session draft keys. The project revision is recorded for diagnosis only:
    /// saving another occurrence moves it, and a session draft survives that.
    public struct Base: Codable, Equatable, Sendable {
        public let projectID: UUID
        public let projectRevision: Int64
        public let clipID: UUID
        public let mappingID: UUID
        /// The working grade a still or video draft changes. Mask drawings do not change a grade.
        public let baseGradeID: UUID?
        public let frameIndexDigest: String?

        public init(projectID: UUID, projectRevision: Int64, clipID: UUID, mappingID: UUID,
                    baseGradeID: UUID?, frameIndexDigest: String?) {
            self.projectID = projectID
            self.projectRevision = projectRevision
            self.clipID = clipID
            self.mappingID = mappingID
            self.baseGradeID = baseGradeID
            self.frameIndexDigest = frameIndexDigest
        }

        enum CodingKeys: String, CodingKey {
            case projectID = "project_id", projectRevision = "project_revision", clipID = "clip_instance_id"
            case mappingID = "mapping_version_id", baseGradeID = "base_grade_version_id"
            case frameIndexDigest = "frame_index_digest"
        }
    }

    /// Whole-photo controls held while a slider is moving or before Save Grade.
    public struct Still: Codable, Equatable, Sendable {
        public let ops: OpsV1
        public let lutStrength: Double?

        public init(ops: OpsV1, lutStrength: Double?) {
            self.ops = ops
            self.lutStrength = lutStrength
        }

        enum CodingKeys: String, CodingKey { case ops, lutStrength = "lut_strength" }
    }

    /// Relative trims over an exact sample interval of one occurrence. Warmth, tint and contrast were added in N13;
    /// a journal written before them reads as zero, so an older draft still restores.
    public struct Video: Codable, Equatable, Sendable {
        public let scope: String
        public let firstFrame: Int
        public let endFrame: Int
        public let anchor: Int
        public let rangeStart: Int
        public let rangeStartWasSet: Bool
        public let rangeEnd: Int?
        public let exposureTrim: Double
        public let saturationTrim: Double
        public let warmthTrim: Double
        public let tintTrim: Double
        public let contrastTrim: Double

        public init(scope: String, frames: Range<Int>, anchor: Int, rangeStart: Int, rangeStartWasSet: Bool,
                    rangeEnd: Int?, exposureTrim: Double, saturationTrim: Double,
                    warmthTrim: Double = 0, tintTrim: Double = 0, contrastTrim: Double = 0) {
            self.scope = scope
            firstFrame = frames.lowerBound
            endFrame = frames.upperBound
            self.anchor = anchor
            self.rangeStart = rangeStart
            self.rangeStartWasSet = rangeStartWasSet
            self.rangeEnd = rangeEnd
            self.exposureTrim = exposureTrim
            self.saturationTrim = saturationTrim
            self.warmthTrim = warmthTrim
            self.tintTrim = tintTrim
            self.contrastTrim = contrastTrim
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            scope = try values.decode(String.self, forKey: .scope)
            firstFrame = try values.decode(Int.self, forKey: .firstFrame)
            endFrame = try values.decode(Int.self, forKey: .endFrame)
            anchor = try values.decode(Int.self, forKey: .anchor)
            rangeStart = try values.decode(Int.self, forKey: .rangeStart)
            rangeStartWasSet = try values.decode(Bool.self, forKey: .rangeStartWasSet)
            rangeEnd = try values.decodeIfPresent(Int.self, forKey: .rangeEnd)
            exposureTrim = try values.decode(Double.self, forKey: .exposureTrim)
            saturationTrim = try values.decode(Double.self, forKey: .saturationTrim)
            warmthTrim = try values.decodeIfPresent(Double.self, forKey: .warmthTrim) ?? 0
            tintTrim = try values.decodeIfPresent(Double.self, forKey: .tintTrim) ?? 0
            contrastTrim = try values.decodeIfPresent(Double.self, forKey: .contrastTrim) ?? 0
        }

        public var frames: Range<Int> { firstFrame..<max(firstFrame, endFrame) }

        enum CodingKeys: String, CodingKey {
            case scope, firstFrame = "first_frame", endFrame = "end_frame", anchor, rangeStart = "range_start"
            case rangeStartWasSet = "range_start_was_set", rangeEnd = "range_end"
            case exposureTrim = "exposure_trim", saturationTrim = "saturation_trim"
            case warmthTrim = "warmth_trim", tintTrim = "tint_trim", contrastTrim = "contrast_trim"
        }
    }

    /// An unfinished manual mask drawing on one presentation sample.
    public struct Mask: Codable, Equatable, Sendable {
        public struct Shape: Codable, Equatable, Sendable {
            public let kind: String
            public let subtract: Bool
            public let points: [[Double]]
            public let radius: Double?
        }

        public let sourceAssetID: UUID
        public let sourceDigest: String
        public let orientation: Int
        public let orientedWidth: Int
        public let orientedHeight: Int
        public let sampleIndex: Int
        public let pts: RationalTime
        public let shapes: [Shape]
        public let openVertices: [[Double]]
        public let viewport: [Double]?
        public let featherRadius: Double
        public let name: String
        public let correctionRegionID: UUID?
        public let correctionManifestDigest: String?

        public init(frame: ManualMaskFrame, edits: [ManualMaskEdit], vertices: [MaskPoint], viewport: MaskViewRect?,
                    featherRadius: Double, name: String, correction: ManualMaskCorrection?) {
            sourceAssetID = frame.sourceAssetID
            sourceDigest = frame.sourceMediaDigest
            orientation = frame.orientation
            orientedWidth = frame.orientedWidth
            orientedHeight = frame.orientedHeight
            sampleIndex = frame.sampleIndex
            pts = frame.pts
            shapes = edits.map { edit in
                let subtract = edit.operation == .subtract
                switch edit.shape {
                case let .box(from, to): return Shape(kind: "box", subtract: subtract, points: [[from.x, from.y], [to.x, to.y]], radius: nil)
                case let .brush(points, radius): return Shape(kind: "brush", subtract: subtract, points: points.map { [$0.x, $0.y] }, radius: radius)
                case let .polygon(vertices): return Shape(kind: "polygon", subtract: subtract, points: vertices.map { [$0.x, $0.y] }, radius: nil)
                }
            }
            openVertices = vertices.map { [$0.x, $0.y] }
            self.viewport = viewport.map { [$0.x, $0.y, $0.width, $0.height] }
            self.featherRadius = featherRadius
            self.name = name
            correctionRegionID = correction?.regionID
            correctionManifestDigest = correction?.priorManifestDigest
        }

        public func frame(_ base: Base) -> ManualMaskFrame? {
            guard let frameIndexDigest = base.frameIndexDigest else { return nil }
            return ManualMaskFrame(clipID: base.clipID, mappingID: base.mappingID, sourceAssetID: sourceAssetID,
                                   sourceMediaDigest: sourceDigest, frameIndexDigest: frameIndexDigest,
                                   orientation: orientation, orientedWidth: orientedWidth, orientedHeight: orientedHeight,
                                   sampleIndex: sampleIndex, pts: pts)
        }

        public func edits() throws -> [ManualMaskEdit] {
            try shapes.map { shape in
                let points = try shape.points.map(Self.point)
                let operation: ManualMaskOperation = shape.subtract ? .subtract : .add
                switch (shape.kind, shape.radius) {
                case ("box", nil) where points.count == 2:
                    return ManualMaskEdit(operation: operation, shape: .box(from: points[0], to: points[1]))
                case let ("brush", radius?) where !points.isEmpty:
                    return ManualMaskEdit(operation: operation, shape: .brush(points: points, radius: radius))
                case ("polygon", nil) where points.count >= 3:
                    return ManualMaskEdit(operation: operation, shape: .polygon(vertices: points))
                default: throw PersistenceError.corrupt("The saved mask drawing has an unknown shape")
                }
            }
        }

        public func vertices() throws -> [MaskPoint] { try openVertices.map(Self.point) }

        public func maskViewport() throws -> MaskViewRect? {
            guard let viewport else { return nil }
            guard viewport.count == 4, viewport.allSatisfy(\.isFinite) else {
                throw PersistenceError.corrupt("The saved mask drawing has an invalid view")
            }
            return MaskViewRect(x: viewport[0], y: viewport[1], width: viewport[2], height: viewport[3])
        }

        public var correction: ManualMaskCorrection? {
            guard let correctionRegionID, let correctionManifestDigest else { return nil }
            return ManualMaskCorrection(regionID: correctionRegionID, priorManifestDigest: correctionManifestDigest)
        }

        private static func point(_ pair: [Double]) throws -> MaskPoint {
            guard pair.count == 2, pair.allSatisfy(\.isFinite) else {
                throw PersistenceError.corrupt("The saved mask drawing has an invalid point")
            }
            return MaskPoint(x: pair[0], y: pair[1])
        }

        enum CodingKeys: String, CodingKey {
            case sourceAssetID = "source_asset_id", sourceDigest = "source_sha256", orientation
            case orientedWidth = "oriented_width", orientedHeight = "oriented_height", sampleIndex = "sample_index", pts
            case shapes, openVertices = "open_vertices", viewport, featherRadius = "feather_radius", name
            case correctionRegionID = "correction_region_id", correctionManifestDigest = "correction_manifest_sha256"
        }
    }

    public let kind: Kind
    public let base: Base
    /// When this draft last changed, RFC3339 UTC. The journal sets it.
    public internal(set) var savedAt: String
    public let still: Still?
    public let video: Video?
    public let mask: Mask?

    public static func still(_ base: Base, _ values: Still) -> Self {
        Self(kind: .still, base: base, savedAt: "", still: values, video: nil, mask: nil)
    }

    public static func video(_ base: Base, _ values: Video) -> Self {
        Self(kind: .video, base: base, savedAt: "", still: nil, video: values, mask: nil)
    }

    public static func mask(_ base: Base, _ values: Mask) -> Self {
        Self(kind: .mask, base: base, savedAt: "", still: nil, video: nil, mask: values)
    }

    /// One entry per still, video occurrence or drawn sample.
    public var key: String { "\(kind.rawValue)/\(base.clipID.uuidString)/\(mask?.sampleIndex ?? 0)" }

    public func sameDraft(as other: Self) -> Bool {
        var stamped = self
        stamped.savedAt = other.savedAt
        return stamped == other
    }

    /// Nil while the saved state matches the draft's base. Otherwise a plain reason it cannot be applied.
    public func outdatedReason(clip: ClipRecord?, asset: AssetRecord?) -> String? {
        guard let clip, clip.projectID == base.projectID, let asset, asset.id == clip.sourceAssetID else {
            return "The photo or video is no longer in this project."
        }
        if clip.mappingID != base.mappingID { return "The clip’s timing changed after these edits." }
        if kind != .mask, clip.workingGradeID != base.baseGradeID { return "The saved grade changed after these edits." }
        if asset.frameIndexDigest != base.frameIndexDigest { return "The video’s frame index changed after these edits." }
        if let mask, mask.sourceAssetID != asset.id || mask.sourceDigest != asset.sha256 {
            return "The source changed after this drawing."
        }
        return nil
    }

    var isWellFormed: Bool {
        switch kind {
        case .still: return still != nil && video == nil && mask == nil && base.baseGradeID != nil
        case .video:
            guard let video, still == nil, mask == nil, base.baseGradeID != nil, base.frameIndexDigest != nil else { return false }
            return video.firstFrame >= 0 && video.endFrame > video.firstFrame && video.exposureTrim.isFinite
                && video.saturationTrim.isFinite && video.warmthTrim.isFinite && video.tintTrim.isFinite
                && video.contrastTrim.isFinite
        case .mask: return mask != nil && still == nil && video == nil && base.frameIndexDigest != nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case kind, base, savedAt = "saved_at", still, video, mask
    }
}

public enum DraftJournalError: Error, LocalizedError, Equatable {
    case diskFull
    case unwritable(String)

    public var errorDescription: String? {
        switch self {
        case .diskFull: "There is insufficient disk space."
        case let .unwritable(reason): reason
        }
    }
}

/// Keeps unsaved drafts in the library so they survive a crash, forced quit or power loss.
/// Each running session owns one file and holds its lock. The kernel drops the lock when the process ends,
/// so a file whose lock is free was left by a session that ended. Writes are atomic and throttled.
public final class DraftJournal: @unchecked Sendable {
    public struct Recovered: Identifiable, Equatable, Sendable {
        public let sessionID: UUID
        public let entry: DraftJournalEntry
        public var id: String { sessionID.uuidString + "/" + entry.key }
    }

    public struct Recovery: Sendable {
        public let drafts: [Recovered]
        /// Damaged journals moved to `Drafts/Unreadable`. They are never deleted.
        public let setAside: [URL]
        /// Journals that could be neither read nor moved. They are left in place.
        public let unreadable: Int
    }

    public static let folderName = "Drafts"
    public static let schemaVersion = "1.0.0"
    private static let byteLimit: Int64 = 4 << 20

    public let sessionID: UUID
    public let folder: URL
    private let interval: TimeInterval
    private let report: @Sendable (Error?) -> Void
    private let queue = DispatchQueue(label: "ThemeGrade.DraftJournal")
    private let lock: Int32
    // Confined to the queue.
    private var pending: [DraftJournalEntry]?
    private var written: [DraftJournalEntry] = []
    private var lastWrite: DispatchTime?
    private var scheduled: DispatchWorkItem?
    private var recovered: [UUID: (lock: Int32, entries: [DraftJournalEntry])] = [:]
    private var writeCount = 0
    private var closed = false

    /// `report` receives nil after each successful write and the error after each failed one.
    public init(root: URL, interval: TimeInterval = 2, sessionID: UUID = UUID(),
                report: @escaping @Sendable (Error?) -> Void = { _ in }) throws {
        guard root.isFileURL else { throw PersistenceError.invalid("Library must be a local directory") }
        folder = root.appending(path: Self.folderName, directoryHint: .isDirectory)
        self.sessionID = sessionID
        self.interval = interval
        self.report = report
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { throw DraftJournalError.unwritable("The draft folder could not be created.") }
        guard let owned = try Self.claim(folder, sessionID) else {
            throw PersistenceError.conflict("This draft journal session is already open")
        }
        lock = owned
    }

    deinit {
        // Like process death: files stay for the next launch to offer.
        Darwin.close(lock)
        recovered.values.forEach { Darwin.close($0.lock) }
    }

    public var writes: Int { queue.sync { writeCount } }
    public var entries: [DraftJournalEntry] { queue.sync { pending ?? written } }

    /// Records the complete set of this session's drafts. A removed draft is cleared at once.
    /// Other changes are written at most once per interval.
    public func record(_ entries: [DraftJournalEntry]) {
        let now = ProjectCoordinator.timestamp()
        queue.async { [self] in
            guard !closed else { return }
            let known = pending ?? written
            let next = entries.map { entry in
                var entry = entry
                entry.savedAt = known.first { $0.key == entry.key && $0.sameDraft(as: entry) }?.savedAt ?? now
                return entry
            }
            guard next != known else { return }
            pending = next
            if Set(written.map(\.key)).isSubset(of: next.map(\.key)) { schedule() } else { flushPending() }
        }
    }

    /// Writes any pending change now.
    public func flush() { queue.sync { flushPending() } }

    /// Writes pending changes and releases the session. The journal stays only if it holds drafts.
    public func close() {
        queue.sync {
            guard !closed else { return }
            flushPending()
            closed = true
            if pending == nil && written.isEmpty { unlink(path(Self.lockName(sessionID))) }
            for (_, owned) in recovered { Darwin.close(owned.lock) }
            recovered = [:]
        }
    }

    /// Claims journals left by sessions that ended. A damaged journal is set aside, never deleted.
    public func recover() -> Recovery {
        queue.sync {
            var drafts: [Recovered] = []
            var setAside: [URL] = []
            var unreadable = 0
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            for name in names where name.hasSuffix(".json") {
                guard let session = UUID(uuidString: String(name.dropLast(5))), session != sessionID,
                      recovered[session] == nil, let owned = try? Self.claim(folder, session) else { continue }
                do {
                    let entries = try read(session)
                    if entries.isEmpty {
                        unlink(path(name))
                        unlink(path(Self.lockName(session)))
                        Darwin.close(owned)
                    } else {
                        recovered[session] = (owned, entries)
                        drafts += entries.map { Recovered(sessionID: session, entry: $0) }
                    }
                } catch {
                    if let moved = moveAside(name) {
                        setAside.append(moved)
                        unlink(path(Self.lockName(session)))
                    } else {
                        unreadable += 1
                    }
                    Darwin.close(owned)
                }
            }
            // Remove locks left by sessions that ended without drafts.
            for name in names where name.hasSuffix(".lock") {
                guard let session = UUID(uuidString: String(name.dropLast(5))), session != sessionID,
                      recovered[session] == nil, !names.contains(Self.journalName(session)),
                      let owned = try? Self.claim(folder, session) else { continue }
                unlink(path(name))
                Darwin.close(owned)
            }
            return Recovery(drafts: drafts, setAside: setAside, unreadable: unreadable)
        }
    }

    /// Clears a recovered draft after Restore or Discard. The journal goes when it is empty.
    public func resolve(_ draft: Recovered) throws {
        try queue.sync {
            guard let owned = recovered[draft.sessionID] else { return }
            let remaining = owned.entries.filter { $0.key != draft.entry.key }
            if remaining.isEmpty {
                try remove(Self.journalName(draft.sessionID))
                unlink(path(Self.lockName(draft.sessionID)))
                Darwin.close(owned.lock)
                recovered[draft.sessionID] = nil
            } else {
                try write(remaining, session: draft.sessionID)
                recovered[draft.sessionID] = (owned.lock, remaining)
            }
        }
    }

    /// Leaves recovered journals in place for the next launch.
    public func releaseRecovered() {
        queue.sync {
            for (_, owned) in recovered { Darwin.close(owned.lock) }
            recovered = [:]
        }
    }

    private func schedule() {
        guard scheduled == nil else { return }
        let due = lastWrite.map { $0 + interval } ?? .now()
        // A released journal behaves like a session that ended: its pending change is not written.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            scheduled = nil
            flushPending()
        }
        scheduled = work
        queue.asyncAfter(deadline: max(due, .now()), execute: work)
    }

    private func flushPending() {
        scheduled?.cancel()
        scheduled = nil
        guard !closed, let entries = pending else { return }
        lastWrite = .now()
        do {
            if entries.isEmpty { try remove(Self.journalName(sessionID)) }
            else { try write(entries, session: sessionID) }
            written = entries
            pending = nil
            writeCount += 1
            report(nil)
        } catch {
            // The newest state stays pending for the next change or flush. Editing continues.
            report(error)
        }
    }

    private func path(_ name: String) -> String { folder.appending(path: name).path }

    /// A fresh descriptor notices a replaced folder. The caller closes it.
    private func openFolder() -> Int32 { open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }

    private func read(_ session: UUID) throws -> [DraftJournalEntry] {
        let folderFD = try ContentStore.openAuthorizedDirectory(folder)
        defer { Darwin.close(folderFD) }
        let data = try ContentStore.readAuthorizedFile(directory: folderFD, relativePath: Self.journalName(session),
                                                       limit: Self.byteLimit)
        let file = try CanonicalJSON.decode(JournalFile.self, from: data)
        guard file.schemaVersion == Self.schemaVersion, file.sessionID == session,
              file.entries.allSatisfy(\.isWellFormed),
              Set(file.entries.map(\.key)).count == file.entries.count else {
            throw PersistenceError.corrupt("The draft journal is not a supported version")
        }
        return file.entries
    }

    private func write(_ entries: [DraftJournalEntry], session: UUID) throws {
        let data = try CanonicalJSON.encode(JournalFile(schemaVersion: Self.schemaVersion, sessionID: session,
                                                        writtenAt: ProjectCoordinator.timestamp(), entries: entries))
        let folderFD = openFolder()
        guard folderFD >= 0 else { throw Self.failure("The draft folder is unavailable.") }
        defer { Darwin.close(folderFD) }
        let name = Self.journalName(session)
        let staged = ".\(name).\(UUID().uuidString.lowercased()).tmp"
        let fd = openat(folderFD, staged, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.failure("The draft journal could not be created.") }
        var published = false
        defer {
            Darwin.close(fd)
            if !published { unlinkat(folderFD, staged, 0) }
        }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress?.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Self.failure("The draft journal could not be written.") }
                offset += count
            }
        }
        guard fsync(fd) == 0 else { throw Self.failure("The draft journal could not be flushed.") }
        guard renameat(folderFD, staged, folderFD, name) == 0 else {
            throw Self.failure("The draft journal could not be replaced.")
        }
        published = true
        guard fsync(folderFD) == 0 else { throw Self.failure("The draft folder could not be flushed.") }
    }

    private func remove(_ name: String) throws {
        let folderFD = openFolder()
        guard folderFD >= 0 else { throw Self.failure("The draft folder is unavailable.") }
        defer { Darwin.close(folderFD) }
        guard unlinkat(folderFD, name, 0) == 0 || errno == ENOENT else {
            throw Self.failure("The draft journal could not be cleared.")
        }
        guard fsync(folderFD) == 0 else { throw Self.failure("The draft folder could not be flushed.") }
    }

    private func moveAside(_ name: String) -> URL? {
        let aside = folder.appending(path: "Unreadable", directoryHint: .isDirectory)
        guard (try? FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        let stamp = ProjectCoordinator.timestamp().replacingOccurrences(of: ":", with: "-")
        let target = aside.appending(path: "\(name.dropLast(5))-\(stamp).json")
        guard rename(path(name), target.path) == 0 else { return nil }
        return target
    }

    private static func journalName(_ session: UUID) -> String { session.uuidString.lowercased() + ".json" }
    private static func lockName(_ session: UUID) -> String { session.uuidString.lowercased() + ".lock" }

    /// Returns nil while another live session holds the lock.
    private static func claim(_ folder: URL, _ session: UUID) throws -> Int32? {
        let fd = open(folder.appending(path: lockName(session)).path,
                      O_RDONLY | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw failure("The draft journal lock could not be opened.") }
        var facts = stat()
        guard fstat(fd, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG, facts.st_nlink == 1 else {
            Darwin.close(fd)
            throw DraftJournalError.unwritable("The draft journal lock is not a private regular file.")
        }
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let error = errno
            if error == EINTR { continue }
            Darwin.close(fd)
            if error == EWOULDBLOCK { return nil }
            throw DraftJournalError.unwritable("The draft journal lock is unavailable.")
        }
        return fd
    }

    private static func failure(_ reason: String) -> DraftJournalError {
        errno == ENOSPC || errno == EDQUOT ? .diskFull : .unwritable(reason)
    }

    private struct JournalFile: Codable {
        let schemaVersion: String
        let sessionID: UUID
        let writtenAt: String
        let entries: [DraftJournalEntry]

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version", sessionID = "session_id", writtenAt = "written_at", entries
        }
    }
}
