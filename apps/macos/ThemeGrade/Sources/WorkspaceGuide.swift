import SwiftUI
import ThemeGradeMedia

/// The ThemeGrade Guide window: topics on the left, a short article on the right.
struct GuideView: View {
    @Environment(WorkspaceUI.self) private var ui
    @State private var search = ""

    private var topics: [GuideTopic] {
        guard !search.isEmpty else { return GuideTopic.allCases }
        return GuideTopic.allCases.filter { topic in
            topic.rawValue.localizedCaseInsensitiveContains(search)
                || GuideContent.article(topic).contains { $0.heading.localizedCaseInsensitiveContains(search) || $0.text.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { ui.helpTopic }, set: { if let topic = $0 { ui.helpTopic = topic } })) {
                ForEach(topics) { topic in
                    Label(topic.rawValue, systemImage: topic.symbol).tag(topic)
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search the guide")
            .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(ui.helpTopic.rawValue, systemImage: ui.helpTopic.symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(GuideContent.article(ui.helpTopic), id: \.heading) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.heading).font(.system(size: 14, weight: .semibold))
                                .accessibilityAddTraits(.isHeader)
                            Text(section.text).font(.system(size: 13)).foregroundStyle(Color(white: 0.85))
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                    if ui.helpTopic == .shortcuts { ShortcutTable() }
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Desk.panel)
        }
        .preferredColorScheme(.dark)
        .tint(Desk.accent)
        .frame(minWidth: 640, minHeight: 460)
    }
}

enum GuideContent {
    struct Section { let heading: String; let text: String }

