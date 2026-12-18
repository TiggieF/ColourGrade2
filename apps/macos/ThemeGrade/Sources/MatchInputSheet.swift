import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence

/// Read the pinned manifest, never a similarly named sidecar beside linked
/// media. A saved reference remains inspectable when the original is offline.
struct MatchInput {
    let asset: AssetRecord
    let development: CameraDevelopment.Record?

    private struct Manifest: Decodable {
        let camera_development: CameraDevelopment.Record?
    }

    init(library: ProjectCoordinator, asset: AssetRecord) throws {
        let bytes = try library.artifact(digest: asset.probeDigest)
        self.asset = asset
        development = try CanonicalJSON.decode(Manifest.self, from: bytes).camera_development
        if let record = development {
            try record.transform.validateRecovery()
            guard record.version == 1, record.outputSHA256 == asset.convertedPixels ?? asset.sha256,
                  record.width == asset.width, record.height == asset.height,
                  record.transform.route.isMovie == (asset.mediaKind == .video),
                  record.frameIndexSHA256 == asset.frameIndexDigest,
                  record.transformSHA256 == ContentDigest.sha256(try CanonicalJSON.encode(record.transform)) else {
                throw ContractError.invalid("The saved development does not match the imported media.")
            }
        }
    }

    var colourSpace: String { asset.profile == .sRGB ? "sRGB" : "Rec.709 · 2.4" }
}

struct MatchInputSheet: View {
    let library: ProjectCoordinator
    let source: AssetRecord
    let reference: SelectedReferenceRecord
    @Environment(\.dismiss) private var dismiss
    @State private var pair: (source: MatchInput, reference: MatchInput)?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Reference Details").font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("How each picture was prepared for matching. The reference sets the look. Photos in another colour profile, and camera files developed here, are matched from a standard (SDR) version.")
                .foregroundStyle(Desk.muted).fixedSize(horizontal: false, vertical: true)
            if let pair {
                ScrollView {
                    HStack(alignment: .top, spacing: 12) {
                        card(pair.source, title: "Source")
                        card(pair.reference, title: "Reference", selection: reference)
                    }
                }
                Text("A project bundle with its original files keeps these SDR versions. Keep camera originals and their technical LUTs if you may want to develop them again.")
                    .foregroundStyle(Desk.muted).font(.callout).fixedSize(horizontal: false, vertical: true)
            } else if let issue {
                Text(issue).foregroundStyle(.orange)
                Spacer()
            } else {
                ProgressView()
            }
        }
        .padding(22).frame(width: 700, height: 516, alignment: .topLeading)
        .background(Desk.panel)
        .onAppear {
            do {
                let target = try library.asset(id: reference.sourceAssetID)
                pair = try (MatchInput(library: library, asset: source), MatchInput(library: library, asset: target))
            } catch { issue = error.localizedDescription }
        }
    }

    private func card(_ item: MatchInput, title: String, selection: SelectedReferenceRecord? = nil) -> some View {
        let asset = item.asset
        return VStack(alignment: .leading, spacing: 9) {
            Text(title).foregroundStyle(Desk.accent).font(.headline)
            Text(asset.name).font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle)
            Text("\(asset.width) × \(asset.height) · \(item.colourSpace)").font(Desk.mono)
            if let frame = selection?.sampleIndex, let time = selection?.sourceTime {
                Text("Frame \(frame + 1) at \(time.secondsLabel)").font(Desk.mono)
            }
            if let selection {
                Text("Match sample \(selection.width) × \(selection.height) · sRGB").font(Desk.mono)
            }
            Divider()
            if let record = item.development {
                let transform = record.transform
                Text(transform.route.title).font(.callout.weight(.semibold))
                Text(transform.profile)
                Text(transform.sourceEncoding).foregroundStyle(Desk.muted)
                if let sensor = transform.sensor {
                    Text("Exposure \(sensor.exposure.formatted()) EV · As shot")
                }
                if let recovery = transform.recovery {
                    Text(recovery.summary)
                    if recovery.highlights > 0, let sensor = transform.sensor {
                        Text("RAW headroom \(recovery.extendedRange.formatted()) · Decoder highlight recovery \(sensor.processing?.highlightRecovery == true ? "on" : "unavailable")")
                            .font(.caption).foregroundStyle(Desk.muted)
                    }
                }
                if let fps = transform.fps { Text("\(fps) fps · Silent") }
                Label(transform.outputEncoding, systemImage: "arrow.turn.down.right")
                if transform.route.isLog {
                    Text("Check that the selected profile and cube match your camera.").foregroundStyle(Desk.muted)
                }
            } else {
                Text("Standard photo or video").font(.callout.weight(.semibold))
                Text("Used as imported; no camera development was needed.").foregroundStyle(Desk.muted)
            }
            DisclosureGroup("File identities") {
                VStack(alignment: .leading, spacing: 6) {
                    digest("Imported file", asset.sha256)
                    if let selection { digest("Saved match sample", selection.imageDigest) }
                    if let record = item.development {
                        if let pixels = item.asset.convertedPixels {
                            digest("Converted pixels", pixels)
                        } else {
                            digest(record.transform.route == .phonePhoto ? "Original photo" : "Camera original", record.originalSHA256)
                        }
                        digest("Development settings", record.transformSHA256)
                        if let build = record.transform.decoderBuildSHA256 { digest("Decoder build", build) }
                        if let cube = record.transform.cubeSHA256 { digest("Technical cube", cube) }
                        Text(record.transform.system).font(Desk.mono)
                    }
                }.padding(.top, 4)
            }
        }
        .font(.callout).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).background(Desk.raised, in: RoundedRectangle(cornerRadius: 10))
    }

    private func digest(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Desk.muted)
            Text(value).font(Desk.mono)
        }
    }
}
