import AppKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import UniformTypeIdentifiers

struct DiagnosticsReport: Encodable {
    private static let probeIDs = Set(StillExportPreset.allCases.map(\.rawValue) + VideoEncodePreset.allCases.map(\.rawValue))
        .union(["png8_still_import", "tiff_still_import", "lut_cube_global", "render_cpu", "render_metal",
                "prores422_video_import", "prores_family_video_import", "hevc_main_main10", "anthropic_messages_v1", "fcpxml_editor_replacements"])

    let schemaVersion = "1.0.0"
    let appVersion: String
    let buildVersion: String
    let buildID: String?
    let macOSVersion: String
    let engineVersion = RecipeV1.engineVersion
    let recipeSchemaVersion = RecipeV1.schemaVersion
    let capabilityStatuses: [String: CapabilityStatus]

    init(probes: [CapabilityProbe], buildID: String?) {
        appVersion = Self.bundleVersion(key: "CFBundleShortVersionString")
        buildVersion = Self.bundleVersion(key: "CFBundleVersion")
        self.buildID = buildID.flatMap { ContentDigest.isValid($0) ? $0 : nil }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        macOSVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        var statuses: [String: CapabilityStatus] = [:]
        for probe in probes where Self.probeIDs.contains(probe.id) {
            statuses[probe.id] = probe.status
        }
        capabilityStatuses = statuses
    }

    private static func bundleVersion(key: String) -> String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              (1...32).contains(version.utf8.count), version.utf8.allSatisfy({ $0 == 46 || (48...57).contains($0) }) else {
            return "development"
        }
        return version
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(self)
    }
}

struct DiagnosticsExport: View {
    let capabilities: CapabilityManifest?
    @State private var preview: Data?
    @State private var status: String?

    var body: some View {
        Section("Diagnostics") {
            Button("Preview Diagnostics Report") {
                do {
                    preview = try DiagnosticsReport(probes: capabilities?.probes ?? [], buildID: capabilities?.buildID).json()
                    status = nil
                } catch {
                    preview = nil
                    status = "The diagnostics report could not be prepared."
                }
            }
            if let preview {
                Text(verbatim: String(decoding: preview, as: UTF8.self))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                Button("Save Diagnostics Report…") { save(preview) }
            }
            if let status { Text(status).font(.caption) }
        }
    }

    private func save(_ bytes: Data) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "ThemeGrade Diagnostics.json"
        panel.chooseWorkspaceURL { url in
            do {
                try bytes.write(to: url, options: .atomic)
                status = "Diagnostics report saved."
            } catch {
                status = "The diagnostics report could not be saved."
            }
        }
    }
}

#if THEMEGRADE_VERIFICATION
@MainActor
enum DiagnosticsExportVerification {
    static func run() -> Never {
        do {
            let args = ProcessInfo.processInfo.arguments
            guard args.count == 3 else {
                throw ContractError.invalid("Supply a new diagnostics JSON destination.")
            }
            let canary = "themegrade-private-test-canary"
            let privateProbe = CapabilityProbe(id: "render_metal", status: .unavailable, encoder: canary,
                decoder: nil, hardwarePath: nil, testedBitDepth: nil, preservesAlpha: nil, colorProfile: nil,
                evidence: ["private_path": "/private/\(canary)/photo.png"], explanation: canary)
            let probes = [privateProbe, CapabilityProbe.disabled(canary, canary)]
            let redacted = try DiagnosticsReport(probes: probes, buildID: canary).json()
            let fields = try JSONSerialization.jsonObject(with: redacted) as? [String: Any]
            guard let statuses = fields?["capability_statuses"] as? [String: String],
                  statuses == ["render_metal": "unavailable"],
                  !String(decoding: redacted, as: UTF8.self).contains(canary) else {
                throw ContractError.invalid("A diagnostics field exposed a private canary.")
            }
            let installed = NativeCapabilities.localRecord()
            let bytes = try DiagnosticsReport(probes: installed?.probes ?? [], buildID: installed?.buildID).json()
            let destination = URL(fileURLWithPath: args[2])
            try bytes.write(to: destination, options: .withoutOverwriting)
            guard try Data(contentsOf: destination) == bytes else {
                throw ContractError.invalid("The saved diagnostics bytes differed from the preview.")
            }
            print("Verified diagnostics preview/save bytes and omission of private capability fields, paths and identifiers.")
            exit(EXIT_SUCCESS)
        } catch {
            FileHandle.standardError.write(Data("Diagnostics verification failed: \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
#endif