    static func article(_ topic: GuideTopic) -> [Section] {
        switch topic {
        case .start: [
            .init(heading: "What ThemeGrade does",
                  text: "ThemeGrade gives your photo or video the colours of a reference you choose. Everything runs on this Mac."),
            .init(heading: "1. Import",
                  text: "Choose File → Import Photo (⌘O) or Import Videos (⇧⌘O). You can choose several at once, photos and videos together, or drop them on the window; they arrive one after another. In Finder you can also choose Open With → ThemeGrade. JPEG, PNG, TIFF, HEIC, AVIF, WebP and other common formats work, and photos in Display P3, Adobe RGB, ProPhoto RGB and other profiles are converted to sRGB. To look around first, choose Try the sample on the start screen."),
            .init(heading: "2. Choose a reference",
                  text: "In the Match panel, choose Photo… or Video Frame… and pick an image with the colours and light you want."),
            .init(heading: "3. Match",
                  text: "Set the strength, then choose Match to Reference (⇧⌘M). The match opens as a preview beside the reference (Side by Side, ⌘5). Move Strength under the photo to see more or less of it, then choose Keep Match (⌘Return) to save it as a new version or Discard to go back. Keeping never approves."),
            .init(heading: "4. Fine-tune",
                  text: "Open Adjust to change exposure, warmth, contrast and saturation by hand."),
            .init(heading: "5. Export",
                  text: "Choose Export in the toolbar. The step bar above the viewer shows where you are and offers the next step.")
        ]
        case .match: [
            .init(heading: "Strength",
                  text: "Strength sets how far your photo moves towards the reference. Balanced (70%) is where a new reference starts. While a match preview is open, moving Strength changes the preview at once."),
            .init(heading: "A reference of the same scene",
                  text: "When the reference is the same picture with a finished look, Match to Reference copies that whole look as a colour table and starts at 100%. Adjustable Match, beside Strength or under Other ways to match, uses the sliders instead. Choosing only some items under More options does the same."),
            .init(heading: "Other ways to match",
                  text: "Full Look Match opens a review where you can compare before saving. Choose Palette only when the reference shows a different kind of scene. When it shows the same scene, each protected area can also keep its colours wherever else they appear, and the sheet shows what that costs."),
            .init(heading: "A reference of something else",
                  text: "The reference doesn't have to show the same scene. ThemeGrade then copies its brightness, contrast and colour strength. One picture can't show whether its warmth came from the light or the edit, so choose Copy the Mood if you want that too. It brings over the reference’s light and colours, and changes skin least. For many photos at once, select them and choose Apply…, then Copy the reference’s mood."),
            .init(heading: "More options",
                  text: "Choose what to borrow from the reference: the full look, only colour, or only tone. Untick an item to leave it as it is. Check Reference Details shows exactly which files and settings are used."),
            .init(heading: "Match a region",
                  text: "Under More options, mark an area in your photo and the matching area in the reference. Only that part of the photo changes."),
            .init(heading: "Several references",
                  text: "Keep up to six references. Click a thumbnail to choose which one drives the match. Each keeps its own strength and settings."),
            .init(heading: "One reference for many photos",
                  text: "References belong to the project. Import more photos into the same project and match each one to the same reference without choosing it again."),
            .init(heading: "Grade and export many photos",
                  text: "In the library, ⌘-click or ⇧-click to select several photos and videos. Grade → Apply to Selected… applies the same grade, copying the open photo's adjustments and LUT, uses a style, or matches each photo to the reference on its own. A grade or a style goes onto videos too, for their whole length; matching skips videos, which are matched one at a time in Match. Each gets a new version, so Undo works one by one. Regions and protected areas are not copied. File → Export Selected… writes photos first, then each video. Nothing is approved or taught to the theme."),
            .init(heading: "Scopes",
                  text: "The strip under the viewer shows a histogram, colour swatches and how close the result is to the reference. Switch it to Waveform for brightness across the picture, Parade for red, green and blue apart, or Vectorscope for hue and saturation; its dashed line is a rough guide to where skin tones fall. A high score can't check faces, logos or every frame of a video, so always look for yourself.")
        ]
        case .styles: [
            .init(heading: "What a style is",
                  text: "A style is a look with a name. It belongs to the library, so you can use it on any photo or video in any project. On a photo it adjusts to how the photo starts; on a video it is used as it was learned, for the whole clip."),
            .init(heading: "Learn one from a before and after",
                  text: "In the Match panel choose Learn from a Before and After…, or drop the picture on the Styles section. The picture can show two copies of a photo or one photo split by a straight line, side by side or one above the other. If the before and after are separate files, choose both. Diagonal and curved splits don't work."),
            .init(heading: "Check it before you save",
                  text: "ThemeGrade guesses where the halves meet and which side is the before. Drag the line, use the slider or the arrow buttons if it is wrong, and choose Swap if the sides are the wrong way round. The check picture puts the before with your style beside the real after: when both sides look the same, the style is right. A weak result says so, and you have to tick a box to save it."),
            .init(heading: "Use it",
                  text: "Click a style to preview it on the open photo. Move Strength, then choose Keep Style (⌘Return) or Discard. Adapt to this photo first moves exposure, contrast and saturation part of the way towards the picture the style came from; after you keep it, you can change those sliders in Adjust and the style's own strength under LUT Strength."),
            .init(heading: "Many photos",
                  text: "Select several photos and videos in the library and choose Grade → Apply to Selected… → Use a style. Each photo is adapted on its own, each video uses the style as it was learned, and each gets its own new version."),
            .init(heading: "Save, rename and remove",
                  text: "Save This Grade as a Style keeps the open photo's adjustments and LUT under a name. Use the menu beside a style to rename or remove it. Photos that already use a removed style keep their look."),
            .init(heading: "Mix styles",
                  text: "Mix Styles… puts up to four styles at the corners of a square. Drag the dot between them to see the mix on the open photo; an empty corner means no change. Save as Style keeps the mix as a style of its own. In the Overview, Try a Style shows one style on every photo at once."),
            .init(heading: "What a style can't do",
                  text: "A style changes colour and tone across the whole picture. It can't copy a new sky, retouching, sharpening or light added to one area, and a split picture only shows it the colours beside the line.")
        ]
        case .adjust: [
            .init(heading: "Sliders",
                  text: "Exposure, warmth, tint, contrast and saturation change the whole photo. Warmth, tint, contrast and saturation read from −100 to +100, with 0 as no change; exposure reads in stops (EV). Click a number to type a value, and double-click a slider's name to set it back to 0. Each change is saved as a version when you let go."),
            .init(heading: "Grade one part of a photo",
                  text: "Add Area grades one part by itself. Sky, Subject, Person and Background are found for you on this Mac. Fading Line is a graduated filter: drag from where the effect is full to where it ends. Oval works around a spot. Choose an area to point the sliders at it, or Whole Photo to go back. Invert grades the outside, and Keep To limits a line or an oval to the sky or keeps it off the subject. Protected areas still win where they overlap."),
            .init(heading: "Tone Curve and Split Tone",
                  text: "Drag a point on the tone curve up to brighten that part of the tone range or down to darken it; the points stay in order. Split tone adds a colour to the shadows and another to the highlights: choose its hue, then how much with Amount."),
            .init(heading: "Make a photo clearer",
                  text: "Make Clearer measures how soft and how grainy the photo is, removes that much blur and brings out fine texture. Sharpness and Texture change the amounts, and Remove takes both off. Zoom to 100% to judge it. If an edge gets a faint halo, lower Sharpness. It uses no generative AI, so a photo with strong blur gets clearer but not perfect. It leaves grain and protected places alone. Photos with a face start with less Texture. It stays with its own photo: copying a grade, styles and .cube files leave it out."),
            .init(heading: "Copy a grade to another photo",
                  text: "Edit → Copy Grade (⇧⌘C) copies the open photo's adjustments and LUT. Open another photo and choose Paste Grade (⇧⌘V) to save them as its new version. Its protected areas stay as they are, and nothing is approved. Right-click a photo in the library for the same actions."),
            .init(heading: "Many photos at once",
                  text: "Press G for the Overview: every photo and video with its grade. Select photos there (⌘-click) and choose Adjust Together to move them all with one set of sliders, each from its own grade. Or select the photos that look right and choose Even Out: the rest of their groups move towards them in exposure, warmth and tint. Both show on the tiles first; hold \\ to see them as they are now, then choose Keep or Discard. Tidy Up marks photos that look blurred and near copies, and removes nothing."),
            .init(heading: "Four Choices",
                  text: "Four Choices… shows four versions of the open photo. Click the one you like best, or press 1 to 4, and four closer ones appear. After a few picks, Keep Your Pick saves the last one as a new version. It changes exposure, warmth, contrast and saturation."),
            .init(heading: "Noise, finish and crop",
                  text: "Noise Reduction smooths grain while keeping edges; Show What It Removes shows what it takes away. Glow, Soft Highlights and Grain are added effects. Crop and Straighten sets a shape, an angle and where the crop sits; the export and the Overview use it. These stay with their own photo."),
            .init(heading: "Search and check",
                  text: "⌘K searches every command: type warmer, export or crop and press Return. View → See as Colour-Blind shows the viewer as people with protanopia, deuteranopia or tritanopia see it; exports never change."),
            .init(heading: "LUT files",
                  text: "Apply a LUT File applies a .cube 3D LUT. Use LUT Strength to blend it."),
            .init(heading: "Compare and undo",
                  text: "Hold the \\ key to see the original, and let go to see the grade again. Hide Grade keeps the original showing. Zoom with ⌘+ and ⌘− or by pinching, ⌘0 fits the photo and ⌥⌘0 shows 100%. Undo (⌘Z) and Redo (⇧⌘Z) step through your changes. Reset removes all adjustments.")
        ]
        case .protect: [
            .init(heading: "Photos",
                  text: "Open Protect before matching. Drag a box on the photo, or choose Skin tones, Brand colour or Custom region, and adjust the box before saving it. Colours inside a protected box stay the same when the grade changes. Saved areas are outlined and numbered on the photo while Protect is open. You can keep up to four."),
            .init(heading: "Suggest areas",
                  text: "Suggest areas looks for faces and text in the photo on this Mac. Each suggestion is a draft box: Use opens it so you can adjust it before protecting it, and Dismiss removes it. Nothing is protected until you save a box. Suggestions clear if the photo or its grade changes."),
            .init(heading: "Video",
                  text: "Pause, open Protect and choose Find faces and people, or draw a mask. Save and approve the mask, then track it through the shot. Review the tracking before you protect a moving subject.")
        ]
        case .decisions: [
            .init(heading: "Versions",
                  text: "Every change is kept as a version. History lists them with a small picture and a time; a run of slider changes shows as one Adjustments row you can open. Click a version to preview it, then choose Use This Version to make it current. Match previews you discarded are under Tried, not kept."),
            .init(heading: "Approve",
                  text: "Approve marks the current version as final for this photo or clip. Saving or exporting never approves anything."),
            .init(heading: "Teach This Theme",
                  text: "Teach This Theme approves the current version and adds the photo and its result to the current theme as an example for future matches. ThemeGrade only learns when you choose this."),
            .init(heading: "Export",
                  text: "Export writes a file from the current version. It doesn't approve the grade or teach the theme."),
            .init(heading: "Unsaved changes",
                  text: "If ThemeGrade closes before you save a change, the next launch offers it back. Restore puts the change back on the photo or clip, still unsaved. Decide Later keeps it for the next launch, and Discard deletes it.")
        ]
        case .themes: [
            .init(heading: "What a theme is",
                  text: "A theme is a collection of looks you have taught it. Each project uses one current theme, shown at the bottom of the library."),
            .init(heading: "Switch or create",
                  text: "Open Themes in the library to choose another theme or create a new one. The ⋯ menu renames, archives, duplicates or exports a theme."),
            .init(heading: "Use examples",
                  text: "In History, Theme examples lists the photos you taught. Find Similar puts the closest ones first. Adapt gives your photo the same look."),
            .init(heading: "Share a theme",
                  text: "Choose Export Theme… in the theme's ⋯ menu. The file includes each example photo and its result at preview size, but not your original files. Turn on Look only to leave every picture out and share only the theme's rules; the copy can then match differently. To add a theme someone sent you, choose File → Import Theme…. It arrives as a new theme. If you already have one with the same name, the new one is called “Name (imported)” and yours is unchanged. Damaged or altered files are refused, and exporting or importing never approves or teaches anything.")
        ]
        case .video: [
            .init(heading: "Play and scrub",
                  text: "Use the controls under the viewer. The time reads hours, minutes, seconds and frames from the start of the clip. Shots splits the video at cuts and sets the range you work on."),
            .init(heading: "Match",
                  text: "Choose a reference, then Match to Reference. Review the match before you apply it. Other ways to match include Full Look Match for the whole clip, which gets closest when the reference shows the same scene, matching across several frames, and Check Colour Drift."),
            .init(heading: "Adjust",
                  text: "Choose This Shot or This Clip (Set In and Set Out limit it to a range), then change exposure, warmth, tint, contrast and saturation. As with photos, letting go of a slider saves a version, and Undo takes it back. Side by Side in the viewer picker shows the reference beside the result."),
            .init(heading: "Final Cut Pro",
                  text: "Import a Final Cut timeline to grade its clips. Return Graded Timeline sends the result back.")
        ]
        case .export: [
            .init(heading: "Photos",
                  text: "PNG, 16-bit keeps every detail. JPEG makes a smaller file. JPEG with Background fills transparent areas. Look as 3D LUT saves the grade as a .cube for other apps when it uses no local edits. Settings → Export sets the format File → Export (⌘E) uses and the JPEG quality (95% to start). Export Again (⇧⌘E) saves the open photo in the last format and folder you chose this session, under a new name."),
            .init(heading: "Video",
                  text: "ProRes 422 HQ Master keeps full quality for editing. H.264 Review Copy makes a smaller file for sharing. HEVC Copy, Smaller is 10-bit and smaller still for the same picture."),
            .init(heading: "Size, details and cards",
                  text: "Settings → Export → Size makes copies for the web, Instagram, a YouTube thumbnail or 4K, sharpened after resizing. Exports keep the date, camera, lens, artist and copyright; the place only with Include Location. Before and After Card… saves the original and the graded photo side by side as one picture."),
            .init(heading: "Several photos",
                  text: "Select several photos and videos in the library, then choose File → Export Selected…. Pick a folder, a format for photos and one for videos, and a name such as {name}-graded. Photos come first, then each video, which opens while it is written. Each file uses the current version and gets its own receipt. Existing files are never replaced. If one fails, the rest still export, and Cancel stops after the one in progress."),
            .init(heading: "Before exporting",
                  text: "Export uses the current version. Finish or discard any preview, region match or unsaved change first.")
        ]
        case .storage: [
            .init(heading: "Remove anything",
                  text: "Right-click a photo, video, project, version or style, or use the ⋯ menu beside it. ⌘⌫ removes the open photo and any you selected. Nothing asks first, because Undo (⌘Z) puts it back. ThemeGrade never deletes your original files."),
            .init(heading: "Recently Deleted",
                  text: "What you remove stays here for 30 days: at the foot of the library, or File → Recently Deleted. Put things back, delete one for good, or choose Empty Now to free the space at once."),
            .init(heading: "Versions",
                  text: "The ⋯ menu beside Versions keeps only the current version, or deletes the previews you tried and didn't keep. The original always stays, and so does an approved version."),
            .init(heading: "What takes up space",
                  text: "Settings → Storage shows what each project, the records of exports and the previews take up, with a button beside each."),
            .init(heading: "Backups",
                  text: "ThemeGrade copies your library once a week and keeps the last three. Settings → Storage restores one. File → Back Up Library… saves a copy where you choose, such as another disk. A backup holds your grades, not your original photos and videos."),
            .init(heading: "Moved originals",
                  text: "If you moved a whole folder of photos or videos, choose File → Find Originals… and pick the new folder. ThemeGrade finds them by their content, also after renaming.")
        ]
        case .projects: [
            .init(heading: "Save a bundle",
                  text: "File → Save Project Bundle. Linked Originals makes a smaller bundle; the other Mac needs its own copy of the original files. Include Original Sources copies them in."),
            .init(heading: "Open a bundle",
                  text: "File → Open ThemeGrade Bundle opens a bundle as a project on this Mac."),
            .init(heading: "Moved or changed originals",
                  text: "ThemeGrade links to photos and videos where they are. If one is moved, renamed or edited elsewhere, the viewer says it can't find the original. Choose Locate Original… and pick the same file, or File → Find Originals… for a whole folder. The sample is copied into the library, so it always opens.")
        ]
        case .experimental: [
            .init(heading: "Turning them on",
                  text: "Settings → General → Show experimental tools. These tools are still being checked, and their results can change between versions."),
            .init(heading: "What they add",
                  text: "Look Match and shadow colour in matching, adaptive lighting that keeps exposure and white balance steady as the light changes, matching across shots, and Develop Camera Media for Log, DNG and CinemaDNG files.")
        ]
        case .shortcuts: [
            .init(heading: "Keyboard shortcuts",
                  text: "The most useful shortcuts are listed below. Help → Keyboard Shortcuts shows them in a separate window.")
        ]
        }
    }
}

