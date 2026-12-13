// Standalone, offline Mac study tool. See docs/match-look-review.md.
import AppKit
import AVFoundation
import CryptoKit
import SwiftUI

struct ReviewError: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

struct Assignment: Decodable, Sendable {
    let version: Int
    let study_id, review_sha256, presentation_sha256, participant_id, data_kind: String
    let trials: [Trial]
}

struct Trial: Decodable, Sendable {
    struct Medium: Decodable, Sendable { let path, sha256: String }
    struct Brief: Decodable, Sendable { let match, preserve: String }
    struct Time: Decodable, Sendable { let ticks: String; let timescale: Int }
    let pair_id, left, right, source_kind, reference_kind, display_conditions: String
    let reference_time: Time?
    let brief: Brief
    let media: [String: Medium]
    static let roles = ["source", "reference", "left", "right"]

    func isClip(_ role: String) -> Bool { source_kind == "video" && role != "reference" }

    func verifiedMedia(in root: URL) throws -> [String: URL] {
        var urls = [String: URL]()
        for role in Self.roles {
            try Task.checkCancellation()
            guard let file = media[role], file.path.hasPrefix("media/"),
                  !file.path.split(separator: "/").contains("..") else {
                throw ReviewError("Invalid media path for \(role).")
            }
            let url = root.appendingPathComponent(file.path)
            guard url.resolvingSymlinksInPath().path == url.path,
                  try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ReviewError("Missing local file for \(role).")
            }
            let reader = try FileHandle(forReadingFrom: url)
            defer { try? reader.close() }
            var hash = SHA256()
            while let data = try reader.read(upToCount: 1_048_576), !data.isEmpty {
                try Task.checkCancellation()
                hash.update(data: data)
            }
            guard hash.finalize().hex == file.sha256 else {
                throw ReviewError("The \(role) file differs from the study copy. Please report this to the coordinator.")
            }
            urls[role] = url
        }
        return urls
    }
}

extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

struct Observation: Codable {
    let pair_id, left, right: String
    var choice: String?
    var active_seconds: Double?
    var left_usable, right_usable, viewing_confirmed: Bool?
    var playback_seconds: [String: Double]?
    var skip_reason: String?
}

struct Response: Codable {
    let version: Int
    let study_id, review_sha256, presentation_sha256, participant_id, data_kind, viewer_assignment_sha256: String
    var observations: [Observation]
}

@MainActor
final class Session: ObservableObject {
    let root: URL
    let study: Assignment
    @Published private(set) var response: Response

    init(_ file: URL) throws {
        let bytes = try Data(contentsOf: file)
        let digest = SHA256.hash(data: bytes).hex
        let input = try JSONDecoder().decode(Assignment.self, from: bytes)
        guard input.version == 1, ["human", "synthetic"].contains(input.data_kind), !input.trials.isEmpty else {
            throw ReviewError("Choose a valid assignment with at least one comparison.")
        }
        study = input
        root = file.deletingLastPathComponent().resolvingSymlinksInPath()
        let saved = root.appendingPathComponent("progress.json")
        guard !FileManager.default.fileExists(atPath: root.appendingPathComponent("response.json").path) else {
            throw ReviewError("This assignment already has a completed response.json. Return it to the coordinator.")
        }
        if FileManager.default.fileExists(atPath: saved.path) {
            let previous = try JSONDecoder().decode(Response.self, from: Data(contentsOf: saved))
            guard previous.viewer_assignment_sha256 == digest, previous.observations.count < input.trials.count,
                  previous.observations.map(\.pair_id) == input.trials.prefix(previous.observations.count).map(\.pair_id) else {
                throw ReviewError("Progress belongs to a different assignment.")
            }
            response = previous
        } else {
            response = Response(version: 1, study_id: input.study_id, review_sha256: input.review_sha256,
                                presentation_sha256: input.presentation_sha256, participant_id: input.participant_id,
                                data_kind: input.data_kind, viewer_assignment_sha256: digest, observations: [])
        }
    }

    func submit(_ row: Observation) throws {
        let index = response.observations.count
        guard index < study.trials.count, row.pair_id == study.trials[index].pair_id else {
            throw ReviewError("The comparison has already advanced.")
        }
        var next = response
        next.observations.append(row)
        let complete = next.observations.count == study.trials.count
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = root.appendingPathComponent(complete ? "response.json" : "progress.json")
        try encoder.encode(next).write(to: url, options: complete ? .withoutOverwriting : .atomic)
        response = next
    }
}

@MainActor
final class Comparison: ObservableObject {
    let trial: Trial
    let root: URL
    var images = [String: NSImage]()
    var players = [String: AVPlayer]()
    @Published var ready = false
    @Published var problem: String?
    @Published var choice: String?
    @Published var leftUsable: Bool?
    @Published var rightUsable: Bool?
    @Published var confirmed = false
    @Published private(set) var playback = [String: Double]()
    @Published private(set) var playing: String?
    private var started: TimeInterval?
    private var elapsed: TimeInterval = 0
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var active: TimeInterval { elapsed + (started.map { now - $0 } ?? 0) }
    var canSave: Bool {
        ready && confirmed && choice != nil && leftUsable != nil && rightUsable != nil &&
        players.keys.allSatisfy { playback[$0] != nil }
    }

