import Darwin
import Foundation
import ThemeGradeContracts

/// A private same-volume staging directory for one editor-export attempt.
public struct FCPXMLReturnBundleStage: Sendable {
    public let directory: URL
    public let destination: URL
    public let mediaDirectory: URL

    public init(destination: URL) throws {
        guard destination.isFileURL, destination.pathExtension.lowercased() == "fcpxmld" else {
            throw diagnostic(.input, "Choose a local .fcpxmld export bundle.")
        }
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let target = parent.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        let parentFD = try Self.openDirectory(parent)
        defer { close(parentFD) }
        try Self.requireUnused(target.lastPathComponent, in: parentFD)
        let stageName = ".themegrade-\(UUID().uuidString).fcpxmld"
        guard mkdirat(parentFD, stageName, 0o700) == 0 else {
            throw diagnostic(.input, "Could not reserve a private editor export directory.")
        }
        let stage = parent.appendingPathComponent(stageName, isDirectory: true)
        do {
            let media = stage.appendingPathComponent("Media", isDirectory: true)
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            self.directory = stage
            self.destination = target
            self.mediaDirectory = media
        } catch {
            _ = unlinkat(parentFD, stageName, AT_REMOVEDIR)
            throw error
        }
    }

    public func prepare(_ plan: FCPXMLReturnPlan, replacements: [FCPXMLRenderedReplacement],
                        authorizedMediaRoots: [URL], validatingWith dtd: FCPXMLDTD) async throws -> FCPXMLPreparedReturnBundle {
        let returned = try await FCPXMLReturnWriter.build(plan, replacements: replacements,
            authorizedMediaRoots: authorizedMediaRoots, bundleDirectory: directory, validatingWith: dtd)
        try Task.checkCancellation()
        let expectedNames = Set(replacements.map(\.mediaURL.lastPathComponent))
        let actualNames = Set(try FileManager.default.contentsOfDirectory(atPath: mediaDirectory.path))
        guard expectedNames.count == replacements.count, expectedNames == actualNames,
              replacements.allSatisfy({ $0.mediaURL.deletingLastPathComponent().standardizedFileURL.path == mediaDirectory.path }) else {
            throw diagnostic(.input, "The staged Media directory must contain exactly one verified file per occurrence.")
        }
        try returned.xml.write(to: directory.appendingPathComponent("Info.fcpxml"), options: .withoutOverwriting)
        let manifest = try CanonicalJSON.encode(returned.manifest)
        try manifest.write(to: directory.appendingPathComponent("ThemeGrade-Manifest.json"), options: .withoutOverwriting)
        try Data(returned.handoffReport.utf8).write(to: directory.appendingPathComponent("ThemeGrade-Handoff.txt"),
                                                   options: .withoutOverwriting)
        for artifact in replacements.map(\.mediaURL) + ["Info.fcpxml", "ThemeGrade-Manifest.json", "ThemeGrade-Handoff.txt"].map({
            directory.appendingPathComponent($0)
        }) {
            try Self.flushFile(artifact)
        }
        try Self.flushDirectory(mediaDirectory)
        try Self.flushDirectory(directory)
        return FCPXMLPreparedReturnBundle(destination: destination, manifest: manifest, stage: self)
    }

    public func discard() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    fileprivate func publish() throws {
        let parentFD = try Self.openDirectory(destination.deletingLastPathComponent())
        defer { close(parentFD) }
        let stagedFD = openat(parentFD, directory.lastPathComponent, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard stagedFD >= 0 else { throw diagnostic(.input, "The prepared editor export directory is unavailable.") }
        defer { close(stagedFD) }
        try Self.requireUnused(destination.lastPathComponent, in: parentFD)
        guard renameatx_np(parentFD, directory.lastPathComponent, parentFD, destination.lastPathComponent,
                          UInt32(RENAME_EXCL)) == 0 else {
            throw diagnostic(.input, "Could not publish the complete editor export at the chosen destination.")
        }
        _ = fsync(parentFD)
    }

    private static func requireUnused(_ name: String, in directoryFD: Int32) throws {
        var info = stat()
        guard fstatat(directoryFD, name, &info, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
            throw diagnostic(.input, "Choose an unused name for the editor export bundle.")
        }
    }

    private static func openDirectory(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw diagnostic(.input, "Could not open the editor export directory.") }
        return fd
    }

    private static func flushDirectory(_ url: URL) throws {
        let fd = try openDirectory(url)
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw diagnostic(.input, "Could not flush the editor export directory.") }
    }

    private static func flushFile(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw diagnostic(.input, "Could not open a staged editor export file.") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), fsync(fd) == 0 else {
            throw diagnostic(.input, "Could not flush a staged editor export file.")
        }
    }
}

public struct FCPXMLPreparedReturnBundle: Sendable {
    public let destination: URL
    public let manifest: Data
    fileprivate let stage: FCPXMLReturnBundleStage

    public var stagedDirectory: URL { stage.directory }

    public func publish() throws {
        try Task.checkCancellation()
        try stage.publish()
    }
}