enum ShortcutList {
    static let items: [(keys: String, action: String)] = [
        ("⌘K", "Search for any command, for example warmer, export or crop"),
        ("⌘O", "Import photo"), ("⇧⌘O", "Import video"), ("⌘S", "Save version"), ("⌘E", "Export the photo or a ProRes master"), ("⇧⌘E", "Export the photo again"),
        ("⌘Z / ⇧⌘Z", "Undo / redo"), ("⇧⌘M", "Match to reference"), ("⇧⌘R", "Choose or add a reference photo"),
        ("⌘1 – ⌘5", "Original, Before / After, Result, Reference, Side by Side"),
        ("⌥⌘1 / ⌥⌘2", "Show or hide the library / inspector"), ("⌥⌘3", "Show or hide the scopes"),
        ("⌘+ / ⌘−", "Zoom the photo in / out (or pinch)"), ("⌘0 / ⌥⌘0", "Fit to window / actual pixels"),
        ("Hold \\", "Show the original while held"), ("G or ⇧⌘G", "Overview of every photo and video, and back"), ("⇧⌘C / ⇧⌘V", "Copy / paste a photo's grade"),
        ("⌘⌫", "Remove the selected photos and videos"),
        ("⌃⌘1 – ⌃⌘4", "Match, Adjust, Protect, History panels"),
        ("⌘] / ⌘[", "Next / previous photo or clip"), ("⌘,", "Settings"), ("⌘?", "ThemeGrade Guide"),
        ("Esc", "Discard an unsaved photo change")
    ]
}

