import CoreGraphics
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

/// An added area that has no adjustment yet (N18).
struct PendingArea {
    let id: UUID
    let name: String
    var area: PhotoArea
    var plane: MaskPlane
}

/// A saved area while its shape changes. Letting go saves it.
struct MovingArea {
    let id: UUID
    var area: PhotoArea
    var plane: MaskPlane
}

struct AreaSearch {
    let id: UUID
    let label: String
    let task: Task<Void, Never>
}

/// One row of the area list.
struct AreaItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let kind: PhotoArea.Kind?
    let isPending: Bool

    var symbol: String { kind?.symbol ?? "rectangle.dashed" }
}

extension PhotoArea.Kind {
    var title: String {
        switch self {
        case .sky: "Sky"
        case .subject: "Subject"
        case .person: "Person"
        case .background: "Background"
        case .line: "Fading Line"
        case .oval: "Oval"
        }
    }

    var symbol: String {
        switch self {
        case .sky: "cloud.sun"
        case .subject: "camera.macro"
        case .person: "person"
        case .background: "person.and.background.dotted"
        case .line: "square.bottomhalf.filled"
        case .oval: "circle.dashed"
        }
    }

    /// What to say when the photo doesn't have it.
    var missing: String {
        switch self {
        case .sky: "No clear sky found in this photo. Add a Fading Line and drag it over the part you want."
        case .person: "No person found in this photo. Try Subject, or draw an Oval."
        case .subject, .background: "No clear subject found in this photo. Draw an Oval around the part you want."
        case .line, .oval: ""
        }
    }
}

extension Studio {
    static let areaLimit = 8

    /// The photo's areas in the order they apply, then one that was added and has no adjustment yet.
    var areaItems: [AreaItem] {
        let saved = ((draft ?? recipe)?.localLayers ?? []).enumerated().map { index, layer -> AreaItem in
            let details = try? savedArea(layer.maskRevisionDigest)
            return AreaItem(id: layer.id, name: details?.label ?? "Area \(index + 1)", kind: details?.area?.kind, isPending: false)
        }
        guard let pendingArea else { return saved }
        return saved + [AreaItem(id: pendingArea.id, name: pendingArea.name, kind: pendingArea.area.kind, isPending: true)]
    }

    var selectedArea: AreaItem? { areaItems.first { $0.id == selectedAreaID } }

    /// The chosen area as it is now, for the tint, the handles and the shape controls.
    var shownArea: (area: PhotoArea?, plane: MaskPlane)? {
        guard let selectedAreaID else { return nil }
        if let pendingArea, pendingArea.id == selectedAreaID { return (pendingArea.area, pendingArea.plane) }
        if let movingArea, movingArea.id == selectedAreaID { return (movingArea.area, movingArea.plane) }
        return selectedLayer.flatMap { try? savedArea($0.maskRevisionDigest) }.map { ($0.area, $0.plane) }
    }

    var selectedLayer: LocalLayerV1? { (draft ?? recipe)?.localLayers.first { $0.id == selectedAreaID } }

    /// Why an area can't be added or reshaped now, or nil.
    var areaUnavailableReason: String? {
        if photo == nil || preview == nil || recipe == nil { return "Open a photo first." }
        if pendingStillRegionFit != nil || isPreviewing { return "Keep or discard the version you’re previewing first." }
        if isBusy { return "Wait for the current task to finish, or cancel it in the status bar." }
        return nil
    }

    var addAreaUnavailableReason: String? {
        if let areaUnavailableReason { return areaUnavailableReason }
        if areaSearch != nil { return "Looking at the photo…" }
        return (recipe?.localLayers.count ?? 0) >= Self.areaLimit ? "A photo can have up to \(Self.areaLimit) areas." : nil
    }

    /// The chosen area's shape can change: it describes how it was made, and what it needs was found in this photo.
    var canReshapeArea: Bool {
        guard areaUnavailableReason == nil, let area = shownArea?.area, !areaTouchesProtection else { return false }
        return area.needs.isEmpty || (try? foundPlanes(for: area)) != nil
    }

