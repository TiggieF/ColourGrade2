import AppKit
import SwiftUI
import ThemeGradeCore
import ThemeGradeMedia

/// The standard Settings window (⌘,). Technical checks live under Advanced.
struct SettingsView: View {
    let studio: Studio
    let video: VideoStudio
    let capabilityStatus: String
    #if THEMEGRADE_PROVIDER_UI
    let cloud: CloudSettingsModel
    #endif
    @Environment(WorkspaceUI.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Preference.experimental) private var experimental = false
    @AppStorage(Preference.technical) private var technical = false
    @AppStorage(Preference.assumeSRGB) private var assumeSRGB = false

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            ExportSettingsForm().tabItem { Label("Export", systemImage: "square.and.arrow.up") }
            StorageSettings(studio: studio, video: video).tabItem { Label("Storage", systemImage: "internaldrive") }
            #if THEMEGRADE_PROVIDER_UI
            Form { CloudSettings(model: cloud) }
                .formStyle(.grouped)
                .tabItem { Label("Cloud Planner", systemImage: "cloud") }
            #endif
            advanced.tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 640, height: 540)
        .preferredColorScheme(.dark)
        .tint(Desk.accent)
    }

    private var general: some View {
        Form {
            Section("Tools") {
                Toggle("Show experimental tools", isOn: $experimental)
                Text("Adds Look Match, shadow colour, adaptive lighting, matching across shots and camera development. Their results can change between versions, so check them carefully.")
                    .font(.callout).foregroundStyle(Desk.muted)
            }
            Section("Importing photos") {
                Toggle("Treat photos without a colour profile as sRGB", isOn: $assumeSRGB)
                Text("Photos in Display P3, Adobe RGB, ProPhoto RGB, Rec. 2020, greyscale, CMYK and other profiles are converted to sRGB for grading; the original file is kept. Turn this on to stop being asked about photos that have no profile.")
                    .font(.callout).foregroundStyle(Desk.muted)
            }
            Section("Status bar") {
                Toggle("Show technical details", isOn: $technical)
                Text("Shows the renderer, preview size and measurement counts at the bottom of the window.")
                    .font(.callout).foregroundStyle(Desk.muted)
            }
            Section("Help") {
                Button("Open ThemeGrade Guide") { ui.helpTopic = .start; openWindow(id: "guide") }
                Button("Show Keyboard Shortcuts") { openWindow(id: "shortcuts") }
            }
        }.formStyle(.grouped)
    }

    private var advanced: some View {
        Form {
            Section("Colour pipeline") {
                LabeledContent("Renderer", value: studio.renderBackendLabel)
                LabeledContent("Working space", value: "Linear Rec.709 D65")
                LabeledContent("Photo output", value: "SDR sRGB")
            }
            WorkspaceMediaCapabilities(manifest: ui.capabilities, status: capabilityStatus)
            Section("Final Cut") {
                LabeledContent("FCPXML 1.10 schema",
                               value: (try? FCPWorkspace.reviewedDTD()) == nil ? "Reviewed local schema required" : "Reviewed local schema verified")
            }
            DiagnosticsExport(capabilities: ui.capabilities)
        }.formStyle(.grouped)
    }
}

/// Settings → Export: set up photo export once (N13), with a size for posting (N33).
struct ExportSettingsForm: View {
    @AppStorage(Preference.jpegQuality) private var jpegQuality = StillMedia.defaultJPEGQuality
    @AppStorage(Preference.photoFormat) private var photoFormat = PhotoBatchFormat.png
    @AppStorage(Preference.includeLocation) private var includeLocation = false
    @AppStorage(Preference.photoSize) private var photoSize = PhotoSize.full

    var body: some View {
        Form {
            Section("Photos") {
                Picker("Format", selection: $photoFormat) {
                    ForEach(PhotoBatchFormat.allCases) { Text($0.rawValue).tag($0) }
                }
                Text("Used by File → Export (⌘E) and when exporting several photos. The Export menu still offers every format.")
                    .font(.callout).foregroundStyle(Desk.muted)
                LabeledContent("JPEG quality") {
                    HStack {
                        Slider(value: $jpegQuality, in: StillMedia.jpegQualityRange)
                            .accessibilityLabel("JPEG quality")
                            .accessibilityValue("\(Int((StillMedia.jpegQuality(jpegQuality) * 100).rounded())) percent")
                        Text("\(Int((StillMedia.jpegQuality(jpegQuality) * 100).rounded()))%")
                            .font(Desk.mono).frame(width: 44, alignment: .trailing)
                    }
                }
                HStack {
                    Text("Higher keeps more detail in a larger file. Each export records the quality it used.")
                        .font(.callout).foregroundStyle(Desk.muted)
                    Spacer()
                    Button("Reset to 95%") { jpegQuality = StillMedia.defaultJPEGQuality }
                        .disabled(StillMedia.jpegQuality(jpegQuality) == StillMedia.defaultJPEGQuality)
                }
                Picker("Size", selection: $photoSize) {
                    ForEach(PhotoSize.allCases) { Text($0.title).tag($0) }
                }
                Text("A smaller size is lightly sharpened after resizing, so it stays crisp. A photo is never made larger, and a crop is kept.")
                    .font(.callout).foregroundStyle(Desk.muted)
                Toggle("Include Location", isOn: $includeLocation)
                Text("Exported photos keep the original's date, camera, lens, artist and copyright. The place it was taken is left out unless this is on.")
                    .font(.callout).foregroundStyle(Desk.muted)
            }
            Section("Export Again") {
                Text("File → Export Again (⇧⌘E) saves the open photo in the format and folder you last chose this session, under a new name. It never replaces a file.")
                    .font(.callout).foregroundStyle(Desk.muted)
            }
        }.formStyle(.grouped)
    }
}