struct ShortcutTable: View {
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
            ForEach(ShortcutList.items, id: \.action) { item in
                GridRow {
                    Text(item.keys).font(Desk.mono).foregroundStyle(Desk.accent)
                    Text(item.action).font(.system(size: 13))
                }
            }
        }
    }
}

struct ShortcutsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeskHeader("Keyboard Shortcuts", "command")
            ShortcutTable()
        }
        .padding(24).frame(minWidth: 460, alignment: .leading)
        .background(Desk.panel).preferredColorScheme(.dark)
    }
}

struct WorkspaceMediaCapabilities: View {
    let manifest: CapabilityManifest?
    let status: String

    private let stills = [
        (codec: "png8", title: "PNG (8-bit)"), (codec: "png16", title: "PNG (16-bit)"),
        (codec: "jpeg", title: "RGB JPEG"), (codec: "tiff", title: "RGB TIFF")
    ]
    private let videos = [
        (codec: "h264", title: "H.264"), (codec: "prores422", title: "ProRes 422"),
        (codec: "prores422hq", title: "ProRes 422 HQ"), (codec: "hevc", title: "HEVC (8 and 10-bit)"),
        (codec: "prores422lt", title: "ProRes 422 LT and Proxy"), (codec: "prores4444", title: "ProRes 4444 and XQ")
    ]