    /// Protection keeps its look, so an area saved before its overlap was protected can't change until that is removed.
    var areaTouchesProtection: Bool {
        guard let layer = selectedLayer, recipe?.localLayers.contains(where: { $0.id == layer.id }) == true else { return false }
        return (try? touchesProtection(layer.maskRevisionDigest)) ?? false
    }

    // MARK: - Choosing and adding

    func selectArea(_ id: UUID?) {
        guard id != selectedAreaID else { return }
        commitDraft()
        stopMovingArea()
        selectedAreaID = id
        areaNotice = nil
        showsAreaTint = id != nil
        // What a saved area was made from isn't kept in memory, so look again before its shape is changed.
        if let area = shownArea?.area, !area.needs.isEmpty, foundAreasHere == nil, areaUnavailableReason == nil {
            search(label: "Looking at the photo…") {}
        }
    }

    /// Adds an area to the open photo. Nothing is saved until one of its adjustments changes.
    @discardableResult
    func addArea(_ kind: PhotoArea.Kind) -> Task<Void, Never>? {
        if let reason = addAreaUnavailableReason { areaNotice = reason; return nil }
        commitDraft()
        stopMovingArea()
        areaNotice = nil
        let area = Self.startingArea(kind)
        guard !area.needs.isEmpty, foundAreasHere == nil else { begin(area); return nil }
        let label = kind == .background ? "Looking for the subject…" : "Looking for the \(kind.title.lowercased())…"
        return search(label: label) { [weak self] in self?.begin(area) }
    }

    /// A line starts full at the top edge and ends half way down, the way a graduated filter darkens a sky.
    static func startingArea(_ kind: PhotoArea.Kind) -> PhotoArea {
        switch kind {
        case .line: PhotoArea(kind: .line, start: MaskPoint(x: 0.5, y: 0.08), end: MaskPoint(x: 0.5, y: 0.55))
        case .oval: PhotoArea(kind: .oval, start: MaskPoint(x: 0.5, y: 0.5), end: MaskPoint(x: 0.75, y: 0.75))
        default: PhotoArea(kind: kind)
        }
    }

    private func begin(_ area: PhotoArea) {
        do {
            guard try foundPlanes(for: area) != nil else { areaNotice = area.kind.missing; return }
            let plane = try plane(for: area)
            guard plane.share > 0 else {
                areaNotice = "\(area.kind.title) is fully inside a protected area, so there is nothing to grade."
                return
            }
            let pending = PendingArea(id: UUIDv7.make(), name: freeName(area.kind.title), area: area, plane: plane)
            pendingArea = pending
            selectedAreaID = pending.id
            showsAreaTint = true
            bypass = false
            if viewerMode != .result { viewerMode = .result }
            status = "Added \(pending.name). Move a slider to grade it."
        } catch { self.error = error.localizedDescription }
    }

    private func freeName(_ title: String) -> String {
        let taken = Set(areaItems.filter { !$0.isPending }.map(\.name))
        guard taken.contains(title) else { return title }
        return (2...Self.areaLimit + 1).map { "\(title) \($0)" }.first { !taken.contains($0) } ?? title
    }

    // MARK: - Adjusting

    /// The open recipe, with an added area turned into a saved one the first time it is adjusted.
    func recipeForEditing() throws -> RecipeV1? {
        guard var next = draft ?? recipe else { return nil }
        guard let pending = pendingArea, pending.id == selectedAreaID else { return next }
        let saved = try saveArea(pending.area, plane: pending.plane, name: pending.name)
        next.localLayers.append(LocalLayerV1(id: pending.id, maskTrackID: saved.maskTrackID,
            maskRevisionDigest: saved.maskRevisionDigest, sourceRange: saved.sourceRange, opacity: 1, ops: .identity))
        return next
    }

    /// Changes the chosen area's adjustments or amount. `commitDraft` saves it.
    func editArea(_ update: (inout LocalLayerV1) -> Void) {
        guard let id = selectedAreaID else { return }
        if areaTouchesProtection { return }
        showsAreaTint = false
        change { next in
            guard let index = next.localLayers.firstIndex(where: { $0.id == id }) else { return }
            update(&next.localLayers[index])
        }
    }

