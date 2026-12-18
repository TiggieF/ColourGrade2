import Foundation
import ThemeGradeContracts
import ThemeGradePersistence

enum MatchIntensity: String, CaseIterable, Identifiable {
    case subtle = "Subtle"
    case balanced = "Balanced"
    case strong = "Strong"
    var id: Self { self }

    var strength: Double {
        switch self {
        case .subtle: 0.4
        case .balanced: 0.7
        case .strong: 1
        }
    }
}

extension Studio {
    func selectIntensity(_ option: MatchIntensity) {
        guard !isBusy, primaryReference != nil, shownStrength != option.strength else { return }
        setMatchStrength(option.strength)
        finishStrengthChange()
    }

    /// Selection order is durable. The first item drives offline fitting and the
    /// remaining items retain their own options and exact source-frame bindings.
    func saveReferenceSelection(_ inputs: [ReferenceInput], appending: Bool,
                                project: ProjectRecord, state: ProjectCoordinator) throws {
        let retained = try appending ? savedReferenceInputs(project: project, state: state) : []
        guard inputs.count + retained.count <= ProjectCoordinator.referenceLimit else {
            throw ContractError.invalid("Remove a reference before adding another. You can keep up to six.")
        }
        _ = try state.setReferenceSelection(projectID: project.id, expectedRevision: project.revision,
                                            references: inputs + retained)
    }

    func savedReferenceInputs(project: ProjectRecord, state: ProjectCoordinator,
                              updating optionsID: UUID? = nil) throws -> [ReferenceInput] {
        try state.referenceSelection(projectID: project.id).map { item in
            ReferenceInput(id: item.id, sourceAssetID: item.sourceAssetID,
                           imagePNG: try state.artifact(digest: item.imageDigest),
                           width: item.width, height: item.height,
                           facets: item.id == optionsID ? facets.map(\.rawValue).sorted() : item.facets,
                           strength: item.id == optionsID ? strength : item.strength, sampleIndex: item.sampleIndex)
        }
    }

    func selectReference(_ id: UUID) {
        guard primaryReference?.id != id else { return }
        changeReference(id, removing: false)
    }

    func removeSelectedReference() {
        guard let id = primaryReference?.id else { return }
        if selectedReferences.count == 1 { removeReference() }
        else { changeReference(id, removing: true) }
    }

    private func changeReference(_ id: UUID, removing: Bool) {
        guard !isBusy, let project else { return }
        perform { state in
            var inputs = try savedReferenceInputs(project: project, state: state)
            guard let index = inputs.firstIndex(where: { $0.id == id }) else {
                throw ContractError.invalid("This reference is no longer in the selection.")
            }
            let chosen = inputs.remove(at: index)
            if !removing { inputs.insert(chosen, at: 0) }
            try saveReferenceSelection(inputs, appending: false, project: project, state: state)
            try refreshSavedReference()
            status = removing ? "Reference removed" : "Reference selected for matching"
        }
    }
}
