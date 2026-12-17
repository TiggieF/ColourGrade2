import CoreGraphics
import Foundation
import Observation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Learning one style from a before-and-after picture, or from two pictures of the same shot (N17).
/// Nothing reaches the library until a person saves the style.
@MainActor @Observable
final class StyleLesson: Identifiable {
    /// What was opened. The learner reads `first`, and `second` when the after is a file of its own.
    struct Source: Sendable {
        let name: String
        let first: StylePicture
        let second: StylePicture?
        /// At least one file had no colour profile and was read as sRGB.
        let assumedSRGB: Bool
    }

    struct Learned {
        let result: StyleLearning.Result
        let cube: CubeLUT
        /// The whole picture with the style on its before side, beside the real after.
        let check: CGImage
        let thumbnail: Data
    }

    /// The choices a result belongs to, so an old result never shows under new choices.
    struct Choices: Equatable, Sendable {
        var layout: PairLayout
        var beforeFirst: Bool
    }

    let id = UUID()
    private(set) var source: Source?
    private(set) var picture: CGImage?
    private(set) var choices = Choices(layout: PairLayout(kind: .split, sideBySide: true, line: 0.5), beforeFirst: true)
    /// False while the halves are only a best guess that nobody has checked or changed.
    private(set) var isSure = true
    private(set) var learned: Learned?
    private(set) var isWorking = false
    private(set) var problem: String?
    var name = ""
    /// A weak result needs this before it can be saved.
    var acceptsWeakResult = false

    @ObservationIgnored private var choseSides = false
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    static let lineRange = 0.05...0.95
    /// One press of an arrow button moves the line by this much.
    static let lineStep = 0.0025

    var usesTwoFiles: Bool { source?.second != nil }
    var isWeak: Bool { learned?.result.isWeak == true }
    var canSave: Bool {
        learned != nil && !isWorking && (!isWeak || acceptsWeakResult)
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Opening

    /// One picture that shows both, or two pictures of the same shot.
    func open(_ urls: [URL], suggestedName: @escaping @MainActor (String) -> String = { $0 }) {
        let media = DroppedMedia(urls)
        guard (1...2).contains(media.photos.count), media.videos.isEmpty, media.unsupported.isEmpty else {
            problem = "Choose one picture that shows the before and the after, or two pictures of the same shot."
            return
        }
        let files = media.photos
        start { [weak self] in
            let opened = try await Task.detached(priority: .userInitiated) { () -> (Source, PairLayout.Guess, Bool) in
                let pictures = try files.map(Self.read)
                let source = Source(name: files[0].deletingPathExtension().lastPathComponent, first: pictures[0].picture,
                                    second: pictures.count > 1 ? pictures[1].picture : nil,
                                    assumedSRGB: pictures.contains(where: \.assumed))
                if let second = source.second {
                    let first = source.first
                    let guess = PairLayout.Guess.twoFiles(first: first, second: second)
                    guard let a = try first.measure(), let b = try second.measure() else { return (source, guess, true) }
                    return (source, guess, StyleLearning.looksLessGraded(a, than: b))
                }
                let image = source.first
                let guess = try PairLayout.find(image.rgba, width: image.width, height: image.height)
                return (source, guess, (try? StyleLearning.beforeComesFirst(image.rgba, width: image.width, height: image.height,
                                                                           layout: guess.layout)) ?? true)
            }.value
            guard let self else { return }
            let (source, guess, beforeFirst) = opened
            self.source = source
            self.choices = Choices(layout: guess.layout, beforeFirst: beforeFirst)
            self.isSure = guess.isSure
            self.choseSides = false
            self.acceptsWeakResult = false
            self.name = suggestedName(source.name)
            self.picture = try (source.second.map { StylePicture.joined(source.first, $0) } ?? source.first).displayImage()
            try await self.learn()
        }
    }

    private nonisolated static func read(_ url: URL) throws -> (picture: StylePicture, assumed: Bool) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        // Pictures saved from the web often have no profile. They are only studied here, never imported,
        // so they are read as sRGB like a browser does, and the sheet says so.
        func image(_ assuming: Bool) throws -> StillImage {
            if let converted = try StillMedia.phoneRendition(data, declareSRGB: assuming, fileExtension: url.pathExtension) { return converted.photo }
            return try StillMedia.open(data, declareSRGB: assuming)
        }
        do { return (StylePicture(try image(false), maxEdge: 1600), false) } catch StillMediaError.needsProfile {
            return (StylePicture(try image(true), maxEdge: 1600), true)
        }
    }

    // MARK: - Choices

