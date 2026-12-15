# ThemeGrade user guide

Open ThemeGrade and choose **Try the sample**. It opens a project with a photo and a reference, ready to match. To grade your own media, choose **File → Import Photo** (⌘O) or **Import Video** (⇧⌘O). The step bar above the viewer shows where you are: Import, Reference, Match, Fine-tune, Export. Its button offers the next step. **Help → ThemeGrade Guide** (⌘?) explains each part of the window, and **Settings** (⌘,) holds storage, the cloud planner and technical details. The project library saves every grade as a version that never changes, and it learns only from looks you choose to teach.

**Photo formats and colour profiles.** ThemeGrade opens JPEG, PNG, TIFF, HEIC, HEIF, AVIF, WebP, GIF, BMP, JPEG 2000 and Photoshop files. Photos in Display P3, Adobe RGB (1998), ProPhoto RGB, Rec. 2020, greyscale, CMYK or another embedded profile are converted to sRGB for grading. Colours outside sRGB are clipped, and the original file is kept. HDR photos and iPhone gain maps use their SDR rendition; standalone PQ and HLG need macOS 15 or later. When a photo has no colour profile, ThemeGrade asks whether to treat it as sRGB. Choose **Always Treat as sRGB**, or turn it on in **Settings → General**, to stop the question. **Match → More options → Check Reference Details** shows how each picture was converted. Camera RAW files use **Develop Camera Media**, an experimental tool.

**One reference, many photos.** References belong to the project. Choose **Import Photo** and select several photos at once; each one can be matched to the same reference without choosing it again.

## Grade and export many photos

1. In the library, ⌘-click photos to add or remove them, or ⇧-click to select a run of photos. A plain click opens one photo and clears the rest. The open photo always counts as selected.
2. Choose **Grade → Apply to Selected Photos…** (or **Apply…** above the media list). **Apply the same grade** copies the open photo's saved adjustments — exposure, white balance, contrast, curve, colour and any LUT — to every other selected photo. **Match each to the reference** runs **Match to Reference** on each photo separately at the strength you set, using the current match settings and theme rules.
3. Choose **File → Export Selected Photos…** (or **Export…** above the media list). Pick a folder, a format (**PNG, 16-bit**, **JPEG**, or JPEG on black or white) and a name pattern. `{name}` is the photo's name and `{number}` its place in the list, so `{name}-graded` turns `Beach.jpg` into `Beach-graded.png`. Each file uses that photo's current version and is published with its own export receipt, exactly as a single export. Existing files are never replaced; a number is added instead.

A progress sheet shows what is done, what failed and why, and what remains. A photo that fails, for example because its original is missing, doesn't stop the others. **Cancel** stops after the photo in progress: finished photos keep their new versions or files, and no partial file is left behind.

Every photo gets a new version, so **Undo** works photo by photo. Regions and protected areas belong to their own photo's pixels, so they are never copied; each photo keeps its own. Videos in the selection are skipped and listed. A batch never approves a grade, never teaches a theme and never counts as a choice the theme learns from.

## Match a reference

