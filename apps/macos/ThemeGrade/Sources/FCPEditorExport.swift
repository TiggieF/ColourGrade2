import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeFCPXML
import ThemeGradeMedia
import ThemeGradePersistence

struct FrozenEditorExport: Sendable {
    struct Occurrence: Sendable {
        let binding: FCPXMLReplacementBinding
        let source: VideoSource
        let recipe: RecipeV1
        let lut: CubeLUT?
        let geometry: VideoOutputGeometry
        let options: VideoEncodeOptions
        let localGrade: FrozenLocalGrade?
    }

    let plan: FCPXMLReturnPlan
    let occurrences: [Occurrence]
    let authorizedMediaRoots: [URL]
    let dependencyDigests: [String]

    init(timeline: FCPXMLTimeline, project: ProjectRecord, state: ProjectCoordinator,
         requestedHandles: RationalTime, lutForRecipe: (RecipeV1) throws -> CubeLUT?) throws {
        let pictures = timeline.spine.compactMap(\.picture)
        var grades: [UUID: FCPXMLReturnGrade] = [:]
        var recipes: [UUID: RecipeV1] = [:]
        var dependencies = Set<String>()
        for picture in pictures {
            let clip = try state.clip(id: picture.clipInstanceID)
            let grade = try state.grade(id: clip.workingGradeID)
            let recipe = try state.recipe(gradeID: grade.id)
            guard clip.projectID == project.id, grade.clipID == clip.id, grade.mappingID == clip.mappingID,
                  recipe.inputProfileID == .rec709, recipe.outputProfileID == .rec709 else {
                throw VideoMediaError.unsupported("A Final Cut cut needs a saved SDR Rec.709 grade for its original mapping.")
            }
            grades[clip.id] = FCPXMLReturnGrade(gradeID: grade.id, recipeSHA256: grade.recipeDigest,
                                               requestedHandles: requestedHandles)
            recipes[clip.id] = recipe
            if let lut = recipe.globalLUT { dependencies.insert(lut.sha256) }
        }
        guard let version = Int(exactly: project.revision), version > 0 else {
            throw VideoMediaError.read("The project revision cannot identify this Final Cut return.")
        }
        let plan = try FCPXMLReturnPlan(timeline: timeline, exportVersion: version, grades: grades)
        let clipsByID = Dictionary(uniqueKeysWithValues: timeline.spine.compactMap { item in
            item.picture.map { ($0.clipInstanceID, item.item) }
        })
        var inputs: [Occurrence] = []
        for binding in plan.bindings {
            guard let verified = timeline.pictureSources[binding.sourceAssetID]?.nativeSource,
                  let clip = clipsByID[binding.clipInstanceID], let recipe = recipes[binding.clipInstanceID] else {
                throw VideoMediaError.read("A Final Cut source could not be resolved from its verified media.")
            }
            let source = try verified.reading(as: state.asset(id: recipe.sourceAssetID).savedColorFormat())
            let preserveAudio = clip.attributes["srcEnable"] != "video" && source.audio != nil
            if preserveAudio && (source.audio?.supported != true || source.audio?.mixed == true) {
                throw VideoMediaError.unsupported("A Final Cut cut has an unsupported linked audio programme.")
            }
            let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                                   review: false)
            let rate = VideoStudio.exactEncoderRate(source)
            let options = VideoEncodeOptions(width: geometry.width, height: geometry.height,
                range: binding.handles.timeRange, preset: .masterProRes422HQ, preserveAudio: preserveAudio,
                expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1,
                sourcePixelFormat: source.decoderPixelFormat, contentWidth: geometry.contentWidth,
                contentHeight: geometry.contentHeight)
            let local = try recipe.hasSpatialEdits ? state.freezeLocalGrade(gradeID: binding.gradeID,
                sourceRange: binding.handles.exportRange) : nil
            if let local { dependencies.formUnion(local.dependencyDigests) }
            inputs.append(Occurrence(binding: binding, source: source, recipe: recipe, lut: try lutForRecipe(recipe),
                                     geometry: geometry, options: options, localGrade: local))
        }
        let roots = timeline.document.assets.values.compactMap { asset -> URL? in
            guard case let .authorizedLocal(_, url) = asset.originalMedia else { return nil }
            return url.deletingLastPathComponent()
        }
        self.plan = plan
        self.occurrences = inputs
        self.dependencyDigests = dependencies.sorted()
        self.authorizedMediaRoots = Set(roots).sorted { $0.path < $1.path }
    }

    func render(in stage: FCPXMLReturnBundleStage, renderer: ColorRenderer, validatingWith dtd: FCPXMLDTD,
                progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> FCPXMLPreparedReturnBundle {
        let scoped = authorizedMediaRoots.filter { $0.startAccessingSecurityScopedResource() }
        let parent = stage.destination.deletingLastPathComponent()
        let outputAccess = parent.startAccessingSecurityScopedResource()
        defer {
            for root in scoped { root.stopAccessingSecurityScopedResource() }
            if outputAccess { parent.stopAccessingSecurityScopedResource() }
        }
        var replacements: [FCPXMLRenderedReplacement] = []
        let zero = try RationalTime(ticks: 0, timescale: 1)
        for (index, input) in occurrences.enumerated() {
            try Task.checkCancellation()
            progress?(index + 1, occurrences.count)
            let name = "\(index + 1)-\(input.binding.clipInstanceID.uuidString.lowercased()).mov"
            let target = stage.mediaDirectory.appendingPathComponent(name)
            let output = try await VideoStudio.encodeVideo(source: input.source, recipe: input.recipe, renderer: renderer, lut: input.lut,
                destination: target, options: input.options, geometry: input.geometry, localGrade: input.localGrade)
            let audio = try output.audio.map { programme in
                try FCPXMLReplacementAudio(sampleRate: Int(programme.sampleRate), channels: Int(programme.channels),
                    samples: programme.samplesAppended, startRoundingDisplacement: Self.sampleDisplacement(programme.startRoundingDisplacement),
                    endRoundingDisplacement: Self.sampleDisplacement(programme.endRoundingDisplacement))
            }
            replacements.append(try FCPXMLRenderedReplacement(binding: input.binding, mediaURL: target,
                mediaSHA256: output.outputSHA256, presentationRange: RationalRange(start: zero, end: RationalTime(output.duration)),
                audio: audio))
        }
        return try await stage.prepare(plan, replacements: replacements, authorizedMediaRoots: authorizedMediaRoots, validatingWith: dtd)
    }

    private static func sampleDisplacement(_ time: CMTime) throws -> RationalTime {
        // CoreMedia carries forward the sample-boundary rounding flag when subtracting the requested time.
        // The return validator independently checks this displacement against the frozen picture and sample clocks.
        guard time.isNumeric, time.epoch == 0 else {
            throw VideoMediaError.read("The linked audio trim has an invalid sample-boundary displacement.")
        }
        return try RationalTime(ticks: time.value, timescale: time.timescale)
    }
}
