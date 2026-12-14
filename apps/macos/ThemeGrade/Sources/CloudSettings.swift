import Foundation
import Observation
import SwiftUI
import ThemeGradeCloud
import ThemeGradeContracts

@MainActor
@Observable
final class CloudSettingsModel {
    private enum Preference {
        static let configurationID = "themegrade.cloud.configurationID"
        static let model = "themegrade.cloud.model"
        static let api = "themegrade.cloud.api"
        static let timeout = "themegrade.cloud.timeoutSeconds"
        static let tokens = "themegrade.cloud.maximumTokens"
        static let projects = "themegrade.cloud.allowedProjects"
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let credentials = KeychainCloudCredentials()
    @ObservationIgnored private let planner = AnthropicPlanner()
    @ObservationIgnored private var activeRequests: [UUID: ActiveRequest] = [:]
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var probeID: UUID?

    private struct ActiveRequest {
        let project: UUID
        let task: Task<CloudPlannerResult, Error>
    }

    let configurationID: UUID
    private(set) var configuration: CloudPlannerConfiguration?
    private(set) var capability: CloudCapabilityRecord?
    private(set) var allowedProjects: Set<UUID>
    private(set) var enabled = false
    private(set) var checking = false
    private(set) var status = ""
    private(set) var issue: String?
    private(set) var keyStored = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        configurationID = defaults.string(forKey: Preference.configurationID)
            .flatMap { try? UUIDv7.parse($0) } ?? UUIDv7.make()
        defaults.set(configurationID.uuidString.lowercased(), forKey: Preference.configurationID)
        allowedProjects = Set((defaults.stringArray(forKey: Preference.projects) ?? []).compactMap { try? UUIDv7.parse($0) })
        keyStored = credentials.hasCredential(configurationID: configurationID)
        if let model = defaults.string(forKey: Preference.model) {
            configuration = try? CloudPlannerConfiguration(
                configurationID: configurationID, modelID: model,
                apiVersion: defaults.string(forKey: Preference.api) ?? "2026-10-21",
                timeoutMilliseconds: (defaults.object(forKey: Preference.timeout) as? Int ?? 60) * 1000,
                maximumOutputTokens: defaults.object(forKey: Preference.tokens) as? Int ?? 4096
            )
        }
    }

    var ready: Bool { enabled && configuration != nil && capability != nil }

    func setEnabled(_ value: Bool) {
        enabled = value
        issue = nil
        if !value {
            cancelAll()
            status = "Offline. New cloud requests are disabled."
        } else {
            status = capability == nil ? "Check the configured model before cloud grading." : "Cloud planning is enabled."
        }
    }

    func isAllowed(project: UUID) -> Bool { allowedProjects.contains(project) }

    func setProject(_ project: UUID, allowed: Bool) {
        if allowed { allowedProjects.insert(project) }
        else {
            allowedProjects.remove(project)
            for request in activeRequests.values where request.project == project { request.task.cancel() }
        }
        defaults.set(allowedProjects.map { $0.uuidString.lowercased() }.sorted(), forKey: Preference.projects)
    }

    func canPropose(project: UUID) -> Bool { ready && isAllowed(project: project) }

