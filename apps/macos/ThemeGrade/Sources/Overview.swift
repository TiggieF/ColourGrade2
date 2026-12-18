import AppKit
import ImageIO
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers

/// The whole project at once, like stepping back from a wall of prints (N24).
///
/// Far: every photo and video as a tile with its grade. Middle: two to four selected ones, large and side by side.
/// Near is the ordinary viewer. G moves between Overview and the open photo, and holding \ shows the originals.
struct OverviewView: View {
    @Bindable var studio: Studio
    let video: VideoStudio
    @Environment(WorkspaceUI.self) private var ui
    @State private var dragStart: Double?

    /// A mark a tile can carry, and a filter for it.
    enum Mark: String, CaseIterable, Identifiable {
        case ungraded = "Not graded", unsaved = "Unsaved changes", missing = "Original not found", odd = "Doesn’t fit its group"
        case blurred = "Looks blurred", nearCopy = "Near copy"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .ungraded: "circle.dashed"
            case .unsaved: "pencil.circle"
            case .missing: "questionmark.folder"
            case .odd: "exclamationmark.triangle"
            case .blurred: "circle.dotted"
            case .nearCopy: "square.on.square"
            }
        }
    }

    struct Item: Identifiable {
        let clip: ClipRecord
        let asset: AssetRecord
        var id: UUID { clip.id }
    }

    private var items: [Item] {
        studio.clips.compactMap { clip in studio.mediaLibrary[clip.sourceAssetID].map { Item(clip: clip, asset: $0) } }
    }

    /// Each item's average colour as its tile shows it now, for the colour strip.
    private var colours: [UUID: SIMD3<Double>] {
        var result: [UUID: SIMD3<Double>] = [:]
        for item in items { if let tile = ui.tiles.tile(for: item.clip, item.asset) { result[item.id] = tile.average } }
        return result
    }

    /// The same with the saved grades, so groups and marks stay where they are while a style is tried or a change
    /// is previewed.
    private var savedColours: [UUID: SIMD3<Double>] {
        var result: [UUID: SIMD3<Double>] = [:]
        for item in items {
            if let tile = ui.tiles.savedTile(for: item.clip, item.asset) ?? ui.tiles.tile(for: item.clip, item.asset) {
                result[item.id] = tile.average
            }
        }
        return result
    }

    /// Groups by colour alone, before matched pixels join them.
    private var colourGroups: [[UUID]] {
        let order = items.map(\.id)
        return ui.overviewGroups ? OverviewGroups.groups(order, colours: savedColours) : [order]
    }

    private var groups: [[UUID]] {
        OverviewGroups.merged(colourGroups, links: Set(ui.matchedOdd.map { Array($0.links.keys) } ?? []))
    }

    func marks(_ item: Item, odd: Set<UUID>) -> [Mark] {
        var marks: [Mark] = []
        if studio.ungradedClipIDs.contains(item.id) { marks.append(.ungraded) }
        if video.controlDrafts[item.id] != nil || (studio.clip?.id == item.id && studio.draft != nil) { marks.append(.unsaved) }
        if ui.tiles.failure(for: item.clip, item.asset) == "Original not found" { marks.append(.missing) }
        if odd.contains(item.id) { marks.append(.odd) }
        if ui.tidy?.blurred.contains(item.id) == true { marks.append(.blurred) }
        if ui.tidy?.copies[item.id] != nil { marks.append(.nearCopy) }
        return marks
    }

    var body: some View {
        let groups = self.groups, colours = self.colours
        let odd = MatchedOddOnes.marks(groups: groups, colours: savedColours, matched: ui.matchedOdd)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        VStack(spacing: 0) {
            toolbar(odd: odd, groups: groups)
            Divider()
            if ui.evenOutTask != nil || ui.evenOut != nil {
                evenOutBar
                Divider()
            }
            if ui.together != nil {
                AdjustTogetherBar(studio: studio)
                Divider()
            }
            if let style = ui.triedStyle {
                triedStyleBar(style)
                Divider()
            }
            if ui.tidyTask != nil || ui.tidy != nil {
                tidyBar
                Divider()
            }
            if ui.overviewCompare, comparing.count >= 2 {
                CompareTiles(studio: studio, items: comparing)
            } else {
                ColourStrip(order: items.map(\.id), colours: colours, selected: ui.media.ids(in: studio)) { id in
                    ui.media.click(id, in: studio, order: items.map(\.id), modifiers: [])
                    ui.overviewScrollTarget = id
                }
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(groups.enumerated()), id: \.offset) { number, group in
                                let shown = group.compactMap { byID[$0] }.filter { item in
                                    ui.overviewFilter.map { marks(item, odd: odd).contains($0) } ?? true
                                }
                                if !shown.isEmpty {
                                    if groups.count > 1 {
                                        Text("Group \(number + 1) · \(group.count)").font(Desk.micro).foregroundStyle(Desk.muted)
                                    }
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: ui.overviewTileWidth), spacing: 10)], spacing: 10) {
                                        ForEach(shown) { item in
                                            OverviewTile(studio: studio, item: item, marks: marks(item, odd: odd),
                                                         selected: ui.media.ids(in: studio).contains(item.id),
                                                         order: items.map(\.id))
                                                .id(item.id)
                                        }
                                    }
                                }
                            }
                        }.padding(14)
                    }
                    .onChange(of: ui.overviewScrollTarget) { _, id in
                        guard let id else { return }
                        withAnimation { proxy.scrollTo(id, anchor: .center) }
                        ui.overviewScrollTarget = nil
                    }
                }
                .gesture(MagnifyGesture().onChanged { value in
                    let start = dragStart ?? ui.overviewTileWidth
                    dragStart = start
                    ui.overviewTileWidth = min(420, max(110, start * value.magnification))
                }.onEnded { _ in dragStart = nil })
            }
        }
        .background(Desk.base)
        .task(id: oddInputs(colourGroups)) { await measureOddOnes(colourGroups) }
    }

    /// Changes whenever a group or a photo's tile does.
    private func oddInputs(_ groups: [[UUID]]) -> Int {
        var hasher = Hasher()
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        for group in groups {
            hasher.combine(group.count)
            for id in group {
                guard let item = byID[id], item.asset.mediaKind == .still, ui.tiles.tile(for: item.clip, item.asset) != nil else { continue }
                hasher.combine(ui.tiles.key(item.clip, item.asset))
            }
        }
        return hasher.finalize()
    }

    /// Measures the photos' tiles against their neighbours a moment after the tiles stop changing.
    private func measureOddOnes(_ groups: [[UUID]]) async {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        let photos = items.compactMap { item -> MatchedOddOnes.Photo? in
            guard item.asset.mediaKind == .still, let picture = ui.tiles.tile(for: item.clip, item.asset)?.graded.first else { return nil }
            return MatchedOddOnes.Photo(id: item.id, key: ui.tiles.key(item.clip, item.asset), picture: picture)
        }
        let known = ui.oddPairs
        let result = await Task.detached(priority: .utility) { MatchedOddOnes.measure(photos, groups: groups, known: known) }.value
        guard !Task.isCancelled else { return }
        if ui.oddPairs.count > 20_000 { ui.oddPairs = [:] }
        ui.oddPairs.merge(result.pairs) { _, new in new }
        ui.matchedOdd = result
    }

    private var busy: Bool { ui.overviewBusy }

    private var comparing: [Item] {
        let ids = ui.media.ids(in: studio)
        return Array(items.filter { ids.contains($0.id) }.prefix(4))
    }

    private func toolbar(odd: Set<UUID>, groups: [[UUID]]) -> some View {
        @Bindable var ui = ui
        let selected = ui.media.selected(in: studio).count
        return HStack(spacing: 10) {
            Text("Overview").font(.system(size: 14, weight: .semibold)).fixedSize()
            Text("\(items.count) items").font(.callout).foregroundStyle(Desk.muted).fixedSize()
            if !odd.isEmpty {
                Button("\(odd.count) don’t fit") { ui.overviewFilter = .odd }.buttonStyle(.plain).foregroundStyle(Desk.accent).fixedSize()
                    .help("Show only the photos whose light or colour is far from the rest of their group")
            }
            Spacer()
            if ui.overviewCompare {
                Button("Back to All") { ui.overviewCompare = false }.buttonStyle(DeskButton())
            } else {
                // Everything when there is room; the less-used controls move into More as the window narrows.
                ViewThatFits(in: .horizontal) {
                    controls(.wide, selected: selected, groups: groups)
                    controls(.medium, selected: selected, groups: groups)
                    controls(.narrow, selected: selected, groups: groups)
                }
                .layoutPriority(1)
            }
            Toggle(ui.tiles.proposals.isEmpty ? "Originals" : "As Now", isOn: $ui.holdingOriginal).toggleStyle(.button).fixedSize()
                .help(ui.tiles.proposals.isEmpty ? "Show the originals. Holding \\ does the same."
                      : "Show the photos as they are now, without the proposed change. Holding \\ does the same.")
            Menu("Export") {
                Button("Export Selected…") { ui.media.sheet = .export }.disabled(!ui.media.allowsBatch(in: studio))
                Button("Export Sheet as Picture…") { exportSheet() }.disabled(items.isEmpty)
            }.fixedSize()
            Button { ui.showsOverview = false } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).help("Close the Overview (G)").accessibilityLabel("Close Overview")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private enum ToolbarWidth { case wide, medium, narrow }

    private func controls(_ width: ToolbarWidth, selected: Int, groups: [[UUID]]) -> some View {
        @Bindable var ui = ui
        return HStack(spacing: 10) {
            if width == .wide {
                filterPicker
            } else {
                filterPicker.labelsHidden().help("Show")
            }
            if width == .wide {
                Toggle("Group by scene", isOn: $ui.overviewGroups).toggleStyle(.checkbox).fixedSize()
                    .help("Group photos of one scene: similar light, or the same things seen in neighbouring photos")
            }
            Slider(value: $ui.overviewTileWidth, in: 110...420).frame(width: width == .wide ? 110 : 80)
                .accessibilityLabel("Tile size").help("Tile size. Pinch or ⌘-scroll also works.")
            if width != .narrow {
                Button("Adjust Together") { adjustTogether() }
                    .buttonStyle(DeskButton()).fixedSize().disabled(selected < 2 || busy)
                    .help("Sliders that change every selected photo at once, each from its own grade")
                Button("Even Out") { startEvenOut(groups: groups) }
                    .buttonStyle(DeskButton()).fixedSize().disabled(selected < 1 || busy)
                    .help("The selected photos look right: move the rest of their groups towards them in exposure, warmth and tint")
            }
            if width == .wide {
                Button("Tidy Up") { startTidy() }
                    .buttonStyle(DeskButton()).fixedSize().disabled(ui.tidyTask != nil || items.isEmpty)
                    .help("Find photos that look blurred and near copies of another photo. It only suggests; nothing is removed.")
                styleMenu.fixedSize()
                    .help(studio.styles.isEmpty ? "Save or learn a style first, under Style."
                          : "Show a style on every photo here, to choose a look by its effect on the whole set. Nothing is saved.")
            }
            if width != .narrow {
                Button("Compare \(min(selected, 4))") { ui.overviewCompare = true }
                    .buttonStyle(DeskButton()).fixedSize().disabled(selected < 2)
                    .help("Show two to four selected items large, side by side (⌘-click to select)")
            }
            if width != .wide {
                Menu {
                    if width == .narrow {
                        Button("Adjust Together") { adjustTogether() }.disabled(selected < 2 || busy)
                        Button("Even Out") { startEvenOut(groups: groups) }.disabled(selected < 1 || busy)
                        Button("Compare \(min(selected, 4))") { ui.overviewCompare = true }.disabled(selected < 2)
                        Divider()
                    }
                    Toggle("Group by Scene", isOn: $ui.overviewGroups)
                    Button("Tidy Up") { startTidy() }.disabled(ui.tidyTask != nil || items.isEmpty)
                    styleMenu
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuIndicator(.hidden).fixedSize().accessibilityLabel("More").help("More")
            }
        }
    }

    private var filterPicker: some View {
        @Bindable var ui = ui
        return Picker("Show", selection: $ui.overviewFilter) {
            Text("Everything").tag(Mark?.none)
            ForEach(Mark.allCases) { mark in Label(mark.rawValue, systemImage: mark.symbol).tag(Mark?.some(mark)) }
        }.fixedSize().accessibilityLabel("Show")
    }

    private var styleMenu: some View {
        Menu("Try a Style") {
            ForEach(studio.styles) { style in Button(style.name) { tryStyle(style) } }
        }
        .disabled(studio.styles.isEmpty || (busy && ui.triedStyle == nil))
    }

    private func adjustTogether() {
        ui.together = studio.startTogether(ui.media.ids(in: studio))
    }

    private var evenOutBar: some View {
        HStack(spacing: 10) {
            if let proposal = ui.evenOut {
                Image(systemName: "circle.lefthalf.filled").foregroundStyle(Desk.accent)
                Text(Self.summary(proposal)).font(.callout)
                if let note = Self.leftOut(proposal) {
                    Text(note).font(.callout).foregroundStyle(Desk.muted).lineLimit(1).help(note)
                }
                Spacer()
                Button("Discard") { discardEvenOut() }.buttonStyle(DeskButton()).keyboardShortcut(.cancelAction)
                Button("Keep") {
                    _ = studio.keepEvenOut(proposal)
                    discardEvenOut()
                }.buttonStyle(DeskButton(primary: true)).disabled(proposal.recipes.isEmpty)
            } else {
                ProgressView().controlSize(.small)
                Text("Measuring the photos…").font(.callout)
                Spacer()
                Button("Cancel") { discardEvenOut() }.buttonStyle(DeskButton())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Desk.raised)
    }

    static func summary(_ proposal: EvenOutProposal) -> String {
        let count = proposal.recipes.count
        guard count > 0 else {
            return proposal.unmatched.isEmpty ? "These photos are already even." : "Nothing to even out that can be told apart from the subject."
        }
        return "Even Out would move \(count) photo\(count == 1 ? "" : "s"). Hold \\ to see them as they are now."
    }

    static func leftOut(_ proposal: EvenOutProposal) -> String? {
        func names(_ list: [String]) -> String {
            list.prefix(3).joined(separator: ", ") + (list.count > 3 ? " and \(list.count - 3) more" : "")
        }
        var parts: [String] = []
        if !proposal.unmatched.isEmpty { parts.append("Share nothing with their neighbours, so left as they are: \(names(proposal.unmatched))") }
        if !proposal.skipped.isEmpty { parts.append("Left out: \(names(proposal.skipped))") }
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    /// The selected photos stay; the other photos in their groups, or in the project when groups are off, move.
    private func startEvenOut(groups: [[UUID]]) {
        let selected = ui.media.ids(in: studio)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var chosen: [(clip: ClipRecord, asset: AssetRecord, fixed: Bool, group: Int)] = []
        for (number, group) in groups.enumerated() where group.contains(where: selected.contains) {
            for id in group { if let item = byID[id] { chosen.append((item.clip, item.asset, selected.contains(id), number)) } }
        }
        guard let library = studio.coordinator.map(Studio.SourceLibrary.init) else { return }
        ui.evenOutTask = Task { [ui, studio] in
            do {
                let proposal = try await EvenOutMeasure.propose(chosen, library: library)
                try Task.checkCancellation()
                ui.evenOut = proposal
                ui.tiles.proposals = proposal.recipes
            } catch is CancellationError {
            } catch {
                studio.error = error.localizedDescription
            }
            ui.evenOutTask = nil
        }
    }

    private func triedStyleBar(_ style: StyleRecord) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "paintpalette").foregroundStyle(Desk.accent)
            Text("Showing “\(style.name)” on every photo, as it was learned. Hold \\ to see them as they are now.").font(.callout)
            Spacer()
            Button("Stop") { stopTryingStyle() }.buttonStyle(DeskButton()).keyboardShortcut(.cancelAction)
            Button("Use on Selected…") {
                ui.media.batchStyle = style.id
                ui.media.batchStyleAdapts = false
                stopTryingStyle()
                ui.media.sheet = .apply
            }
            .buttonStyle(DeskButton(primary: true)).disabled(!ui.media.allowsBatch(in: studio))
            .help("Opens Apply to Selected with this style. ⌘-click tiles to select them.")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Desk.raised)
    }

    private var tidyBar: some View {
        HStack(spacing: 10) {
            if let tidy = ui.tidy {
                Image(systemName: "sparkles").foregroundStyle(Desk.accent)
                Text(TidyMeasure.summary(tidy)).font(.callout)
                Spacer()
                if !tidy.blurred.isEmpty && !tidy.copies.isEmpty {
                    Button("Show Blurred") { ui.overviewFilter = .blurred }.buttonStyle(DeskButton())
                    Button("Show Near Copies") { ui.overviewFilter = .nearCopy }.buttonStyle(DeskButton())
                } else if !tidy.marked.isEmpty {
                    Button("Show Them") { ui.overviewFilter = tidy.blurred.isEmpty ? .nearCopy : .blurred }
                        .buttonStyle(DeskButton())
                }
                if !tidy.marked.isEmpty {
                    Button("Select Them") { selectTidy(tidy) }.buttonStyle(DeskButton())
                        .help("Selects them, so you can look closer, compare or remove them (⌘⌫)")
                }
                Button("Done") { stopTidy() }.buttonStyle(DeskButton()).keyboardShortcut(.cancelAction)
            } else {
                ProgressView().controlSize(.small)
                Text("Looking at the photos… \(ui.tidyProgress) of \(items.filter { $0.asset.mediaKind == .still }.count)").font(.callout)
                Spacer()
                Button("Cancel") { stopTidy() }.buttonStyle(DeskButton())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Desk.raised)
    }

    private func startTidy() { ui.startTidy(studio) }

    private func stopTidy() { ui.stopTidy() }

    private func selectTidy(_ tidy: TidyResult) {
        let order = items.map(\.id).filter(tidy.marked.contains)
        guard let first = order.first else { return }
        ui.media.click(first, in: studio, order: items.map(\.id), modifiers: [])
        for id in order.dropFirst() { ui.media.click(id, in: studio, order: items.map(\.id), modifiers: .command) }
    }

    private func tryStyle(_ style: StyleRecord) { ui.tryStyle(style, studio: studio) }

    private func stopTryingStyle() { ui.stopTryingStyle() }

    private func discardEvenOut() {
        ui.evenOutTask?.cancel()
        ui.evenOutTask = nil
        ui.evenOut = nil
        ui.tiles.proposals = [:]
    }

    /// Every tile on one picture, six to a row, with names under them.
    private func exportSheet() {
        let tiles = items.compactMap { item -> (String, CGImage)? in
            guard let tile = ui.tiles.tile(for: item.clip, item.asset), let first = tile.graded.first else { return nil }
            return (item.asset.name, ui.holdingOriginal ? (tile.original.first ?? first) : first)
        }
        guard !tiles.isEmpty else { studio.error = "The tiles are still being made. Try again in a moment."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        panel.nameFieldStringValue = "\(studio.project?.name ?? "Overview") sheet.jpg"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ContactSheet.write(tiles, to: url)
            studio.status = "Saved the sheet of \(tiles.count) items."
        } catch {
            studio.error = error.localizedDescription
        }
    }
}

/// One photo or video in the Overview. Click selects, ⌘-click adds, double-click opens it.
struct OverviewTile: View {
    @Bindable var studio: Studio
    let item: OverviewView.Item
    let marks: [OverviewView.Mark]
    let selected: Bool
    let order: [UUID]
    @Environment(WorkspaceUI.self) private var ui

    var body: some View {
        let tile = ui.tiles.tile(for: item.clip, item.asset)
        let pictures = ui.holdingOriginal ? ui.tiles.before(for: item.clip, item.asset) : tile?.graded
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                Rectangle().fill(Desk.raised)
                if let pictures, !pictures.isEmpty {
                    HStack(spacing: 1) {
                        ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
                            Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        }
                    }
                } else if let failure = ui.tiles.failure(for: item.clip, item.asset) {
                    Label(failure, systemImage: "questionmark.folder").font(.caption).foregroundStyle(Desk.muted)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .aspectRatio(item.asset.mediaKind == .video ? 2.6 : 1.4, contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? Desk.accent : .clear, lineWidth: 2))
            HStack(spacing: 4) {
                Image(systemName: item.asset.mediaKind == .video ? "film" : "photo").font(Desk.micro).foregroundStyle(Desk.muted)
                Text(item.asset.name).font(.caption).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                ForEach(marks) { mark in
                    Image(systemName: mark.symbol).font(.caption).foregroundStyle(mark == .odd ? Desk.accent : Desk.muted)
                        .help(mark.rawValue).accessibilityLabel(mark.rawValue)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            studio.selectClip(item.id)
            ui.showsOverview = false
        }
        .onTapGesture { ui.media.click(item.id, in: studio, order: order) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.asset.name)\(marks.isEmpty ? "" : ", " + marks.map(\.rawValue).joined(separator: ", "))")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .task(id: "\(ui.tiles.key(item.clip, item.asset)) \(ui.tiles.generation)") {
            await ui.tiles.load(item.clip, item.asset, from: studio.coordinator.map(Studio.SourceLibrary.init))
        }
    }
}