1. Import a photo or clip. In **Match**, choose **Photo…** or **Video Frame…**. You can keep up to three references; click one to make it the active reference. **Side by Side** (⌘5) shows the reference next to the result. **Before / After** (⌘2) compares the original with the result.
2. If skin, a logo or a brand colour must stay as it is, open **Protect** first. On a photo, a protected box keeps every colour inside it. **Suggest areas** looks for faces and text on your Mac and lists them as draft boxes: **Use** opens a box so you can adjust it before protecting it, and **Dismiss** removes it. Nothing is protected until you save a box, and the suggestions clear if the photo or its grade changes. On video, draw a mask, save and approve it, then pin it. Review any tracking before you rely on it.
3. Set the strength with the slider or **Subtle**, **Balanced** and **Strong**, then choose **Match to Reference** (⇧⌘M). On a photo, the match opens as a preview beside the reference. Move **Strength** under the photo to see more or less of it, then choose **Keep Match** (⌘Return) to save it as a new version, or **Discard**. Keeping never approves. A new reference starts at **Balanced** (70%). On video, choose **Review Match…** and apply it.
4. To change what is borrowed from the reference, open **More options** and choose **Full look**, **Colour** or **Tone**, or untick individual items. Under **More options** you can also mark matching areas in both pictures so only that part of the photo changes.
5. **Other ways to match** has more tools. **Full Look Match…** opens a review sheet that fits the whole look into a colour table. When both pictures show the same scene it uses matching colours; otherwise it uses **Palette only**. There you can set colour and tone separately, keep warm skin tones, protect one colour or add up to four colour pairs. **Compare Treatments** puts the current version next to other looks.
6. Turn on the **Colour readout** (⌥⌘3) for a histogram and the colour swatches. **Close to reference** scores the preview against the reference and can change with framing, so always look at the result yourself. On a photo you can enter a target hex value to compare an area with a brand colour.
7. **Approve** marks the current version as final. **Teach This Theme…** approves the current version and adds the photo and its result to the current theme as an example for later matches. ThemeGrade does neither of these for you, and saving or exporting never does them.

**Choosing a method.** Full Look Match ignores the ticks under More options. It uses one photo or paused video frame and one reference. For different scenes, choose **Add colour guide**, sample the same material in both pictures and choose **Add pair**. Pairs that conflict need separate regions. If a logo and the sky share a colour, protect the logo. The colour table changes every similar colour in the picture. The ΔE76 reading measures matched samples before any mix or local adjustments; lower is closer. No grade can bring back clipped highlights.

**Matching texture.** Local contrast starts off. **Match** estimates the remaining fine detail from matching areas after the colour fit. **Manual** sets shadows, midtones and highlights separately. Check it at **Actual Pixels (100%)** (⌥⌘0), especially on skin, noise and sharp edges. **Remove local contrast** keeps the colour table, strength and pins, so the grade can still be saved as a .cube.

### Keep the look as the light changes

Pause and set the range of one shot in **Shots**. Choose the route that fits your clip. Adaptive lighting is an experimental tool: turn on **Settings → General → Show experimental tools** to see it.

* **Fit a new look.** In **Match → Other ways to match → Match Across Frames…**, choose two to five frames. Mark a stable patch, or select an approved track and use **Match Across Frames on** that subject. The first selected frame sets the lighting target. Review every proposed frame after each adjustment. The look covers the clip. Lighting keys cover the chosen interval.
* **Keep a saved look.** Open **Match → Adaptive lighting** and pick a frame with the light you want. Mark a patch that stays in place or measure an approved subject track. Use a neutral surface for white balance. Increase smoothing for brief fluctuations. Keep intentional fades and inspect skipped frames before applying.
* **Follow a person.** In **Protect**, choose **Find faces and people…** or draw a mask. A suggestion is an editable box. Save and approve the mask, choose **Track Frames** and review the track. Back in **Match**, choose **Correct subject separately** to adjust light before the creative look. Enable **Also adapt background** for a second stable patch outside the track. If the subject crosses it or either reading becomes unreliable, both readings pause. A pin keeps the original appearance on each frame, including changes in brightness. Avoid pinning the area you want to stabilise.
* **Verify the result.** With a reference open, pause the saved grade and choose **Match → Other ways to match → Check colour drift…**. Select **Active reference** for matching views, **Paused frame** for a target within the shot or **Stable patch** for an area that stays put. Choose **Check every frame** and jump to flagged frames. **Unverified** means there is too little evidence to score a match. Repeat for each shot.

