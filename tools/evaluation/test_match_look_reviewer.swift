// Compile with -D REVIEW_TEST alongside match_look_reviewer.swift on macOS.
// This exercises only synthetic assignments, including normal-speed clip playback.
import AppKit
import AVFoundation
import SwiftUI

@main
enum Rehearse {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        var session = try Session(input)
        guard session.study.data_kind == "synthetic", session.response.observations.isEmpty else {
            throw ReviewError("Tests need a new, synthetic reviewer folder.")
        }
        for (index, trial) in session.study.trials.enumerated() {
            let comparison = Comparison(trial, root: session.root)
            await comparison.load()
            guard comparison.ready else { throw ReviewError(comparison.problem ?? "Loading failed.") }
            comparison.resume()
            comparison.choice = "tie"
            comparison.leftUsable = true
            comparison.rightUsable = true
            precondition(!comparison.canSave)
            comparison.confirmed = true
            let listener = NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
                .receive(on: RunLoop.main)
                .sink { event in
                    if let item = event.object as? AVPlayerItem { comparison.ended(item) }
                }
            if trial.source_kind == "video" {
                precondition(!comparison.canSave)
                for role in ["source", "left", "right"] {
                    let player = comparison.players[role]!
                    player.isMuted = true
                    comparison.toggle(role)
                    let start = ProcessInfo.processInfo.systemUptime
                    while comparison.playback[role] == nil {
                        try await Task.sleep(for: .milliseconds(30))
                        let duration = player.currentItem?.duration.seconds ?? 0
                        if player.currentItem?.status == .failed ||
                            ProcessInfo.processInfo.systemUptime - start > (duration.isFinite ? duration : 0) + 12 {
                            throw ReviewError("Playback failed for \(role). \(String(describing: player.currentItem?.error))")
                        }
                    }
                }
            }
            listener.cancel()
            precondition(comparison.canSave)
            comparison.pause()
            let active = comparison.active
            try await Task.sleep(for: .milliseconds(50))
            precondition(comparison.active == active)
            let answer = try comparison.observation()
            try session.submit(answer)
            print("Synthetic comparison \(index + 1) · \(trial.source_kind) with \(trial.reference_kind) · \(comparison.playback)")
            if index + 1 < session.study.trials.count {
                session = try Session(input)
                precondition(session.response.observations.count == index + 1)
            }
        }
        precondition((try? Session(input)) == nil, "A completed response cannot be replaced.")
        print("Passed synthetic playback, checkpoint recovery and completion checks.")
    }
}