    init(_ trial: Trial, root: URL) {
        self.trial = trial
        self.root = root
    }

    func load() async {
        do {
            let files = try await Task.detached { [trial, root] in try trial.verifiedMedia(in: root) }.value
            for (role, url) in files {
                try Task.checkCancellation()
                if trial.isClip(role) {
                    let asset = AVURLAsset(url: url)
                    guard try await asset.load(.isPlayable), try await !asset.loadTracks(withMediaType: .video).isEmpty else {
                        throw ReviewError("Unable to play the \(role) clip.")
                    }
                    let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                    player.allowsExternalPlayback = false
                    players[role] = player
                } else {
                    guard let image = NSImage(contentsOf: url), image.isValid else {
                        throw ReviewError("Unable to display the \(role) image.")
                    }
                    images[role] = image
                }
            }
            ready = true
            if NSApp.keyWindow != nil { resume() }
        } catch {
            problem = error.localizedDescription
        }
    }

    func resume() {
        if ready && started == nil { started = now }
    }

    func pause() {
        if let started { elapsed += now - started }
        started = nil
        if let playing { players[playing]?.pause() }
        playing = nil
    }

    // Only one local clip can play at a time. No seek, rate or skip controls.
    func toggle(_ role: String) {
        guard ready, let player = players[role] else { return }
        if let playing { players[playing]?.pause() }
        if playing == role {
            playing = nil
        } else {
            if playback[role] != nil, let item = player.currentItem, player.currentTime() >= item.duration {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            playing = role
            player.play()
        }
    }

    func ended(_ item: AVPlayerItem) {
        guard let role = players.first(where: { $0.value.currentItem === item })?.key else { return }
        let duration = item.duration.seconds
        guard duration.isFinite, duration > 0, item.currentTime().seconds >= duration - 0.05 else {
            problem = "Incomplete playback. Please report this comparison."
            return
        }
        playback[role] = duration
        if playing == role { playing = nil }
    }

    func observation(skipping reason: String? = nil) throws -> Observation {
        var row = Observation(pair_id: trial.pair_id, left: trial.left, right: trial.right)
        if let reason {
            row.skip_reason = reason
        } else {
            guard canSave, active + 0.25 >= playback.values.reduce(0, +) else {
                throw ReviewError("Finish the comparison and check both exports before continuing.")
            }
            row.choice = choice
            row.active_seconds = active
            row.left_usable = leftUsable
            row.right_usable = rightUsable
            row.playback_seconds = playback
            row.viewing_confirmed = confirmed
        }
        return row
    }
}

struct Movie: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = AVPlayerLayer(player: player)
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}

struct ComparisonView: View {
    @ObservedObject var comparison: Comparison
    let submit: (Observation) throws -> Void
    @Environment(\.displayScale) private var scale
    @State private var pixels = false
    @State private var saveProblem: String?

    private func save(skip: String? = nil) {
        do {
            let row = try comparison.observation(skipping: skip)
            try submit(row)
            comparison.pause()
        } catch {
            saveProblem = error.localizedDescription
        }
    }