/// Two to four items large, at the same size, for the middle distance.
struct CompareTiles: View {
    @Bindable var studio: Studio
    let items: [OverviewView.Item]
    @Environment(WorkspaceUI.self) private var ui

    var body: some View {
        let columns = items.count <= 2 ? items.count : 2
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(items[start..<min(items.count, start + columns)]) { item in
                        let edge = GradedTiles.largeEdge
                        let tile = ui.tiles.tile(for: item.clip, item.asset, edge: edge)
                        VStack(spacing: 4) {
                            ZStack {
                                Desk.raised
                                if let picture = (ui.holdingOriginal ? ui.tiles.before(for: item.clip, item.asset, edge: edge) : tile?.graded)?.first {
                                    Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit)
                                } else {
                                    ProgressView()
                                }
                            }
                            Text(item.asset.name).font(.caption).lineLimit(1)
                        }
                        .onTapGesture(count: 2) {
                            studio.selectClip(item.id)
                            ui.showsOverview = false
                        }
                        .task(id: "\(ui.tiles.key(item.clip, item.asset, edge: edge)) \(ui.tiles.generation)") {
                            await ui.tiles.load(item.clip, item.asset, from: studio.coordinator.map(Studio.SourceLibrary.init), edge: edge)
                        }
                    }
                }
            }
        }.padding(10)
    }
}