    func resetArea() {
        guard let layer = selectedLayer, layer.ops != .identity || layer.opacity != 1 else { return }
        editArea { $0.ops = .identity; $0.opacity = 1 }
        commitDraft(label: "Reset")
    }

    func removeArea(_ id: UUID) {
        if pendingArea?.id == id {
            pendingArea = nil
            if selectedAreaID == id { selectedAreaID = nil }
            return
        }
        commitDraft()
        guard var next = recipe, let layer = next.localLayers.first(where: { $0.id == id }) else { return }
        if (try? touchesProtection(layer.maskRevisionDigest)) == true { areaNotice = Self.protectedAreaNotice; return }
        let name = areaItems.first { $0.id == id }?.name ?? "area"
        next.localLayers.removeAll { $0.id == id }
        selectedAreaID = nil
        commit(next, label: "Remove \(name)")
    }

    static let protectedAreaNotice =
        "This area overlaps a protected part of the photo, so it can’t change. Remove that protection first, or undo it."

    func areaVersionLabel(_ label: String) -> String { selectedArea.map { "\($0.name) · \(label)" } ?? label }

    // MARK: - Reshaping

    /// Follows a handle or a shape control. The photo shows the change; `commitAreaShape` saves it.
    func reshapeArea(_ update: (inout PhotoArea) -> Void) {
        guard canReshapeArea, var area = shownArea?.area, let id = selectedAreaID else { return }
        update(&area)
        guard area.isValid else { return }
        do {
            let plane = try plane(for: area)
            if pendingArea?.id == id {
                pendingArea?.area = area
                pendingArea?.plane = plane
                return
            }
            if draft != nil { commitDraft() }
            movingArea = MovingArea(id: id, area: area, plane: plane)
            try renderViewer()
        } catch { self.error = error.localizedDescription }
    }

    func commitAreaShape() {
        guard let moving = movingArea, var next = recipe,
              let index = next.localLayers.firstIndex(where: { $0.id == moving.id }) else { return }
        perform { _ in
            let before = try savedArea(next.localLayers[index].maskRevisionDigest)
            guard before.area != moving.area else { stopMovingArea(); return }
            guard moving.plane.share > 0 else {
                stopMovingArea()
                areaNotice = "\(before.label) would cover nothing there, so it stayed where it was."
                return
            }
            let saved = try saveArea(moving.area, plane: moving.plane, name: before.label)
            next.localLayers[index].maskTrackID = saved.maskTrackID
            next.localLayers[index].maskRevisionDigest = saved.maskRevisionDigest
            movingArea = nil
            commit(next, label: "\(before.label) · Shape")
        }
    }