[Lighting and camera tests](development-evidence.md#lighting-and-camera-stages-16-to-22) include a controlled lighting change on moving footage. Changes in light direction, clipped detail and moving shadows can still require manual corrections.

Use **Adjust** for manual edits, **History** for versions, approval and theme examples, and **Shots** for video cuts, ranges and output options. **Use This Clip Again** in Shots adds the same clip to the project a second time, so another part of it can have its own grade; the file isn't copied. While paused, choose **Fit → Actual Pixels (100%)**. Unsaved video exposure and saturation changes stay with each clip while you play or switch projects; choose **Save Adjustment** (⌘S) before exporting or quitting. Show or hide the library and inspector with **⌥⌘1** and **⌥⌘2**. **Help → Keyboard Shortcuts** lists the rest.

**Camera originals.** Turn on experimental tools, then use **Import → Develop Camera Media** for the source or reference. Log requires a confirmed curve and gamut, a matching technical 3D cube and a compatible file. RAW development covers compatible mosaiced DNG photos and silent numbered CinemaDNG sequences at a fixed frame rate. Try **Highlight roll-off** and **Shadow lift** on camera media or ordinary SDR inputs. Both start at zero. Check bright detail and shadow noise in the SDR rendition before accepting it. Clipped information cannot be recreated. For Log video confirm the file’s range. A developed video reference uses one chosen frame. Leave **Keep existing references** on to add it to your set. **Match → More options → Check Reference Details** shows how the active pair was prepared and the exact reference frame. Keep the camera originals and technical cubes separately for redevelopment.

These [development features](match-look-stage-plans.md#adaptive-lighting-and-camera-inputs) need real camera and changing-light validation. Clipped detail, mixed light and lost tracks can limit matching. [Standard SDR formats](match-look-stage-plans.md#verified-development-formats) remain available directly.

The [offline Mac reviewer](match-look-review.md) supports blinded photo and video comparisons. Development rehearsals are kept separate from customer feedback.

The [workspace plan](../themegrade-spec/27_STAGE_PLANS.md#reference-workspace) tracks the remaining [colour acceptance checks](match-look-stage-plans.md#reference-first-acceptance-sequence) and [architecture upgrades](../themegrade-spec/27_STAGE_PLANS.md#architecture-upgrades).

## Unsaved changes and moved originals

If ThemeGrade closes before you save a change, for example after a crash or power cut, the next launch offers it back. **Restore** (Return) puts the change back on the photo or clip, still unsaved; save or discard it from the strip at the bottom of the window. **Decide Later** (Esc) keeps it for the next launch, and **Discard** deletes it.

ThemeGrade links to photos and videos where they are, so the library stays small. If a linked file is moved, renamed or edited in another app, the viewer says it can't find the original. Choose **Locate Original…** and pick the same file. The sample is copied into the library, so it always opens.

## Move a project to another Mac

Choose **File → Save Project Bundle**. **Include Original Sources…** copies the original files in; **Linked Originals…** makes a smaller bundle, and the other Mac asks you to locate each original. On the other Mac, choose **File → Open ThemeGrade Bundle…**. A bundle appears as a folder named `.themegrade`. Opening a bundle of a project that is already in the library changes nothing, and an older copy of a project that has changed since is refused.

## Share a theme

To send a theme to someone, open **Themes** in the library, choose the theme's **⋯** menu, then **Export Theme…**. The sheet shows the theme, its version, its rules and its example photos. The file includes each example photo and its result at preview size, and any reference picture they used. Your original files stay on this Mac. Turn on **Look only** to leave every picture out. The file then holds only the theme's rules, so the copy can match differently from yours. Look only needs at least one rule. To add a theme someone sent you, choose **File → Import Theme…**. It arrives as a new theme, and no project switches to it until you choose it. If you already have a theme with the same name, the new one is called "Name (imported)" and yours stays unchanged. A theme that is already in your library isn't imported again. A damaged, altered or oversized file is refused and nothing is imported. Exporting and importing never approve a grade or teach a theme, and nothing is uploaded.

## Sample images

The sample photo is NASA's Apollo 17 "Blue Marble" and the reference is NASA's "Blue Marble 2002". Both are NASA public-domain images; their use does not imply endorsement by NASA.