    private func tile(_ role: String, _ label: String) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(label).font(.headline)
                Spacer()
                if let player = comparison.players[role] {
                    if comparison.playback[role] != nil {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            .accessibilityLabel("Played to the end")
                    }
                    TimelineView(.periodic(from: .now, by: 0.3)) { _ in
                        Text("\(player.currentTime().seconds, specifier: "%.1f") s").monospacedDigit()
                    }
                    Button(comparison.playing == role ? "Pause" : "Play") { comparison.toggle(role) }
                        .accessibilityLabel("\(comparison.playing == role ? "Pause" : "Play") \(label)")
                }
            }
            .frame(height: 24)
            ZStack {
                Color.black
                if let player = comparison.players[role] {
                    Movie(player: player)
                } else if let image = comparison.images[role] {
                    if pixels, let rep = image.representations.first {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: image).resizable().interpolation(.none)
                                .frame(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
                        }
                    } else {
                        Image(nsImage: image).resizable().scaledToFit()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel(label)
        }
    }

    private func usability(_ side: String, _ value: Binding<Bool?>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Is the \(side) export usable as delivered?")
            Picker("\(side.capitalized) usable", selection: value) {
                Text("Choose").tag(Bool?.none)
                Text("Yes").tag(Bool?.some(true))
                Text("No").tag(Bool?.some(false))
            }
            .labelsHidden().pickerStyle(.segmented)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 15) {
            let trial = comparison.trial
            VStack(alignment: .leading) {
                Text("Match").font(.headline)
                Text(trial.brief.match)
            }
            VStack(alignment: .leading) {
                Text("Preserve").font(.headline)
                Text(trial.brief.preserve)
            }
            Divider()
            Text(trial.display_conditions).foregroundStyle(.secondary)
            if trial.source_kind == "video" {
                Text("Watch the source and both exports to the end at normal speed. \(comparison.playback.count) of 3 complete.")
            }
            Toggle("I reviewed both exports under these conditions.", isOn: $comparison.confirmed)
                .disabled(!comparison.ready || comparison.playback.count < comparison.players.count)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Which export is closer to the brief?").font(.headline)
                Picker("Which export is closer to the brief?", selection: $comparison.choice) {
                    Text("Left").tag(String?.some("left"))
                    Text("Right").tag(String?.some("right"))
                    Text("Tie").tag(String?.some("tie"))
                    Text("Neither").tag(String?.some("neither"))
                }
                .labelsHidden().pickerStyle(.radioGroup)
            }
            usability("left", $comparison.leftUsable)
            usability("right", $comparison.rightUsable)
        }
    }

    var body: some View {
        HStack(spacing: 20) {
            VStack(spacing: 12) {
                HStack {
                    Text("Inspect before editing").font(.title3.weight(.semibold))
                    Spacer()
                    Toggle("Actual pixels", isOn: $pixels).toggleStyle(.button)
                        .help("Show the original still images at one image pixel per screen pixel.")
                }
                if let problem = comparison.problem {
                    Spacer()
                    Text(problem).foregroundStyle(.orange)
                    Text("Use Skip and record the reason.")
                    Spacer()
                } else if comparison.ready {
                    let time = comparison.trial.reference_time
                    HStack(spacing: 12) {
                        tile("source", "Source")
                        tile("reference", time.map { "Reference · \($0.ticks)/\($0.timescale) s" } ?? "Reference")
                    }
                    HStack(spacing: 12) {
                        tile("left", "Left")
                        tile("right", "Right")
                    }
                } else {
                    Spacer()
                    ProgressView("Checking original files…")
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                ScrollView {
                    form.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
                }
                Divider()
                if let saveProblem { Text(saveProblem).foregroundStyle(.orange) }
                HStack {
                    Menu("Skip") {
                        Button("Media unavailable") { save(skip: "media_unavailable") }
                        Button("Display conditions unavailable") { save(skip: "display_conditions") }
                        Button("Prefer not to rate") { save(skip: "declined") }
                    }
                    Button("Save and continue") { save() }
                        .buttonStyle(.borderedProminent).disabled(!comparison.canSave)
                }
                Text("Saved decisions are final. You can resume between comparisons.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 290)
        }
        .task { await comparison.load() }
        .onDisappear { comparison.pause() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in comparison.pause() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in comparison.resume() }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
            .receive(on: RunLoop.main)) { note in
            if let item = note.object as? AVPlayerItem { comparison.ended(item) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)
            .receive(on: RunLoop.main)) { note in
            guard let item = note.object as? AVPlayerItem,
                  comparison.players.values.contains(where: { $0.currentItem === item }) else { return }
            comparison.problem = "A clip could not play to the end."
            comparison.ready = false
            comparison.pause()
        }
    }
}

struct ReviewScreen: View {
    @ObservedObject var session: Session
    @State private var comparison: Comparison?

    var body: some View {
        let study = session.study
        let index = session.response.observations.count
        VStack(spacing: 14) {
            HStack {
                Text("Match Look").font(.title2.bold())
                Text(study.participant_id).foregroundStyle(.secondary)
                if study.data_kind == "synthetic" {
                    Text("Rehearsal").padding(.horizontal, 9).padding(.vertical, 3)
                        .background(.orange.opacity(0.2), in: Capsule())
                }
                Spacer()
                if index < study.trials.count {
                    Text("Comparison \(index + 1) of \(study.trials.count)").monospacedDigit()
                }
            }
            Divider()
            if index == study.trials.count {
                Spacer()
                Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(.green)
                Text("Review saved").font(.title)
                Text("Return only response.json to the coordinator. No files have been sent.")
                Button("Show response in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([session.root.appendingPathComponent("response.json")])
                }
                Spacer()
            } else if let comparison {
                ComparisonView(comparison: comparison, submit: session.submit).id(comparison.trial.pair_id)
            }
        }
        .onChange(of: index, initial: true) { _, next in
            comparison = next < study.trials.count ? Comparison(study.trials[next], root: session.root) : nil
        }
        .padding(20)
        .frame(minWidth: 1050, minHeight: 690)
    }
}

#if !REVIEW_TEST
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct Reviewer: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    let session: Result<Session, Error> = Result {
        guard CommandLine.arguments.count == 2 else { throw ReviewError("Supply a path to assignment.json.") }
        return try Session(URL(fileURLWithPath: CommandLine.arguments[1]))
    }
    var body: some Scene {
        Window("Match Look review", id: "review") {
            switch session {
            case .success(let model): ReviewScreen(session: model).preferredColorScheme(.dark)
            case .failure(let issue): Text(issue.localizedDescription).padding(40)
            }
        }
        .defaultSize(width: 1300, height: 820)
    }
}
#endif
