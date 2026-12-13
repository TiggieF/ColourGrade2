import AppKit
import SwiftUI
import ThemeGradeContracts
import ThemeGradePersistence

struct ApprovedOutcomesView<Actions: View>: View {
    let studio: Studio
    let outcomes: [ApprovedOutcomeDetails]
    let themeName: String
    let emptyMessage: String
    @ViewBuilder let actions: (ApprovedOutcomeDetails, Bool) -> Actions

    @State private var mediaKind: MediaKind?
    @State private var luminance: SourceLuminance?
    @State private var profile: ColorProfile?
    @State private var facet: ReferenceFacet?
    @State private var videoReplay: ApprovedExampleRecord?

    private var matches: [ApprovedOutcomeDetails] {
        outcomes.filter { $0.matches(mediaKind: mediaKind, luminance: luminance, profile: profile, facet: facet) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Theme", value: themeName)
            if outcomes.isEmpty {
                Text(emptyMessage).font(.caption).foregroundStyle(Desk.muted)
            } else {
                Picker("Source media", selection: $mediaKind) {
                    Text("Any").tag(nil as MediaKind?)
                    Text("Still").tag(MediaKind.still as MediaKind?)
                    Text("Video").tag(MediaKind.video as MediaKind?)
                }
                Picker("Source luminance", selection: $luminance) {
                    Text("Any").tag(nil as SourceLuminance?)
                    ForEach(SourceLuminance.allCases, id: \.self) { item in
                        Text(item.rawValue.capitalized).tag(Optional(item))
                    }
                }
                Picker("Source colour profile", selection: $profile) {
                    Text("Any").tag(nil as ColorProfile?)
                    ForEach(ColorProfile.allCases, id: \.self) { item in
                        Text(evidenceProfileName(item)).tag(Optional(item))
                    }
                }
                Picker("Selected aspect", selection: $facet) {
                    Text("Any").tag(nil as ReferenceFacet?)
                    ForEach(ReferenceFacet.allCases) { item in
                        Text(item.title).tag(Optional(item))
                    }
                }
                if matches.isEmpty {
                    Text("No approved examples match these filters.").font(.caption).foregroundStyle(Desk.muted)
                }
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(matches) { outcome in
                        ApprovedOutcomeCard(studio: studio, outcome: outcome) { item, resultAvailable in
                            if item.source?.mediaKind == .video, item.grade != nil {
                                Button("Replay Approved Frame…") { videoReplay = item.example }
                            }
                            actions(item, resultAvailable)
                        }
                        Divider()
                    }
                }
            }
        }
        .sheet(item: $videoReplay) { example in
            ApprovedVideoReplaySheet(studio: studio, example: example)
        }
    }
}

struct ApprovedOutcomeCard<Actions: View>: View {
    let studio: Studio
    let outcome: ApprovedOutcomeDetails
    @ViewBuilder let actions: (ApprovedOutcomeDetails, Bool) -> Actions
    @State private var original: CGImage?
    @State private var result: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                thumbnail(original, label: "Original")
                thumbnail(result, label: "Approved")
            }
            if let source = outcome.source {
                Text(source.name).font(.callout.weight(.medium))
                Text("\(source.mediaKind.rawValue.capitalized) · \(evidenceProfileName(source.profile))")
                    .font(.caption).foregroundStyle(Desk.muted)
            } else {
                Text("Source details unavailable").font(.caption).foregroundStyle(Desk.muted)
            }
            LabeledContent("Luminance", value: outcome.luminance?.rawValue.capitalized ?? "Not recorded")
                .font(.caption)
            LabeledContent("Selected aspects", value: aspectNames).font(.caption)
            LabeledContent("Saved grade", value: outcome.grade?.label ?? "Unavailable").font(.caption)
            actions(outcome, result != nil)
        }
        .task(id: outcome.id) { (original, result) = studio.exampleImages(outcome.example) }
    }

    private var aspectNames: String {
        guard let facets = outcome.facets else { return "Not recorded" }
        return ReferenceFacet.allCases.filter { facets.contains($0) }.map(\.title).joined(separator: ", ")
    }

    private func thumbnail(_ image: CGImage?, label: String) -> some View {
        VStack(spacing: 4) {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().frame(height: 56)
            } else {
                Text("Unavailable").font(.caption2)
            }
            Text(label).font(.caption2).foregroundStyle(Desk.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(image == nil ? "\(label) preview unavailable" : "\(label) preview")
    }
}

func evidenceProfileName(_ profile: ColorProfile) -> String {
    switch profile {
    case .sRGB: "sRGB"
    case .rec709: "Rec.709 (BT.1886)"
    }
}