    var body: some View {
        Section("Media Capabilities") {
            Text(status).font(.caption)
            if let manifest {
                row("Still import · SDR sRGB", value: supported(stills, by: manifest))
                Text("sRGB PNG, JPEG and TIFF (uncompressed or LZW) are read directly. HEIC, HEIF, AVIF, WebP, GIF, BMP, JPEG 2000 and Photoshop files, and photos in Display P3, Adobe RGB, ProPhoto RGB, Rec. 2020, greyscale, CMYK or other profiles, are converted to a verified 16-bit sRGB copy. A photo without a profile needs an sRGB choice.")
                    .font(.caption)
                row("Video import", value: supported(videos, by: manifest))
                Text("MOV, MP4 and M4V. HLG, HDR10, Display P3, BT.2020 and camera log are restored to ordinary Rec.709 colours as the video is read; exports are SDR. Interlaced video isn’t supported. Surround sound and unusual rates are mixed to 48 kHz stereo on export.")
                    .font(.caption)
                row("Camera development", value: "Experimental · SDR output")
                Text("Try an explicitly identified Log file with a technical cube, a compatible mosaiced DNG or a silent, numbered CinemaDNG sequence at fixed frame rate. Camera colour accuracy needs independent checks.")
                    .font(.caption)
                let unavailable = (stills + videos).filter { !manifest.supports(codec: $0.codec) }.map(\.title)
                if !unavailable.isEmpty {
                    row("Unavailable formats", value: unavailable.joined(separator: ", "))
                }
                if let pixels = manifest.resourceLimits["maximumStillPixels"],
                   let edge = manifest.resourceLimits["maximumStillEdge"] {
                    row("Still limits", value: "\(pixels.formatted()) pixels and \(edge.formatted()) per edge")
                }
                if let wide = manifest.resourceLimits["maximumVideoLongEdge"],
                   let narrow = manifest.resourceLimits["maximumVideoShortEdge"],
                   let rate = manifest.resourceLimits["maximumVideoFPS"],
                   let seconds = manifest.resourceLimits["maximumVideoSeconds"] {
                    let duration = Duration.seconds(seconds).formatted(.units(allowed: [.minutes]))
                    row("Video limits", value: "\(wide) × \(narrow), landscape or portrait, \(rate) fps, \(duration)")
                }
                row("Export presets", value: exportPresets(manifest))
            }
            row("Final Cut Pro", value: "Live compatibility unverified")
            row("DaVinci Resolve", value: "Live compatibility unverified")
            row("Live cloud model", value: "Off by default. Setup and a separate model check are required.")
        }
    }

    private func row(_ title: String, value: String) -> some View {
        LabeledContent(title, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
    }

    private func supported(_ formats: [(codec: String, title: String)], by manifest: CapabilityManifest) -> String {
        let available = formats.filter { manifest.supports(codec: $0.codec) }.map(\.title)
        return available.isEmpty ? "Unavailable" : available.joined(separator: ", ")
    }

    private func exportPresets(_ manifest: CapabilityManifest) -> String {
        let titles: [(id: String, title: String)] = [
            (StillExportPreset.png.rawValue, "16-bit sRGB PNG"), (StillExportPreset.jpeg.rawValue, "sRGB JPEG"),
            (VideoEncodePreset.masterProRes422HQ.rawValue, "ProRes 422 HQ Master"),
            (VideoEncodePreset.reviewH264.rawValue, "H.264 Review Copy"), (VideoEncodePreset.reviewHEVC.rawValue, "HEVC Copy"), ("lut_cube_global", "Colours as a LUT")
        ]
        let available = titles.filter { manifest.supports(preset: $0.id) }.map(\.title)
        return available.isEmpty ? "Unavailable" : available.joined(separator: ", ")
    }
}
