#if THEMEGRADE_VERIFICATION
import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum StillExportSafetyVerification {
    static func run() -> Never {
        Task {
            do {
                let arguments = ProcessInfo.processInfo.arguments
                let files = FileManager.default
                guard arguments.count == 3 else {
                    throw ContractError.invalid("Supply an existing empty evidence directory.")
                }
                let root = URL(filePath: arguments[2]).standardizedFileURL.resolvingSymlinksInPath()
                guard try files.contentsOfDirectory(atPath: root.path).isEmpty else {
                    throw ContractError.invalid("Supply an existing empty evidence directory.")
                }
                for (label, mode) in [("0444", 0o444), ("0644", 0o644)] {
                    try await verify(root: root.appending(path: label), mode: mode)
                }
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Still export safety verification failed: \(error.localizedDescription)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Still export safety verification run loop exited.")
    }

    private static func verify(root: URL, mode: Int) async throws {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let library = root.appending(path: "Library")
        let media = root.appending(path: "Media")
        try files.createDirectory(at: media, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])

        let original = media.appending(path: "original.png")
        let sourcePixels: [Float] = [
            0.25, 0.40, 0.50, 1,   0.10, 0.55, 0.20, 1,
            0.30, 0.15, 0.45, 1,   0.00, 0.35, 0.60, 1
        ]
        let sourceBytes = try StillMedia.encode(sourcePixels, width: 2, height: 2, preset: .png)
        try sourceBytes.write(to: original, options: .withoutOverwriting)
        try files.setAttributes([.posixPermissions: mode], ofItemAtPath: original.path)
        let sourceHash = ContentDigest.sha256(sourceBytes)
        let hardLink = media.appending(path: "hard-link.png")
        let symbolicLink = media.appending(path: "symbolic-link.png")
        try files.linkItem(at: original, to: hardLink)
        try files.createSymbolicLink(atPath: symbolicLink.path, withDestinationPath: original.lastPathComponent)
        let identity = try FileIdentity(original)
        let symlinkIdentity = try FileIdentity(symbolicLink, follow: false)
        let initialNames = Set(try files.contentsOfDirectory(atPath: media.path))
        guard identity.mode & 0o777 == mode, try FileIdentity(hardLink) == identity,
              try FileIdentity(symbolicLink) == identity, symlinkIdentity.mode & S_IFMT == S_IFLNK else {
            throw ContractError.invalid("The source fixture lacks the expected permissions or aliases.")
        }

        // A CPU render and a scalar sRGB exposure oracle make this run reproducible.
        let studio = Studio(root: library) { try ColorRenderer(backend: .cpu) }
        studio.importStill(original)
        studio.edit { $0.exposureEV = 1 }
        studio.commitDraft(label: "Exposure +1 EV")
        guard studio.error == nil, let state = studio.coordinator, let project = studio.project,
              let clip = studio.clip, let asset = studio.asset, let recipe = studio.recipe,
              recipe.globalOps.exposureEV == 1, let source = studio.photo, source.sourceDigest == sourceHash else {
            throw ContractError.invalid(studio.error ?? "The synthetic source or grade failed to load.")
        }

        func verifyOriginal(filesExpected: Set<String>) throws {
            guard try Set(files.contentsOfDirectory(atPath: media.path)) == filesExpected,
                  try FileIdentity(original) == identity, try FileIdentity(hardLink) == identity,
                  try FileIdentity(symbolicLink) == identity, try FileIdentity(symbolicLink, follow: false) == symlinkIdentity,
                  try files.destinationOfSymbolicLink(atPath: symbolicLink.path) == original.lastPathComponent,
                  ContentDigest.sha256(try Data(contentsOf: original)) == sourceHash,
                  try state.project(id: project.id) == project, try state.clip(id: clip.id) == clip else {
                throw ContractError.invalid("The export changed the original, project, aliases or unexpected directory entries.")
            }
        }

        for alias in [original, hardLink, symbolicLink] {
            studio.error = nil
            studio.exportStill(.png, to: alias)
            if let operation = studio.nativeExport?.task {
                await operation.value
                throw ContractError.invalid("\(alias.lastPathComponent) entered rendering despite preflight.")
            }
            guard studio.nativeExport?.ticket == nil, studio.error == "Choose an unused export filename." else {
                throw ContractError.invalid(studio.error ?? "The existing alias was not refused at preflight.")
            }
            try verifyOriginal(filesExpected: initialNames)
            print("\(root.lastPathComponent) \(alias.lastPathComponent) rejected at preflight")
        }

        let success = media.appending(path: "complete.png")
        let cancelled = media.appending(path: "cancelled.png")
        let collision = media.appending(path: "late-symbolic-link.png")
        let attempts: [(url: URL, terminal: JobState)] = [(collision, .failed), (cancelled, .cancelled), (success, .succeeded)]
        var history: [(JobTicket, JobState)] = []
        for (target, expected) in attempts {
            var stagedDigest: String?
            var lateAlias: FileIdentity?
            studio.error = nil
            studio.exportStill(.png, to: target) { staged in
                let stagedIdentity = try FileIdentity(staged)
                let stageDirectory = try FileIdentity(staged.deletingLastPathComponent(), follow: false)
                let stagedBytes = try Data(contentsOf: staged)
                guard staged.deletingLastPathComponent() != media,
                      stagedIdentity.device == identity.device, stagedIdentity.inode != identity.inode,
                      stagedIdentity.mode & S_IFMT == S_IFREG,
                      stageDirectory.mode & S_IFMT == S_IFDIR, stageDirectory.mode & 0o777 == 0o700,
                      !stagedBytes.isEmpty, let ticket = studio.nativeExport?.ticket, try state.jobState(ticket) == .running else {
                    throw ContractError.invalid("The export has no private staged file under a running job.")
                }
                stagedDigest = ContentDigest.sha256(stagedBytes)
                if expected == .failed {
                    try files.createSymbolicLink(atPath: target.path, withDestinationPath: original.lastPathComponent)
                    lateAlias = try FileIdentity(target, follow: false)
                }
                if expected == .cancelled {
                    guard !files.fileExists(atPath: target.path) else {
                        throw ContractError.invalid("The cancelled export published before cancellation.")
                    }
                    studio.cancelExport()
                    guard try state.jobState(ticket) == .cancelRequested else {
                        throw ContractError.invalid("Studio did not request export cancellation.")
                    }
                }
            }
            guard let ticket = studio.nativeExport?.ticket, let operation = studio.nativeExport?.task else {
                throw ContractError.invalid(studio.error ?? "The still export did not dispatch.")
            }
            await operation.value
            let actual = try state.jobState(ticket)
            guard let stagedDigest, actual == expected, studio.nativeExport == nil else {
                throw ContractError.invalid("\(target.lastPathComponent) ended as \(actual.rawValue): \(studio.error ?? studio.status)")
            }

            let receipt = try CanonicalJSON.encode(JSONValue.object([
                "output_sha256": .string(stagedDigest), "preset_id": .string(StillExportPreset.png.rawValue)
            ]))
            let receiptDigest = ContentDigest.sha256(receipt)
            if expected == .succeeded {
                let output = try StillMedia.open(target)
                guard studio.error == nil, output.sourceDigest == stagedDigest, output.sourceDigest != sourceHash,
                      output.width == source.width, output.height == source.height,
                      try FileIdentity(target).inode != identity.inode,
                      try state.artifact(digest: receiptDigest) == receipt else {
                    throw ContractError.invalid(studio.error ?? "The export or its persisted receipt failed to round trip.")
                }
                let error = zip(source.rgba, output.rgba).enumerated().reduce(Float(0)) { peak, sample in
                    let expected = sample.offset % 4 == 3 ? sample.element.0 : exposed(sample.element.0)
                    return max(peak, abs(sample.element.1 - expected))
                }
                guard error <= 1.1 / 65535 else { throw ContractError.invalid("PNG16 maximum error was \(error).") }
                print("\(root.lastPathComponent) PNG16 maximum error=\(error), output_sha256=\(output.sourceDigest)")
            } else {
                try verifyNoReceipt(receiptDigest, state: state)
                if expected == .failed {
                    guard studio.error == "Choose an unused export filename.", let lateAlias,
                          try FileIdentity(target, follow: false) == lateAlias, try FileIdentity(target) == identity,
                          try files.destinationOfSymbolicLink(atPath: target.path) == original.lastPathComponent else {
                        throw ContractError.invalid(studio.error ?? "The alias that appeared during staging did not survive.")
                    }
                    try files.removeItem(at: target)
                } else {
                    guard studio.error == nil, studio.status == "Export cancelled" else {
                        throw ContractError.invalid(studio.error ?? "Studio did not report cancellation.")
                    }
                }
            }

            let expectedNames = expected == .succeeded ? initialNames.union([target.lastPathComponent]) : initialNames
            try verifyOriginal(filesExpected: expectedNames)
            print("\(root.lastPathComponent) \(target.lastPathComponent) \(actual.rawValue) job=\(ticket.jobID) attempt=\(ticket.attemptID)")
            history.append((ticket, expected))
        }

        do {
            _ = try state.relinkAsset(projectID: project.id, expectedRevision: project.revision, assetID: asset.id, url: success)
            throw ContractError.invalid("Relink accepted the graded derivative as the original.")
        } catch PersistenceError.conflict {
            try verifyOriginal(filesExpected: initialNames.union([success.lastPathComponent]))
        }

        let relinked = media.appending(path: "relinked.png")
        try files.moveItem(at: original, to: relinked)
        let relink = try state.relinkAsset(projectID: project.id, expectedRevision: project.revision, assetID: asset.id, url: relinked)
        let reopened = Studio(root: library) { try ColorRenderer(backend: .cpu) }
        guard reopened.error == nil, let opened = reopened.coordinator, reopened.project?.revision == relink.afterRevision,
              reopened.clip == clip, reopened.recipe == recipe, reopened.photo?.sourceDigest == sourceHash,
              try FileIdentity(relinked) == identity, ContentDigest.sha256(try Data(contentsOf: relinked)) == sourceHash else {
            throw ContractError.invalid(reopened.error ?? "Relink or reopen changed the source or grade.")
        }
        for (ticket, terminal) in history {
            guard try opened.jobState(ticket) == terminal else { throw ContractError.invalid("Export history changed on reopen.") }
        }
        try opened.verifyIntegrity()
        print("\(root.lastPathComponent) relink/reopen verified, source_sha256=\(sourceHash) device=\(identity.device) inode=\(identity.inode)")
    }

    private static func verifyNoReceipt(_ digest: String, state: ProjectCoordinator) throws {
        do {
            _ = try state.artifact(digest: digest)
        } catch PersistenceError.missing {
            return
        }
        throw ContractError.invalid("An unsuccessful export recorded a completion receipt.")
    }

    private static func exposed(_ encoded: Float) -> Float {
        let value = Double(encoded)
        let linear = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        let exposed = min(2 * linear, 1)
        return Float(exposed <= 0.0031308 ? 12.92 * exposed : 1.055 * pow(exposed, 1 / 2.4) - 0.055)
    }

    private struct FileIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
        let mode: mode_t

        init(_ url: URL, follow: Bool = true) throws {
            var metadata = stat()
            let result = follow ? stat(url.path, &metadata) : lstat(url.path, &metadata)
            guard result == 0 else {
                throw ContractError.invalid("Could not read file identity for \(url.lastPathComponent).")
            }
            device = metadata.st_dev
            inode = metadata.st_ino
            mode = metadata.st_mode
        }
    }
}
#endif