    /// One change that is complete at once, such as Invert.
    func setAreaShape(_ update: @escaping (inout PhotoArea) -> Void) {
        guard var area = shownArea?.area else { return }
        update(&area)
        let apply: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            guard (try? self.foundPlanes(for: area)) != nil else {
                self.areaNotice = area.needs.first?.missing
                return
            }
            self.areaNotice = nil
            self.reshapeArea(update)
            self.commitAreaShape()
        }
        if area.needs.isEmpty || foundAreasHere != nil { apply() } else { search(label: "Looking at the photo…", then: apply) }
    }

    private func stopMovingArea() {
        guard movingArea != nil else { return }
        movingArea = nil
        perform { _ in try renderViewer() }
    }

    // MARK: - Pixels

    /// The layers to draw while an area has unsaved changes, or nil when the saved ones are right.
    func liveAreaLayers(for chosen: RecipeV1) throws -> [ResolvedLocalColorLayer]? {
        guard let recipe, chosen == draft ?? recipe, movingArea != nil || chosen.localLayers != recipe.localLayers else { return nil }
        return try chosen.localLayers.map { layer in
            let moved = movingArea.flatMap { $0.id == layer.id ? $0.plane : nil }
            let plane = try moved ?? savedArea(layer.maskRevisionDigest).plane
            return try ResolvedLocalColorLayer(operations: layer.ops, opacity: layer.opacity, maskWidth: plane.size.width,
                maskHeight: plane.size.height, maskUInt16LE: plane.littleEndianBytes, placement: layer.placement)
        }
    }

    private func saveArea(_ area: PhotoArea, plane: MaskPlane, name: String) throws -> SavedPhotoArea {
        guard let state = coordinator, let project, let clip else { throw ContractError.invalid("Open a photo first.") }
        // Saving and reviewing the area are their own commands, so read the project again even when one fails.
        defer { if let live = try? state.project(id: project.id) { self.project = live } }
        let saved = try state.savePhotoArea(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                            label: name, area: area, plane: plane)
        savedAreas[saved.maskRevisionDigest] = saved
        return saved
    }

    func savedArea(_ digest: String) throws -> SavedPhotoArea {
        if let known = savedAreas[digest] { return known }
        guard let clip, let saved = try coordinator?.photoArea(clipID: clip.id, maskRevisionDigest: digest) else {
            throw ContractError.invalid("The saved area could not be read.")
        }
        savedAreas[digest] = saved
        return saved
    }

    private func touchesProtection(_ digest: String) throws -> Bool {
        for lock in recipe?.appearanceLocks ?? [] {
            let pair = digest + lock.maskRevisionDigest
            let touches = try protectionOverlaps[pair] ?? savedArea(digest).plane.touches(savedArea(lock.maskRevisionDigest).plane)
            protectionOverlaps[pair] = touches
            if touches { return true }
        }
        return false
    }

    private var foundAreasHere: FoundAreas? {
        guard let foundAreas, foundAreas.sourceDigest == asset?.sha256 else { return nil }
        return foundAreas.areas
    }

    /// How many people were found, for the person control.
    var foundPeople: Int { foundAreasHere?.people.count ?? 0 }

    private func foundPlanes(for area: PhotoArea) throws -> [PhotoArea.Kind: MaskPlane]? {
        area.needs.isEmpty ? [:] : try foundAreasHere?.planes(for: area)
    }

    /// The area's coverage. Protected parts are left out, so they keep their look and the grade can be saved.
    private func plane(for area: PhotoArea) throws -> MaskPlane {
        guard let found = try foundPlanes(for: area) else { throw ContractError.invalid(area.kind.missing) }
        let plane = try area.plane(size: areaSize(), found: found)
        return try (recipe?.appearanceLocks ?? []).reduce(plane) { try $0.leavingOut(savedArea($1.maskRevisionDigest).plane) }
    }

    private func areaSize() throws -> MaskRasterSize {
        guard let asset else { throw ContractError.invalid("Open a photo first.") }
        return try MaskRasterSize(orientedSourceWidth: asset.width, orientedSourceHeight: asset.height)
    }

    // MARK: - Finding

    @discardableResult
    private func search(label: String, then: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard let sample = preview, let digest = asset?.sha256, let size = try? areaSize() else { return nil }
        areaSearch?.task.cancel()
        let id = UUID(), find = findAreas
        let work = Task.detached(priority: .userInitiated) {
            try find(StillMedia.displayImage(sample.rgba, width: sample.width, height: sample.height), size)
        }
        let task = Task { [weak self] in
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, self.areaSearch?.id == id else { return }
            self.areaSearch = nil
            guard self.asset?.sha256 == digest else { return }
            switch result {
            case .success(let areas):
                self.foundAreas = (digest, areas)
                then()
            case .failure(let error):
                if !(error is CancellationError) {
                    self.areaNotice = "The photo could not be searched. \(error.localizedDescription) A Fading Line or an Oval still works."
                }
            }
        }
        areaSearch = AreaSearch(id: id, label: label, task: task)
        return task
    }

    /// Called whenever the open photo or its grade is loaded again.
    func settleAreas(photoChanged: Bool) {
        if photoChanged {
            areaSearch?.task.cancel()
            areaSearch = nil
            foundAreas = nil
            savedAreas = [:]
            protectionOverlaps = [:]
            pendingArea = nil
            movingArea = nil
            selectedAreaID = nil
            areaNotice = nil
        } else if let id = selectedAreaID, pendingArea?.id != id, recipe?.localLayers.contains(where: { $0.id == id }) != true {
            selectedAreaID = nil
        }
    }
}
