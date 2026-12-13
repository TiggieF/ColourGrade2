import Darwin
import Foundation

/// Command-line launch handling. Development builds run the exact-package verification modes that
/// `tools/themegrade` and the scripts under `tools/` start. Public builds compile those modes out and keep
/// only the capability probe that packaging runs to seal the bundled capability snapshot.
@MainActor
enum LaunchModes {
    /// Runs a command-line mode and exits, or returns the studio for the interactive app.
    static func studio() -> Studio {
        let arguments = ProcessInfo.processInfo.arguments
        #if THEMEGRADE_VERIFICATION
        runVerificationMode(arguments)
        if arguments.dropFirst().first == "--diagnostic-simulate-metal-unavailable" {
            return Studio(acquireMetalRenderer: StillCPUFallbackVerification.unavailableMetal)
        }
        #else
        if arguments.contains("--probe-capabilities") { NativeCapabilities.runCommand() }
        // The public app takes no long options. Reject former verification flags instead of opening the UI.
        if let option = arguments.dropFirst().first(where: { $0.hasPrefix("--") }) {
            FileHandle.standardError.write(Data("This build does not include verification modes: \(option)\n".utf8))
            exit(EX_USAGE)
        }
        #endif
        return Studio()
    }

    #if THEMEGRADE_VERIFICATION
    /// Starts the first matching mode, in the precedence order the tools rely on.
    private static func runVerificationMode(_ arguments: [String]) {
        let first = arguments.dropFirst().first
        func has(_ flag: String) -> Bool { arguments.contains(flag) }
        if first == "--verify-portable-bundle" { PortableBundleVerification.run() }
        if first == "--verify-still-regions" { StillRegionVerification.run() }
        if first == "--verify-reference-match" { ReferenceMatchVerification.run() }
        if has("--probe-capabilities") { NativeCapabilities.runCommand() }
        if has("--verify-diagnostics-export") { DiagnosticsExportVerification.run() }
        if first == "--verify-still-cpu-fallback" { StillCPUFallbackVerification.run() }
        if has("--verify-still-workflow") { StillWorkflowVerification.run() }
        if first == "--verify-still-export-safety" { StillExportSafetyVerification.run() }
        if has("--verify-concurrent-video") { ConcurrentVideoVerification.run() }
        if has("--benchmark-video-export") { ConcurrentVideoVerification.run(exportOnly: true) }
        if has("--verify-video-workflow") { VideoWorkflowVerification.run() }
        if has("--verify-preview-cache") { SpatialVideoBenchmark.run(mode: .cache) }
        if has("--verify-preview-pressure") { SpatialVideoBenchmark.run(mode: .pressure) }
        if has("--benchmark-video-spatial") { SpatialVideoBenchmark.run() }
        if has("--benchmark-video-preview") { VideoWorkflowVerification.run(mode: .preview) }
        if has("--verify-scene-matching") { VideoWorkflowVerification.run(mode: .sceneMatching) }
        if first == "--verify-analysis-ipc" { AnalysisIPCVerification.run() }
        if has("--verify-video-tracking") { VideoTrackingVerification.run() }
        if has("--verify-final-cut-return") { FCPEditorExportVerification.run() }
        if has("--verify-reopen") { StillWorkflowVerification.reopen() }
    }
    #endif
}
