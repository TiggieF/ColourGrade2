import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

/// What the library takes up, and keeping it small (N23).
extension Studio {
    /// Runs slow library work away from the window. Other library calls wait their turn.
    func inBackground<T: Sendable>(_ priority: TaskPriority = .userInitiated,
                                   _ work: @escaping @Sendable (SourceLibrary) throws -> T) async throws -> T {
        guard let coordinator else { throw PersistenceError.missing("Library") }
        let library = SourceLibrary(coordinator)
        let task = Task.detached(priority: priority) { try work(library) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    // MARK: Deleting for good

    /// Stored files that only something unsaved in the window uses. Deleting for good leaves them alone.
    var filesInUse: Set<String> {
        let recipes = [draft, recipe, liveStyle?.recipe, liveStyle?.base, liveLook?.base, liveLook?.start, liveMatch?.base].compactMap { $0 }
        var found = Set([copiedGrade?.lut?.sha256, liveLook?.lut.sha256, liveStyle?.lut.sha256].compactMap { $0 })
        for recipe in recipes {
            guard let data = try? CanonicalJSON.encode(recipe) else { continue }
            found.formUnion(String(decoding: data, as: UTF8.self).matches(of: /[0-9a-f]{64}/).map { String($0.output) })
        }
        return found
    }

    /// What deleting for good would free, or nil when that can't be worked out now.
    func spaceToFree(_ selection: PurgeSelection) async -> Int64? {
        guard !isEmptying else { return nil }
        let keeping = filesInUse
        return try? await inBackground { try $0.coordinator.purgeEstimate(selection, keeping: keeping).freedBytes }
    }

    /// Deletes removed things for good. Original photos and videos are never touched.
    @discardableResult
    func empty(_ selection: PurgeSelection) -> Task<Void, Never>? {
        guard coordinator != nil, !isEmptying else { return nil }
        isEmptying = true
        recentRemoval = nil
        let keeping = filesInUse
        return Task {
            defer { isEmptying = false }
            do {
                let result = try await inBackground { try $0.coordinator.purge(selection, keeping: keeping) }
                reloadAfterEmptying()
                status = "Deleted for good. This freed \(result.freedBytes.formatted(.byteCount(style: .file)))."
            } catch {
                refreshLibrary()
                self.error = error.localizedDescription
            }
        }
    }

    private func reloadAfterEmptying() {
        perform { state in
            if project != nil {
                let reference = project?.activeReferenceSelectionID
                try refreshMedia()
                if project?.activeReferenceSelectionID != reference { try? restoreReference() }
                if let clip {
                    versions = try state.grades(clipID: clip.id)
                    triedVersionIDs = try state.neverCurrentCandidates(clipID: clip.id)
                }
                refreshExamples()
            }
            refreshLibrary()
        }
    }

    // MARK: Tidying up

    private enum Chore {
        static let emptied = "lastEmptiedRecentlyDeleted", strays = "lastClearedStrayFiles"
        static let day: TimeInterval = 86_400
    }

    /// What ThemeGrade does by itself: once a day it deletes what was removed more than 30 days ago, and once a week it
    /// clears leftovers and makes a backup. It waits while something is being imported, graded or exported.
    func tidyLibrary(now: Date = Date(), defaults: UserDefaults = .standard) async {
        func due(_ key: String, after days: Double) -> Bool {
            let last = defaults.object(forKey: key + " " + root.path) as? Date
            return last.map { abs(now.timeIntervalSince($0)) >= days * Chore.day } ?? true
        }
        func done(_ key: String) { defaults.set(now, forKey: key + " " + root.path) }
        var idle: Bool { !isEmptying && !isBusy && nativeExport == nil && !isImporting && !Task.isCancelled }

        if idle, due(Chore.emptied, after: 1) {
            let limit = now.addingTimeInterval(-Double(RemovedItem.daysKept) * Chore.day), keeping = filesInUse
            if let result = try? await inBackground(.utility, { try $0.coordinator.purge(.removed(before: limit), keeping: keeping) }) {
                done(Chore.emptied)
                if !result.deleted.isEmpty || !result.partlyKept.isEmpty {
                    recentRemoval = nil
                    reloadAfterEmptying()
                }
            }
        }
        if idle, due(Chore.strays, after: 7) {
            let root = root
            let cleared: Void? = try? await inBackground(.utility) {
                try $0.coordinator.removeStrayFiles()
                try CameraDevelopment.removeUnused(in: root, state: $0.coordinator, before: now.addingTimeInterval(-Chore.day))
            }
            if cleared != nil { done(Chore.strays) }
        }
        if idle, defaults.object(forKey: Preference.weeklyBackups) as? Bool ?? true, !projects.isEmpty || !styles.isEmpty {
            let newest = LibraryCopy.all(for: root).first { $0.kind == .weekly }?.date
            if newest.map({ abs(now.timeIntervalSince($0)) >= 7 * Chore.day }) ?? true { await backUpWeekly(now: now) }
        }
    }

    // MARK: Originals

    /// Looks for moved or renamed originals in a folder and links them.
    func findOriginals(in folder: URL) {
        guard !findingOriginals else { return }
        findingOriginals = true
        status = "Looking for originals in “\(folder.lastPathComponent)”…"
        Task {
            defer { findingOriginals = false }
            do {
                let result = try await inBackground { try $0.coordinator.findOriginals(in: folder) }
                status = Self.describe(result)
                if !result.found.isEmpty {
                    originalsFound += 1
                    if project != nil { try refreshProject(choose: clip?.id) }
                }
            } catch {
                status = "Couldn’t look through “\(folder.lastPathComponent)”."
                self.error = error.localizedDescription
            }
        }
    }

    nonisolated static func describe(_ result: OriginalSearch) -> String {
        if result.found.isEmpty && result.missing.isEmpty { return "No originals are missing." }
        var parts: [String] = []
        if !result.found.isEmpty { parts.append(result.found.count == 1 ? "Found “\(result.found[0])”." : "Found \(result.found.count) originals.") }
        if !result.missing.isEmpty {
            let names = result.missing.prefix(3).map { "“\($0)”" }.formatted(.list(type: .and))
            let more = result.missing.count > 3 ? " and \(result.missing.count - 3) more" : ""
            parts.append("\(names)\(more) \(result.missing.count == 1 ? "isn’t" : "aren’t") in that folder.")
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - Backups

/// A copy of the library in the backups folder beside it.
struct LibraryCopy: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable {
        case weekly = "Weekly"
        case byHand = "Backup"
        /// The library that a restored backup took the place of.
        case replaced = "Before Restoring"
    }

    let url: URL
    let kind: Kind
    let date: Date
    var id: URL { url }

    static func folder(for library: URL) -> URL {
        library.deletingLastPathComponent().appending(path: library.lastPathComponent + " Backups", directoryHint: .isDirectory)
    }

    private static func stamp() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }

    static func url(_ kind: Kind, for library: URL, at date: Date) -> URL {
        folder(for: library).appending(path: "\(kind.rawValue) \(stamp().string(from: date))", directoryHint: .isDirectory)
    }

    /// A name that isn't taken yet, also for two copies in the same second.
    static func unusedURL(_ kind: Kind, for library: URL, at date: Date) -> URL {
        var date = date
        while FileManager.default.fileExists(atPath: url(kind, for: library, at: date).path) { date.addTimeInterval(1) }
        return url(kind, for: library, at: date)
    }

    /// The copies beside a library, newest first.
    static func all(for library: URL) -> [LibraryCopy] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder(for: library), includingPropertiesForKeys: nil)) ?? []
        return found.compactMap { url in
            for kind in Kind.allCases where url.lastPathComponent.hasPrefix(kind.rawValue + " ") {
                guard let date = stamp().date(from: String(url.lastPathComponent.dropFirst(kind.rawValue.count + 1))) else { continue }
                return LibraryCopy(url: url, kind: kind, date: date)
            }
            return nil
        }.sorted { $0.date > $1.date }
    }
}