/// One bar for each item in its average colour, so a warm one in a cool set shows at once. Click a bar to go there.
struct ColourStrip: View {
    let order: [UUID]
    let colours: [UUID: SIMD3<Double>]
    let selected: Set<UUID>
    let choose: (UUID) -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(max(1, order.count))
            HStack(spacing: 0) {
                ForEach(order, id: \.self) { id in
                    let colour = colours[id].map(OverviewColour.rgb)
                    Rectangle()
                        .fill(colour.map { Color(red: $0.x, green: $0.y, blue: $0.z) } ?? Desk.raised)
                        .frame(width: width)
                        .overlay(alignment: .bottom) {
                            if selected.contains(id) { Rectangle().fill(Desk.accent).frame(height: 3) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { choose(id) }
                }
            }
        }
        .frame(height: 22)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .accessibilityElement()
        .accessibilityLabel("Colour strip of \(order.count) items")
    }
}

/// The Overview drawn as one picture.
enum ContactSheet {
    static func write(_ tiles: [(name: String, image: CGImage)], to url: URL) throws {
        let columns = min(6, tiles.count), cell = 320, label = 26, gap = 12
        let rows = (tiles.count + columns - 1) / columns
        let width = columns * (cell + gap) + gap, height = rows * (cell + label + gap) + gap
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ContractError.invalid("The sheet couldn't be drawn.")
        }
        context.setFillColor(CGColor(gray: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (index, tile) in tiles.enumerated() {
            let column = index % columns, row = index / columns
            let x = gap + column * (cell + gap), top = height - gap - row * (cell + label + gap)
            let scale = min(Double(cell) / Double(tile.image.width), Double(cell) / Double(tile.image.height))
            let w = Double(tile.image.width) * scale, h = Double(tile.image.height) * scale
            context.draw(tile.image, in: CGRect(x: Double(x) + (Double(cell) - w) / 2, y: Double(top - cell) + (Double(cell) - h) / 2,
                                                width: w, height: h))
            let text = NSAttributedString(string: String(tile.name.prefix(40)),
                                          attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.85, alpha: 1)])
            let line = CTLineCreateWithAttributedString(text)
            context.textPosition = CGPoint(x: x, y: top - cell - 18)
            CTLineDraw(line, context)
        }
        guard let image = context.makeImage() else { throw ContractError.invalid("The sheet couldn't be drawn.") }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ContractError.invalid("The sheet couldn't be saved.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ContractError.invalid("The sheet couldn't be saved.") }
        try (data as Data).write(to: url, options: .atomic)
    }
}

extension WorkspaceUI {
    /// Even Out, Adjust Together or a style is being tried; only one change is shown on the tiles at a time.
    var overviewBusy: Bool { evenOutTask != nil || evenOut != nil || together != nil || triedStyle != nil }

    /// Shows a style on every tile, as it was learned. Nothing is saved.
    func tryStyle(_ style: StyleRecord, studio: Studio) {
        do {
            tiles.proposals = try studio.styleProposals(style, for: studio.clips.filter { studio.mediaLibrary[$0.sourceAssetID] != nil })
            triedStyle = style
        } catch {
            studio.error = error.localizedDescription
        }
    }

    func stopTryingStyle() {
        triedStyle = nil
        tiles.proposals = [:]
    }
}