    @discardableResult
    func saveConfiguration(model: String, apiVersion: String, timeoutSeconds: Int, maximumTokens: Int) -> Bool {
        do {
            guard (1...60).contains(timeoutSeconds) else { throw CloudPlannerError.invalidConfiguration }
            let next = try CloudPlannerConfiguration(
                configurationID: configurationID, modelID: model.trimmingCharacters(in: .whitespacesAndNewlines),
                apiVersion: apiVersion.trimmingCharacters(in: .whitespacesAndNewlines),
                timeoutMilliseconds: timeoutSeconds * 1000, maximumOutputTokens: maximumTokens
            )
            if next != configuration {
                invalidateCapability()
                configuration = next
                defaults.set(next.modelID, forKey: Preference.model)
                defaults.set(next.apiVersion, forKey: Preference.api)
                defaults.set(timeoutSeconds, forKey: Preference.timeout)
                defaults.set(maximumTokens, forKey: Preference.tokens)
                status = "Model settings saved. Check capability before using cloud grading."
            }
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func saveCredential(_ key: String) -> Bool {
        do {
            try credentials.setCredential(key.trimmingCharacters(in: .whitespacesAndNewlines), configurationID: configurationID)
            invalidateCapability()
            keyStored = true
            issue = nil
            status = "Provider key saved in macOS Keychain."
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    func removeCredential() {
        do {
            try credentials.removeCredential(configurationID: configurationID)
            invalidateCapability()
            keyStored = false
            issue = nil
            status = "Provider credential removed. Manual grading remains available."
        } catch { issue = error.localizedDescription }
    }

    func check() {
        guard enabled, let configuration else {
            issue = CloudPlannerError.disabled.localizedDescription
            return
        }
        invalidateCapability()
        let id = UUIDv7.make()
        probeID = id
        checking = true
        issue = nil
        status = "Checking the model with a synthetic grey patch…"
        probeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await planner.probe(
                    configuration: configuration,
                    policy: CloudPlanningPolicy(globalEnabled: true, projectAllows: true, userInitiated: true)
                )
                guard !Task.isCancelled, self.probeID == id, self.enabled else { return }
                self.capability = result
                self.status = "Vision and grade-proposal tools verified."
            } catch is CancellationError {
            } catch {
                guard self.probeID == id else { return }
                self.status = ""
                self.issue = error.localizedDescription
            }
            if self.probeID == id {
                self.checking = false
                self.probeID = nil
                self.probeTask = nil
            }
        }
    }

    func disclosure(_ snapshot: CloudPlanningSnapshot) throws -> CloudDisclosure {
        guard let configuration, canPropose(project: snapshot.scope.projectID) else {
            throw CloudPlannerError.capabilityUnverified
        }
        return try planner.disclosure(snapshot: snapshot, configuration: configuration)
    }

    func propose(
        _ snapshot: CloudPlanningSnapshot, validate: @escaping @Sendable (JSONValue) throws -> Void
    ) async throws -> CloudPlannerResult {
        let project = snapshot.scope.projectID
        guard let configuration, let capability, canPropose(project: project) else {
            throw CloudPlannerError.capabilityUnverified
        }
        let planner = self.planner
        let policy = CloudPlanningPolicy(globalEnabled: enabled, projectAllows: isAllowed(project: project),
                                         userInitiated: true)
        let id = UUIDv7.make()
        let request = Task {
            try await planner.propose(snapshot: snapshot, configuration: configuration, capability: capability,
                                      policy: policy, validate: validate)
        }
        activeRequests[id] = ActiveRequest(project: project, task: request)
        defer { activeRequests[id] = nil }
        let result = try await withTaskCancellationHandler { try await request.value } onCancel: { request.cancel() }
        try Task.checkCancellation()
        guard canPropose(project: project), self.configuration == configuration,
              self.capability?.validatedAt == capability.validatedAt else {
            throw CancellationError()
        }
        return result
    }

    private func cancelAll() {
        for request in activeRequests.values { request.task.cancel() }
        probeTask?.cancel()
        probeID = nil
        probeTask = nil
        checking = false
    }

    private func invalidateCapability() {
        cancelAll()
        capability = nil
    }
}

struct CloudSettings: View {
    @Bindable var model: CloudSettingsModel
    @State private var modelID = ""
    @State private var apiVersion = "2026-10-21"
    @State private var timeout = 60
    @State private var tokens = 4096
    @State private var key = ""

    var body: some View {
        Section("Cloud planning") {
            Toggle("Enable optional cloud planning", isOn: Binding(
                get: { model.enabled }, set: { value in model.setEnabled(value) }
            ))
            Text("Cloud planning sends small previews of the pictures you choose, your instruction, the grade you’re working on and related theme examples to Anthropic. Requests may incur provider charges. Each project must opt in.")
                .font(.caption)
                .foregroundStyle(Desk.muted)
            DisclosureGroup("Example request contents") {
                Text("Selected shot previews and attached reference frames, relevant approved source/result pairs, and their grade scope. Fourteen preview images maximum; 1024 pixels on the long edge.")
                    .font(.caption)
                    .foregroundStyle(Desk.muted)
            }
            LabeledContent("Endpoint", value: AnthropicPlanner.endpoint.absoluteString)
                .textSelection(.enabled)
            TextField("Model ID", text: $modelID)
                .textFieldStyle(.roundedBorder)
                .accessibilityHint("The exact model identifier from your Anthropic account")
            TextField("API version", text: $apiVersion)
            Stepper("Timeout: \(timeout) seconds", value: $timeout, in: 1...60)
            Stepper("Output budget: \(tokens) tokens", value: $tokens, in: 256...4096, step: 256)
            SecureField("Provider key", text: $key, prompt: Text(model.keyStored ? "Stored in Keychain" : "Paste a key"))
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Store Key") { if model.saveCredential(key) { key = "" } }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Remove Key") { model.removeCredential(); key = "" }
                    .disabled(!model.keyStored)
                Spacer()
                Button("Save") { _ = save() }
                Button("Check Model") { if save() { model.check() } }
                    .disabled(!model.enabled || model.checking || modelID.isEmpty)
            }
            if let capability = model.capability {
                LabeledContent("Verified model", value: capability.resolvedModelID)
            }
            if model.checking { ProgressView().controlSize(.small).accessibilityLabel("Checking provider capability") }
            if !model.status.isEmpty { Text(model.status).font(.caption) }
            if let issue = model.issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onAppear {
            if let existing = model.configuration {
                modelID = existing.modelID
                apiVersion = existing.apiVersion
                timeout = existing.timeoutMilliseconds / 1000
                tokens = existing.maximumOutputTokens
            }
        }
        .onDisappear { key = "" }
    }

    private func save() -> Bool {
        model.saveConfiguration(model: modelID, apiVersion: apiVersion, timeoutSeconds: timeout, maximumTokens: tokens)
    }
}