    func setKind(_ kind: PairLayout.Kind) {
        guard kind != choices.layout.kind else { return }
        // Two copies meet in the middle.
        change { $0.layout = PairLayout(kind: kind, sideBySide: $0.layout.sideBySide, line: kind == .copies ? 0.5 : $0.layout.line) }
    }

    func setSideBySide(_ sideBySide: Bool) {
        guard sideBySide != choices.layout.sideBySide else { return }
        change { $0.layout = PairLayout(kind: $0.layout.kind, sideBySide: sideBySide, line: 0.5) }
    }

    func setLine(_ value: Double) {
        let value = min(Self.lineRange.upperBound, max(Self.lineRange.lowerBound, value))
        guard value != choices.layout.line else { return }
        change(guessingSides: false) { $0.layout.line = value }
    }

    func moveLine(by steps: Double) { setLine(choices.layout.line + steps * Self.lineStep) }

    func swapSides() {
        choseSides = true
        change(guessingSides: false) { $0.beforeFirst.toggle() }
    }

    private func change(guessingSides: Bool = true, _ update: (inout Choices) -> Void) {
        guard let source else { return }
        var next = choices
        update(&next)
        choices = next
        isSure = true
        acceptsWeakResult = false
        let guess = guessingSides && !choseSides && source.second == nil
        start { [weak self] in
            // A drag sends many positions. Learn once it pauses.
            try await Task.sleep(for: .milliseconds(140))
            if guess {
                let (image, layout) = (source.first, next.layout)
                let first = try await Task.detached {
                    try StyleLearning.beforeComesFirst(image.rgba, width: image.width, height: image.height, layout: layout)
                }.value
                try Task.checkCancellation()
                self?.choices.beforeFirst = first
            }
            try await self?.learn()
        }
    }

    private func start(_ work: @escaping @MainActor () async throws -> Void) {
        task?.cancel()
        problem = nil
        isWorking = true
        task = Task { [weak self] in
            do {
                try await work()
                if !Task.isCancelled { self?.isWorking = false }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.learned = nil
                self.isWorking = false
                self.problem = error.localizedDescription
            }
        }
    }

    func close() { task?.cancel() }

    // MARK: - Learning

    private func learn() async throws {
        guard let source else { return }
        let choices = choices
        let made = try await Task.detached(priority: .userInitiated) { () -> (StyleLearning.Result, CubeLUT, CGImage, Data) in
            let result: StyleLearning.Result, before: StylePicture
            if let second = source.second {
                let after = choices.beforeFirst ? second : source.first
                before = choices.beforeFirst ? source.first : second
                result = try StyleLearning.learn(before: before.rgba, width: before.width, height: before.height,
                                                 after: after.rgba, afterWidth: after.width, afterHeight: after.height)
                let cube = try CubeLUT.parse(result.cube, inputProfile: .sRGB, outputProfile: .sRGB)
                let styled = try before.graded(with: cube)
                let check = choices.beforeFirst ? StylePicture.joined(styled, after) : StylePicture.joined(after, styled)
                return (result, cube, try check.displayImage(), try before.thumbnail(with: cube))
            }
            let image = source.first
            result = try StyleLearning.learn(image.rgba, width: image.width, height: image.height,
                                             layout: choices.layout, beforeFirst: choices.beforeFirst)
            let cube = try CubeLUT.parse(result.cube, inputProfile: .sRGB, outputProfile: .sRGB)
            var layout = choices.layout
            layout.line = result.line
            before = image.side(layout, first: choices.beforeFirst)
            let check = image.replacing(layout, first: choices.beforeFirst, from: try image.graded(with: cube))
            return (result, cube, try check.displayImage(), try before.thumbnail(with: cube))
        }.value
        try Task.checkCancellation()
        guard choices == self.choices else { return }
        learned = Learned(result: made.0, cube: made.1, check: made.2, thumbnail: made.3)
    }

    /// Adds the style to the library. This is the only step that stores anything.
    func save(in studio: Studio) throws -> StyleRecord {
        guard let learned, canSave else { throw ContractError.invalid("Wait until the style is ready, then save it.") }
        return try studio.addStyle(named: name, cube: learned.cube, thumbnail: learned.thumbnail, details: .init(
            origin: "picture", start: learned.result.start.values, startVersion: StyleAdapter.version,
            differenceBefore: learned.result.before, differenceAfter: learned.result.after))
    }
}

private extension PairLayout.Guess {
    /// Two files are shown joined. The line only marks where one ends, so it can't be moved.
    static func twoFiles(first: StylePicture, second: StylePicture) -> PairLayout.Guess {
        let a = Double(first.width) / Double(first.height), b = Double(second.width) / Double(second.height)
        return PairLayout.Guess(layout: PairLayout(kind: .copies, sideBySide: true, line: a / (a + b)), isSure: true)
    }
}