extension Studio {
    static let weeklyBackupsKept = 3

    fileprivate func backUpWeekly(now: Date) async {
        do {
            try await makeBackup(.weekly, now: now)
            backupIssue = nil
        } catch is CancellationError {
        } catch {
            backupIssue = "The weekly backup couldn’t be made. \(error.localizedDescription)"
        }
        for old in LibraryCopy.all(for: root).filter({ $0.kind == .weekly }).dropFirst(Self.weeklyBackupsKept) {
            try? FileManager.default.removeItem(at: old.url)
        }
    }

    func makeBackup(_ kind: LibraryCopy.Kind, now: Date = Date()) async throws {
        let target = LibraryCopy.unusedURL(kind, for: root, at: now)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await inBackground(kind == .weekly ? .utility : .userInitiated) { try $0.coordinator.makeBackup(to: target) }
    }

    /// Checks a backup and puts it beside the library. It takes the library's place the next time ThemeGrade opens.
    func prepareRestoring(_ backup: URL) async throws {
        let root = root
        try await Task.detached(priority: .userInitiated) { try ProjectCoordinator.prepareRestoring(backup, to: root) }.value
        restoreWaits = true
    }

    func cancelRestoring() {
        do {
            try ProjectCoordinator.cancelRestoring(to: root)
            restoreWaits = false
            status = "Your library stays as it is."
        } catch { self.error = error.localizedDescription }
    }

    /// Puts a waiting backup in the library's place. Nil when none was waiting.
    nonisolated static func finishRestoring(_ root: URL) throws -> String? {
        let aside = LibraryCopy.unusedURL(.replaced, for: root, at: Date())
        return try ProjectCoordinator.finishRestoring(root, aside: aside)
            ? "Your library is as it was in the backup. The one it replaced is in Settings → Storage." : nil
    }
}

// MARK: - Free space

enum DiskSpace {
    /// The space left on the disk that holds a file or folder, including what macOS can clear by itself.
    static func free(at url: URL) -> Int64? {
        var place = url
        while !FileManager.default.fileExists(atPath: place.path), place.path != "/" { place.deleteLastPathComponent() }
        let values = try? place.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // Disks other than the Mac's own report 0 for the first.
        return [values?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(values?.volumeAvailableCapacity ?? 0)].max().flatMap { $0 > 0 ? $0 : nil }
    }

    /// Why something that needs this much space shouldn't be started, or nil.
    static func issue(needed: Int64, at url: URL, free: (URL) -> Int64? = free) -> String? {
        guard let left = free(url), left < needed else { return nil }
        return "This needs about \(needed.formatted(.byteCount(style: .file))), and the disk has \(left.formatted(.byteCount(style: .file))) free. Choose another disk, or free some space first."
    }

    /// About the size of one exported photo.
    static func photo(_ format: StillExportPreset, width: Int, height: Int) -> Int64 {
        Int64(Double(width) * Double(height) * (format == .png ? 4 : 0.5))
    }
}
