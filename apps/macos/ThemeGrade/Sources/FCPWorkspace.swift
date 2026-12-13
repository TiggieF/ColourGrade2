import AppKit
import ThemeGradeContracts
import ThemeGradeFCPXML
import ThemeGradePersistence
import UniformTypeIdentifiers

@MainActor
enum FCPWorkspace {
    static func reviewedDTD() throws -> FCPXMLDTD {
        #if THEMEGRADE_VERIFICATION
        if let override = ProcessInfo.processInfo.environment["THEMEGRADE_FCPXML_DTD"] {
            return try FCPXMLDTD(contentsOf: URL(fileURLWithPath: override))
        }
        #endif
        let file = "Contents/Frameworks/Interchange.framework/Versions/A/Resources/FCPXMLv1_10.dtd"
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.FinalCutApp")
        let applications = [installed, URL(fileURLWithPath: "/Applications/Final Cut Pro Creator Studio.app"),
                            URL(fileURLWithPath: "/Applications/Final Cut Pro.app")].compactMap { $0 }
        for application in applications {
            if let dtd = try? FCPXMLDTD(contentsOf: application.appendingPathComponent(file)) { return dtd }
        }
        throw PersistenceError.missing("The installed Final Cut Pro does not provide the reviewed FCPXML 1.10 schema. Use the reviewed local schema or import rendered media.")
    }

    static func documentPanel(bundleOnly: Bool = false) -> NSOpenPanel {
        let panel = NSOpenPanel()
        let extensions = bundleOnly ? ["fcpxmld"] : ["fcpxml", "fcpxmld"]
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.canChooseDirectories = true
        panel.message = bundleOnly ? "Choose the original Final Cut bundle containing the saved XML." :
            "Choose an FCPXML 1.10 document or a Final Cut XML bundle."
        return panel
    }

    static func pickOriginalPicture(assetID: String, reference: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
            panel.allowsMultipleSelection = false
            panel.message = "Locate the original picture for asset \(String(assetID.prefix(100))).\n\(String(reference.prefix(300)))"
            panel.chooseWorkspaceSelection { url in
                DispatchQueue.main.async {
                    if let url { continuation.resume(returning: url) }
                    else { continuation.resume(throwing: CancellationError()) }
                }
            }
        }
    }
}

extension VideoStudio {
    func pickFinalCutTimeline() {
        guard operation == nil else { return }
        FCPWorkspace.documentPanel().chooseWorkspaceURL { [weak self] url in
            self?.openFinalCutTimeline(url)
        }
    }

    private func openFinalCutTimeline(_ url: URL) {
        guard operation == nil, let coordinator = studio.coordinator else { return }
        let startingProject = studio.project
        let reuseProject = studio.clips.isEmpty && studio.finalCutTimeline == nil
        stop()
        launchOperation(status: "Checking Final Cut XML…") { scoped, operationID in
            let dtd = try FCPWorkspace.reviewedDTD()
            var accesses = [URL]()
            if url.startAccessingSecurityScopedResource() { accesses.append(url) }
            defer { for accessed in accesses { accessed.stopAccessingSecurityScopedResource() } }
            let work = Task.detached(priority: .userInitiated) {
                try FCPXMLPreflight.read(contentsOf: url, validatingWith: dtd)
            }
            let document = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            var selections = [String: URL]()
            for item in document.sequence.spine {
                guard let id = item.assetID, selections[id] == nil,
                      case let .requiresRelink(reference) = document.assets[id]?.originalMedia else { continue }
                try scoped.checkOperation(operationID)
                let source = try await FCPWorkspace.pickOriginalPicture(assetID: id, reference: reference)
                if source.startAccessingSecurityScopedResource() { accesses.append(source) }
                selections[id] = source
            }

            let timeline = try await FCPXMLTimelineMapper.map(document.authorizingMedia(selections))
            try scoped.checkOperation(operationID)
            guard !timeline.pictureSources.isEmpty else {
                throw PersistenceError.invalid("The selected Final Cut timeline contains no supported picture cuts.")
            }
            guard scoped.studio.project?.id == startingProject?.id else { throw CancellationError() }
            let project: ProjectRecord
            if let startingProject, reuseProject {
                project = startingProject
            } else {
                let themeID = try scoped.studio.themes.first(where: { !$0.archived })?.id ??
                    coordinator.createTheme(name: "Untitled Theme").id
                let name = document.projectName?.trimmingCharacters(in: .whitespacesAndNewlines)
                    .precomposedStringWithCanonicalMapping
                let projectName = name.flatMap { $0.isEmpty ? nil : String($0.unicodeScalars.prefix(160)) } ?? "Final Cut Timeline"
                project = try coordinator.createProject(name: projectName, themeID: themeID)
            }
            _ = try coordinator.importFCPXMLTimeline(projectID: project.id, expectedRevision: project.revision, timeline: timeline)
            if url.pathExtension.lowercased() == "fcpxmld", timeline.hasConnectedAudio {
                scoped.studio.finalCutAudioBundles[project.id] = url
            }
            scoped.studio.selectProject(project.id)
            scoped.studio.status = "Imported Final Cut timeline"
        }
    }

    func chooseFinalCutAudioBundle() {
        guard let project = studio.project, let timeline = studio.finalCutTimeline, operation == nil else { return }
        FCPWorkspace.documentPanel(bundleOnly: true).chooseWorkspaceURL { [weak self] url in
            guard let self, self.studio.project?.id == project.id else { return }
            self.launchOperation(status: "Checking the original Final Cut bundle…") { scoped, id in
                guard url.pathExtension.lowercased() == "fcpxmld" else {
                    throw PersistenceError.invalid("Choose the original .fcpxmld bundle.")
                }
                let dtd = try FCPWorkspace.reviewedDTD()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let document = try FCPXMLPreflight.read(contentsOf: url, validatingWith: dtd)
                guard ContentDigest.sha256(document.originalXML) == timeline.originalXMLSHA256 else {
                    throw PersistenceError.conflict("The selected bundle does not contain this project's saved original XML.")
                }
                try scoped.checkOperation(id)
                scoped.studio.finalCutAudioBundles[project.id] = url
                scoped.status = "Original Final Cut bundle selected"
            }
        }
    }
}
