import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeMedia
@testable import ThemeGrade

struct NativeCapabilityTests {
    @Test func aFailedExportProbeDoesNotAuthorizeItsPreset() {
        let manifest = capabilityManifest(probes: [
            .disabled("review_h264_709", "The tagged chart failed to reopen."),
            passed("master_prores422hq_709"),
        ])
        #expect(!manifest.supports(preset: "review_h264_709"))
        #expect(manifest.supports(preset: "master_prores422hq_709"))
    }

    @Test func stillImportChecksTheDetectedPNGDepth() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let source = temporary.appendingPathComponent("still.png")
        try StillMedia.encode([0.25, 0.5, 0.75, 1], width: 1, height: 1, preset: .png).write(to: source)

        let png8Only = capabilityManifest(probes: [
            passed("png8_still_import"), .disabled("still_png16_srgb", "PNG16 failed its local check.")
        ])
        #expect(throws: ContractError.unsupported("PNG16 failed its local check.")) {
            try NativeCapabilities.openStillForImport(source, declareSRGB: false, manifest: png8Only)
        }
        let png16 = capabilityManifest(probes: [passed("still_png16_srgb")])
        let imported = try NativeCapabilities.openStillForImport(source, declareSRGB: false, manifest: png16)
        #expect(imported.width == 1 && imported.height == 1 && !imported.profileWasDeclared)
    }

    @Test func videoImportChecksTheDetectedCodec() async throws {
        let source = try #require(Bundle.module.url(forResource: "portrait-reference-vfr", withExtension: "mov",
                                                    subdirectory: "Fixtures"))
        let proResOnly = capabilityManifest(probes: [
            passed("master_prores422hq_709"), .disabled("review_h264_709", "H.264 failed its local check.")
        ])
        await #expect(throws: ContractError.unsupported("H.264 failed its local check.")) {
            try await VideoMedia.inspect(source, checkingCodec: proResOnly.requireImport(codec:))
        }
        let h264 = capabilityManifest(probes: [passed("review_h264_709")])
        let imported = try await VideoMedia.inspect(source, checkingCodec: h264.requireImport(codec:))
        #expect(imported.codec == "h264" && imported.frameIndex.samples.count == 5)
    }

    private func passed(_ id: String) -> CapabilityProbe {
        CapabilityProbe(id: id, status: .validatedExperimental, encoder: nil, decoder: nil, hardwarePath: nil,
                        testedBitDepth: nil, preservesAlpha: nil, colorProfile: nil, evidence: [:],
                        explanation: "The local probe passed.")
    }

    private func capabilityManifest(probes: [CapabilityProbe]) -> CapabilityManifest {
        CapabilityManifest(
            schemaVersion: "1.0.0", probeVersion: "test", capabilityID: UUIDv7.make(),
            application: "ThemeGrade", appVersion: "0.1.0", build: "1", buildID: "test",
            commit: "test", sourceTreeDirty: true, deploymentTarget: "macOS 14.0 arm64",
            osVersion: "test", osBuild: "test", machineModel: "test", verifiedAt: "test",
            engineVersions: [], schemaVersions: [], databaseSchemaVersion: 3,
            enabledCodecs: ["png8", "png16", "h264", "prores422hq"], enabledProfiles: [],
            supportedExportPresets: ["review_h264_709", "master_prores422hq_709"],
            workerVersions: [:], adapterVersions: [:], optionalModels: [], hostProfiles: [],
            resourceLimits: [:], testReportDigests: [:], probes: probes
        )
    }
}
