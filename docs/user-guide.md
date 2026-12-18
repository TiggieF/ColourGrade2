# ThemeGrade user guide

Open ThemeGrade and choose **Try the sample**. It opens a project with a photo and a reference, ready to match. To grade your own media, choose **File → Import Photo** (⌘O) or **Import Videos** (⇧⌘O), or drop photos and videos on the window. Several can come at once, photos and videos together; they arrive one after another, and a file that can't be read is named at the end without stopping the rest. In Finder, **Open With → ThemeGrade** imports a photo or video too; ThemeGrade never makes itself the default app for them. The step bar above the viewer shows where you are: Import, Reference, Match, Fine-tune, Export. Its button offers the next step. **Help → ThemeGrade Guide** (⌘?) explains each part of the window, and **Settings** (⌘,) holds storage, the cloud planner and technical details. The project library saves every grade as a version that never changes, and it learns only from looks you choose to teach.

In a hurry? The [picture manual](../README.md#picture-manual) shows the main steps. This guide has every detail.

<img src="images/manual/01-start.jpg" width="920" alt="The start screen, with three ways to begin numbered">

<sub>1 Import a photo or video. 2 Or drop files on the window. 3 Try the sample.</sub>

**Photo formats and colour profiles.** ThemeGrade opens JPEG, PNG, TIFF, HEIC, HEIF, AVIF, WebP, GIF, BMP, JPEG 2000 and Photoshop files, and camera RAW photos from any camera your version of macOS can read. A RAW photo opens with the camera's own white balance. Photos in Display P3, Adobe RGB (1998), ProPhoto RGB, Rec. 2020, greyscale, CMYK or another embedded profile are converted to sRGB for grading. Colours outside sRGB are clipped, and the original file is kept. HDR photos and iPhone gain maps use their SDR rendition; standalone PQ and HLG need macOS 15 or later. When a photo has no colour profile, ThemeGrade asks whether to treat it as sRGB. Choose **Always Treat as sRGB**, or turn it on in **Settings → General**, to stop the question. **Match → More options → Check Reference Details** shows how each picture was converted. Camera RAW files use **Develop Camera Media**, an experimental tool.

**Video formats and original colours.** ThemeGrade opens H.264, HEVC and ProRes video in MOV, MP4 and M4V files, up to 4096 × 2160 and 240 frames a second. Cameras and phones store colours in many ways, and some look flat and grey until they are converted. ThemeGrade undoes that first, so you grade from the colours that were filmed:

* **The clip says how it was filmed.** Examples are iPhone HDR, Apple Log and Sony clips that still have their camera notes. Its colours are restored by themselves, and the format is shown under **Colour format** in **Adjust**.
* **The clip doesn't say, and looks flat.** Nothing changes by itself. A notice offers **Compare Formats…**, which shows your own clip in each likely format. Pick the one that looks natural, or choose **Keep as It Is**.
* **The clip doesn't say, and looks normal.** It is read as ordinary video.

<img src="images/manual/12-formats.jpg" width="920" alt="The Compare Colour Formats sheet, showing one frame in several camera formats">

<sub>1 Compare Formats… opens this sheet. 2 Pick the one that looks natural. 3 Use This Format.</sub>

You can change **Colour format** at any time and keep your grade. The format belongs to the clip, so copied grades, styles and themes never carry it. Your file isn't changed. The formats are Apple Log and Log 2, HLG, HDR10 (PQ), Sony S-Log2 and S-Log3, Canon Log, Log 2 and Log 3, Panasonic V-Log, Fujifilm F-Log and F-Log2, Nikon N-Log, DJI D-Log, ARRI LogC3 and LogC4, Blackmagic Film, RED Log3G10, DaVinci Intermediate, Leica L-Log and GoPro Protune.

HDR clips become normal video, because ThemeGrade doesn't export HDR. DJI D-Log M has no published formula, so it isn't offered. ProRes RAW, AV1, interlaced video and stretched pixels don't open; the message says what to do. Surround sound and unusual sound rates are converted to 48 kHz stereo or mono for the export.

**One reference, many photos.** References belong to the project. Choose **Import Photo** and select several photos at once; each one can be matched to the same reference without choosing it again.

## Grade and export many photos and videos

1. In the library, ⌘-click photos and videos to add or remove them, or ⇧-click to select a run. A plain click opens one and clears the rest. The open one always counts as selected.
2. Choose **Grade → Apply to Selected…** (or **Apply…** above the media list). **Apply the same grade** copies the open photo's saved adjustments — exposure, white balance, contrast, curve, colour and any LUT — to every other selected photo. **Match each to the reference** runs **Match to Reference** on each photo separately at the strength you set, using the current match settings and theme rules. **Copy the reference's mood** runs [Copy the Mood](#copy-the-mood) on each photo, and replaces any LUT or style a photo has. **Use a style** adapts one saved [style](#use-a-style) to each photo at the strength you set. The same grade and a style go onto selected videos too, for their whole length; a video uses a style as it was learned. Matching and the mood skip videos, which you match one at a time in **Match**.
3. Choose **File → Export Selected…** (or **Export…** above the media list). Pick a folder, a format for photos (**PNG, 16-bit**, **JPEG**, or JPEG on black or white), one for videos (**H.264** to share, **HEVC**, which is smaller, or **ProRes 422 HQ** to edit) and a name pattern. Photos are written first, then each video in turn, which opens while it is written and uses its chosen range. A file that fails is named at the end, and the rest are still written. `{name}` is the photo's name and `{number}` its place in the list, so `{name}-graded` turns `Beach.jpg` into `Beach-graded.png`. Each file uses that photo's current version and is published with its own export receipt, exactly as a single export. Existing files are never replaced; a number is added instead.

<img src="images/manual/10-many.jpg" width="920" alt="Six selected photos and the Apply sheet">

<sub>1 Select photos. 2 Apply…. 3 Choose what to apply. 4 Apply to all of them.</sub>

<img src="images/manual/05-export.jpg" width="920" alt="The export sheet for several photos">

<sub>1 Export…. 2 The folder. 3 The format. 4 The name pattern.</sub>

### See everything at once

Press **G**, or choose **View → Overview** (⇧⌘G), to see every photo and video in the project with its grade, as tiles. A video shows four frames from across the clip. Press **G** again, or double-click a tile to open it.

* **Hold \\** (or turn on **Originals**) to see all the originals.
* **The colour strip** along the top has one bar for each item, in its average colour, so a warm photo in a cool set stands out even with hundreds of photos. Click a bar to go to that item.
* **Groups** gather photos of one scene: photos that follow each other in similar light, or that show the same things. Turn off **Group by scene** to see one list.
* **Marks** under a tile show what is *not graded*, has *unsaved changes*, has lost its original, or *doesn't fit its group*: its light or colour is far from the rest, judged on what it shares with the photos beside it. Choose one in **Show** to see only those. The button beside the count, such as **2 don't fit**, does the same.
* **Select** tiles as in the library (⌘-click, ⇧-click). **Compare** shows two to four of them large, side by side. **Export** saves the selected photos, or the whole sheet as one picture.
* Drag the size slider, or pinch, to make tiles larger or smaller.
* In a narrow window, **Group by scene**, **Tidy Up** and **Try a Style**, and then **Adjust Together**, **Even Out** and **Compare**, move into the **More** menu (⋯) at the end of the toolbar.
* **Adjust Together** changes every selected photo at once, with sliders for exposure, warmth, tint, contrast and saturation. Each photo keeps its own grade and the change is added to it, so a set gets brighter together and keeps its differences. The tiles change as you drag. **Keep** saves a version of each photo named *Adjusted Together*; **Discard** forgets the change.
* **Even Out** makes a set match. Select the photos that already look right and choose **Even Out**. The other photos in their groups move towards them in exposure, warmth and tint, and the tiles show the result before anything is saved. Hold **\\** to see them as they are now, then choose **Keep** or **Discard**.
* **Try a Style** shows one of your styles on every photo, as it was learned, so you choose a look by how the whole set takes it. Nothing is saved. **Use on Selected…** opens **Apply to Selected** with that style; **Stop** brings back the saved grades.
* **Tidy Up** marks photos that look blurred and photos that are near copies of another, such as a brighter or slightly cropped second shot. Of each set of near copies, a sharp one is left unmarked, then the largest. **Show Blurred** and **Show Near Copies** show only those; **Select Them** selects the marked photos so you can compare them or remove them (⌘⌫). It only suggests: nothing is removed for you, and a soft photo of a dark night or with a blurred background isn't marked.

<img src="images/manual/15-overview.jpg" width="920" alt="The Overview of a summer trip, with Golden Hour tried on every photo and Tidy Up's result: one blurred photo and two near copies">

<sub>1 More: Tidy Up and Try a Style. 2 Show only the blurred photos. 3 A photo's marks: here, blurred and a near copy. 4 The style tried on every photo; Stop brings back the saved grades.</sub>

Even Out compares the parts that two photos both show, so a red coat in one photo doesn't make it look too warm. Light that changes slowly, such as a day from morning to evening, keeps its order; only the photos that jump out of it move. A photo that shares nothing visible with its neighbours is left as it is and named. **Keep** gives each changed photo a new version named *Even Out*, so **Undo** works photo by photo, and a photo you changed in the meantime is left alone and named. Videos are left out.

Tiles are made from your originals with the current grade, the same way export makes them, and kept only in memory. **Settings → Storage → Clear Previews** empties them.

A progress sheet shows what is done, what failed and why, and what remains. A photo that fails, for example because its original is missing, doesn't stop the others. **Cancel** stops after the photo in progress: finished photos keep their new versions or files, and no partial file is left behind. **Pause** lets the photo in progress finish and holds the rest until **Resume**. **Keep Working** puts the sheet away so you can open and grade other photos while it runs; the status bar shows its progress, with **Pause** and **Show**.

Every photo gets a new version, so **Undo** works photo by photo. Regions and protected areas belong to their own photo's pixels, so they are never copied; each photo keeps its own. Videos that a choice can't use are skipped and listed. A batch never approves a grade, never teaches a theme and never counts as a choice the theme learns from.

**One photo.** **File → Export** (⌘E) saves the open photo in the format set in **Settings → Export**, where you can also set the JPEG quality (95% to start; each export records the quality it used). **File → Export Again** (⇧⌘E) saves the open photo in the format and folder you last chose this session, under a new name such as `Beach-graded 2.jpg`, and never replaces a file.

**Size, crop and details.** Exports keep the photo's full size unless you choose a **Size** in **Settings → Export**: web (2048 pixels on the long side), Instagram (1080 wide), a YouTube thumbnail (1280 wide) or 4K. A smaller size is lightly sharpened after resizing so it stays crisp, and a photo is never made larger. A crop set in **Adjust → Crop and Straighten** is always kept. Exported photos keep the original's date, camera, lens, artist and copyright; the place it was taken is left out unless **Include Location** is on.

**A video.** **File → Export** offers **ProRes 422 HQ Master** to keep editing, **H.264 Review Copy** to share, and **HEVC Copy, Smaller**: 10-bit HEVC that is smaller than H.264 for the same picture and plays on recent Macs, iPhones and most sites.

**The colours as a LUT.** A LUT is a small `.cube` file that puts the same colours on pictures in other apps, such as DaVinci Resolve and Final Cut Pro. You can make one from four places:

* a photo or a video: **Export → Colours as a LUT (.cube)…**
* a style: its menu, then **Save as a LUT (.cube)…**
* a before-and-after picture: **Save as a LUT…** in **Learn a Style**

Before you save, the app says how close the file is: *looks the same*, *very close*, or *strong colours differ a little*. It also says what is left out. A LUT carries only colour, so areas, protected places, Clarity and local contrast stay behind. In the other app, use a photo's LUT on ordinary (sRGB) pictures, and a video's LUT on ordinary (Rec. 709) video.

To use a LUT from somewhere else, open a photo and choose **Apply a LUT File…** under **Adjust**. ThemeGrade reads 3D `.cube` files of any usual size.

## Match a reference

1. Import a photo or clip. In **Match**, choose **Photo…** or **Video Frame…**. You can keep up to six references; click one to make it the active reference. **Side by Side** (⌘5) shows the reference next to the result. **Before / After** (⌘2) compares the original with the result.
2. If skin, a logo or a brand colour must stay as it is, open **Protect** first. On a photo, a protected box keeps every colour inside it. Drag a box on the photo, or choose **Skin tones**, **Brand colour** or **Custom region**, and adjust the box before saving it; saved areas are outlined and numbered on the photo while **Protect** is open. **Suggest areas** looks for faces and text on your Mac and lists them as draft boxes: **Use** opens a box so you can adjust it before protecting it, and **Dismiss** removes it. Nothing is protected until you save a box, and the suggestions clear if the photo or its grade changes. On video, draw a mask, save and approve it, then pin it. Review any tracking before you rely on it.
3. Set the strength with the slider or **Subtle**, **Balanced** and **Strong**, then choose **Match to Reference** (⇧⌘M). On a photo, the match opens as a preview beside the reference. Move **Light** under the photo to see more or less of its brightness and contrast, and **Colour** for its warmth and colour strength. **Colour** follows **Light** until you move it. Then choose **Keep Match** (⌘Return) to save it as a new version, or **Discard**. Keeping never approves. Matching again replaces the earlier match and keeps your own changes. A new reference starts at **Balanced** (70%). On video, choose **Review Match…** and apply it.
4. To change what is borrowed from the reference, open **More options** and choose **Full look**, **Colour** or **Tone**, or untick individual items. Under **More options** you can also mark matching areas in both pictures so only that part of the photo changes.
5. **Other ways to match** has more tools. **Full Look Match…** opens a review sheet that fits the whole look into a colour table. When both pictures show the same scene it uses matching colours; otherwise it uses **Palette only**. There you can set colour and tone separately, keep warm skin tones, protect one colour or add up to four colour pairs. **Compare Treatments** puts the current version next to other looks.
6. Turn on the **Colour readout** (⌥⌘3) for a histogram and the colour swatches. **Close to reference** scores the preview against the reference and can change with framing, so always look at the result yourself. On a photo you can enter a target hex value to compare an area with a brand colour.
7. **Approve** marks the current version as final. **Teach This Theme…** approves the current version and adds the photo and its result to the current theme as an example for later matches. ThemeGrade does neither of these for you, and saving or exporting never does them.

<img src="images/manual/02-reference.jpg" width="920" alt="The Match panel beside the reference and the photo">

<sub>1 Change the reference. 2 Match to Reference. 3 Side by Side.</sub>

<img src="images/manual/03-match.jpg" width="920" alt="A match preview below its reference">

<sub>1 Strength. 2 Keep Match. 3 Discard.</sub>

**A reference of the same scene.** When the reference is your photo with a finished look, **Match to Reference** notices and copies the whole look. It works even if the finished picture was cropped, made smaller or saved as a JPEG, or if people, boats or lights moved between the two. A screenshot also works, but crop away captions and buttons first if you can. The preview starts at 100%, and **Strength**, **Keep Match** and **Discard** work as usual. If the finished picture also changes by place, with fog, glow or darker edges, only its overall look is copied and a note under the preview says so. You can add the rest with **Add Area**. The look is saved as a colour table, so the sliders in **Adjust** stay where they were. If you want a match you can change with the sliders, choose **Adjustable Match** beside the preview or under **Other ways to match**.

ThemeGrade uses the ordinary match when you untick items under **More options**, when the photo already has a LUT or a style, and when copying the look would damage your photo, for example by turning light clouds dark. On video, choose **Full Look Match…** yourself, because it changes the whole clip and not only the shot. **Match each to the reference** in **Apply to Selected…** always uses the ordinary match.

**A reference of something else.** The reference doesn't have to show the same scene. When it shows something else, ThemeGrade works out the look from the reference itself and copies its brightness, contrast and colour strength. One picture can't show whether its warmth came from the light that day or from the edit, so warmth is mostly left to you. A line under the match says so. When other readings of the reference look clearly different, they appear under the sliders: **Gentler**, **Stronger**, **Warmth Was the Light** and **Warmth Was the Edit**. Click one to see it, or **First Answer** to go back. ThemeGrade never picks one for you. You can also set **Warmth** in **Adjust**, or copy the mood instead.

<a id="copy-the-mood"></a>**Copy the Mood.** Choose this when the reference shows something else and you want its warmth and colours too, for example a golden sunset on a photo of a lake. It opens as a preview at 100%, with **Light**, **Colour**, **Keep Match** and **Discard**. Lower **Colour** to keep more of your photo's own colours while its light follows the reference. Skin colours change least. Sand and wood look much like skin, so they change less too. It copies how light and colours are spread, not objects: a blue sky stays blue, only warmer. The mood is saved as a colour table, so your sliders stay where they were. If the photo had a LUT or a style, the mood replaces it, and a line under the preview says so. Copying again replaces the earlier mood. It works on photos, not on video yet.

<img src="images/manual/07-protect.jpg" width="920" alt="A protected box on a photo of a city at night">

<sub>1 A protected box. 2 Ways to start one. 3 Suggest areas.</sub>

**Protected areas in Full Look Match.** Protected areas always stay as they are. When the reference shows the same scene, each area also has a choice. **This area only** changes the same colours elsewhere in the photo. **Keep its colours close** or **exact** holds them everywhere, which avoids a visible edge around the area. The number beside it says how much further the match then ends up from the reference. A high number means the area shares its colours with much of the photo.

**Choosing a method.** Full Look Match ignores the ticks under More options. It uses one photo or paused video frame and one reference. For different scenes, choose **Add colour guide**, sample the same material in both pictures and choose **Add pair**. Pairs that conflict need separate regions. If a logo and the sky share a colour, protect the logo. The colour table changes every similar colour in the picture. The ΔE76 reading measures matched samples before any mix or local adjustments; lower is closer. No grade can bring back clipped highlights.

**Matching texture.** Local contrast starts off. **Match** estimates the remaining fine detail from matching areas after the colour fit. **Manual** sets shadows, midtones and highlights separately. Check it at **Actual Pixels (100%)** (⌥⌘0), especially on skin, noise and sharp edges. **Remove local contrast** keeps the colour table, strength and pins, so the grade can still be saved as a .cube.

<img src="images/manual/14-history.jpg" width="920" alt="The History panel">

<sub>1 Versions in History. 2 Approve, which is always your choice.</sub>

### Keep the look as the light changes

Pause and set the range of one shot in **Shots**. Choose the route that fits your clip. Adaptive lighting is an experimental tool: turn on **Settings → General → Show experimental tools** to see it.

* **Fit a new look.** In **Match → Other ways to match → Match Across Frames…**, choose two to five frames. Mark a stable patch, or select an approved track and use **Match Across Frames on** that subject. The first selected frame sets the lighting target. Review every proposed frame after each adjustment. The look covers the clip. Lighting keys cover the chosen interval.
* **Keep a saved look.** Open **Match → Adaptive lighting** and pick a frame with the light you want. Mark a patch that stays in place or measure an approved subject track. Use a neutral surface for white balance. Move the slider toward **Steady** to hold through brief fluctuations, or toward **Responsive** to follow them. Keep intentional fades and inspect skipped frames before applying.
* **Follow a person.** In **Protect**, choose **Find faces and people…** or draw a mask. A suggestion is an editable box. Save and approve the mask, choose **Track Frames** and review the track. Back in **Match**, choose **Correct subject separately** to adjust light before the creative look. Enable **Also adapt background** for a second stable patch outside the track. If the subject crosses it or either reading becomes unreliable, both readings pause. A pin keeps the original appearance on each frame, including changes in brightness. Avoid pinning the area you want to stabilise.
* **Verify the result.** With a reference open, pause the saved grade and choose **Match → Other ways to match → Check colour drift…**. Select **Active reference** for matching views, **Paused frame** for a target within the shot or **Stable patch** for an area that stays put. Choose **Check every frame** and jump to flagged frames. **Unverified** means there is too little evidence to score a match. Repeat for each shot.

[Lighting and camera tests](archive/development-evidence.md#lighting-and-camera-stages-16-to-22) include a controlled lighting change on moving footage. Changes in light direction, clipped detail and moving shadows can still require manual corrections.

Use **Adjust** for manual edits, **History** for versions, approval and theme examples, and **Shots** for video cuts, ranges and output options. In **Adjust**, warmth, tint, contrast and saturation read from −100 to +100 with 0 as no change, and exposure reads in stops. Click a number to type a value; double-click a slider's name to reset it. Drag the points of the **Tone Curve**, and give **Split Tone** a hue and an amount for the shadows and the highlights. On a photo, hold **\\** to see the original, zoom with **⌘+** and **⌘−** or by pinching, and use **Edit → Copy Grade** (⇧⌘C) and **Paste Grade** (⇧⌘V) to give another photo or video the same adjustments and LUT as a new version; its protected areas stay. A video gives the look of the frame shown, and gets a pasted look for its whole length. Right-click a photo, video or project in the library for **Reveal in Finder**, **Export**, **Rename** and the other actions, and right-click a version in **History** to preview or use it. **Use This Clip Again** in Shots adds the same clip to the project a second time, so another part of it can have its own grade; the file isn't copied. While paused, choose **Fit → Actual Pixels (100%)**. On video, **Adjust** has the same exposure, warmth, tint, contrast and saturation controls, and the same **Tone Curve**, **Split Tone** and **Apply a LUT File…**; those three shape the whole clip. Choose **This Shot** or **This Clip** first (**Set In** and **Set Out** in Shots limit This Clip to a range); as with photos, letting go of a slider saves a version for those frames, and **Undo** takes it back. A change the app couldn't save before it closed comes back with **Save Adjustment** (⌘S) and **Discard Changes**. The time under a video reads hours, minutes, seconds and frames from the start of the clip, and **Side by Side** in the viewer picker shows the reference beside the result. Videos in the library show their first frame. Show or hide the library and inspector with **⌥⌘1** and **⌥⌘2**. **Help → Keyboard Shortcuts** lists the rest.

<img src="images/manual/04-adjust.jpg" width="920" alt="The Adjust panel with a before and after view">

<sub>1 The Before / After slider. 2 The sliders. 3 Tone Curve and Split Tone.</sub>

<img src="images/manual/13-shots.jpg" width="920" alt="The Shots panel and the cuts on the timeline">

<sub>1 Detect Shots. 2 The cuts it found. 3 Set In and Set Out.</sub>

**Camera originals.** RAW photos and most Log clips now open with **Import Photo** and **Import Videos**. For finer control, turn on experimental tools, then use **Import → Develop Camera Media** for the source or reference. Log requires a confirmed curve and gamut, a matching technical 3D cube and a compatible file. RAW development covers compatible mosaiced DNG photos and silent numbered CinemaDNG sequences at a fixed frame rate. Try **Highlight roll-off** and **Shadow lift** on camera media or ordinary SDR inputs. Both start at zero. Check bright detail and shadow noise in the SDR rendition before accepting it. Clipped information cannot be recreated. For Log video confirm the file’s range. A developed video reference uses one chosen frame. Leave **Keep existing references** on to add it to your set. **Match → More options → Check Reference Details** shows how the active pair was prepared and the exact reference frame. Keep the camera originals and technical cubes separately for redevelopment.

These [development features](archive/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs) need real camera and changing-light validation. Clipped detail, mixed light and lost tracks can limit matching. [Standard SDR formats](archive/match-look-stage-plans.md#verified-development-formats) remain available directly.

The [offline Mac reviewer](match-look-review.md) supports blinded photo and video comparisons. Development rehearsals are kept separate from customer feedback.

The [workspace plan](../themegrade-spec/27_STAGE_PLANS.md#reference-workspace) tracks the remaining [colour acceptance checks](archive/match-look-stage-plans.md#reference-first-acceptance-sequence) and [architecture upgrades](../themegrade-spec/27_STAGE_PLANS.md#architecture-upgrades).

## Grade part of a photo

In **Adjust**, choose **Add Area** to grade one part by itself. Areas work on photos, not video.

* **Sky, Subject, Person and Background** are found for you, on your Mac. If the photo doesn't seem to have one, the panel says so. Check the tinted outline before you use one, because a smooth wall or water can look like sky. With several people, **Who** picks one.
* **Fading Line** is a graduated filter. Drag on the photo from where the effect is full to where it ends; it fades in between. Use it to darken a bright sky or warm a foreground. Hold Shift to keep it straight.
* **Oval** works the same way around a spot. **Edge Softness** sets how gradually it ends.

<img src="images/manual/06-area.jpg" width="920" alt="A fading line over a desert sky">

<sub>1 Add Area. 2 Full effect starts here. 3 It ends here. 4 The sliders for this area.</sub>

Choose an area in the list and the sliders below change only that area. **Whole Photo** points them back at the whole picture. **Amount** fades the area's grade. **Invert** grades everything outside it. **Keep To** limits a line or an oval to the sky, or keeps it off the subject, so a darkened sky doesn't darken a head or a roof. **Exact Position** places a shape with sliders instead of the mouse.

Letting go of a slider saves one version, and **Undo** works as usual. A photo holds up to eight areas and regions together. Protected areas still win where they overlap. Areas belong to their own photo, so copying a grade, batch grading and .cube files leave them out.

## Make a photo clearer

In **Adjust**, choose **Make Clearer** under **Clarity**. ThemeGrade measures how soft and how grainy the photo is, removes that much blur and brings out fine texture.

* **Sharpness** is how much of the measured blur is removed. It is greyed out when the photo is already sharp.
* **Texture** brings out fine detail such as bark, fabric and stone. It starts lower when the photo may show a face, so skin stays natural.
* **Remove** takes both off.

<img src="images/manual/11-clearer.jpg" width="920" alt="A mountain photo after Make Clearer">

<sub>1 Sharpness. 2 Texture. 3 Remove.</sub>

Zoom to 100% (⌥⌘0) to judge the result. It changes only brightness, so colours keep their hue, and it leaves grain and protected places as they are.

It uses no generative AI: it only sharpens what the photo recorded. If an edge gets a faint halo, lower Sharpness. A photo that is slightly soft comes out clearly sharper. One that is badly out of focus, or shaken so that edges look double, gets better but can't be repaired. It works on photos, not video. It stays with its own photo, so copying a grade, styles and .cube files leave it out.

## Find a grade by picking

**Four Choices…**, under the sliders in **Adjust** or in the **Grade** menu, shows four versions of the open photo. Click the one you like best (or press 1 to 4), and four closer ones appear. After a few picks they differ only a little; choose **Keep Your Pick** to save the last one you picked as a new version. It changes exposure, warmth, contrast and saturation from where the photo is now, and each pick rules out about three quarters of what was left. **Start Over** begins again, and **Cancel** saves nothing.

<img src="images/manual/16-four-choices.jpg" width="920" alt="Four Choices on a photo of a bridge over a bay, after two picks">

<sub>1 Click the version you like best. 2 Your last pick. 3 Keep Your Pick.</sub>

## Search for a command

Press **⌘K** and type what you want to do, such as *warmer*, *export*, *crop* or *scopes*, then press Return. Every menu command is there, plus small steps on the open photo: **Warmer**, **Cooler**, **Brighter**, **Darker**, **More Contrast**, **Less Contrast**, **More Colour** and **Less Colour**, each saved as a version like a slider. The Overview's **Tidy Up**, **Adjust Together** and each style's **Try “…” on Everything** are there too, and open the Overview. Commands that can't run now are greyed.

## Check for colour blindness

**View → See as Colour-Blind** shows the viewer as people with protanopia, deuteranopia or tritanopia see it, so you can check that a red and a green, or a blue and a yellow, still stand apart. Only the picture on screen changes: exports, scopes and matching see the real colours. Choose **Off** to go back; it is always off when ThemeGrade opens.

## Share a before and after

**File → Export → Before and After Card…** saves one JPEG with the original and the graded photo side by side and the photo's name underneath. ThemeGrade's own **Learn a Style** reads such a card back as a style.

## Noise, finish and crop

In **Adjust**, under the sliders:

* **Noise Reduction** smooths grain and colour speckles while keeping edges. It measures how noisy the photo is, so the same setting suits a clean photo and a noisy one. **Show What It Removes** shows the part it takes away, grey where nothing changed. If faces, hair or fabric show up there, it is too strong.
* **Glow** spreads light from the brightest parts into their surroundings. Parts that aren't bright give off no glow.
* **Soft Highlights** rounds off near-white so it stops looking harsh. Nothing darker than light grey changes.
* **Grain** adds fine texture, strongest in the mid-tones. It is the same every time for one photo, and the viewer shows what the export will look like at that size. **Grain Size** makes it finer or coarser.

These are effects added to the photo, not a copy of any film. They stay with their own photo, so copying a grade, styles and .cube files leave them out. They work on photos, not video.

**Crop and Straighten** sets a **Shape** (1:1, 4:5, 9:16, 16:9, 3:2 or 2:3), **Straighten** by up to 45°, the **Crop Size**, and where the crop sits (**Across** and **Down**). A frame on the photo shows what is kept; the rest is dimmed. Straightening crops in just enough to leave no empty corners. The export and the tiles in the Overview use the crop; the original file never changes, and **Reset** shows the whole photo again.

## Scopes

Choose **View → Show Scopes** (⌥⌘3) to show them under the photo or video, then pick one:

* **Summary**: the histogram and the colours from dark to light.
* **Waveform**: brightness across the picture, from 0 (black) to 100 (white), left to right as in the picture.
* **Parade**: the same for red, green and blue side by side, so a cast shows as one channel higher than the others.
* **Vectorscope**: hue as the angle and saturation as the distance from the centre. The small boxes mark pure colours, and the dashed line marks where skin tones usually fall. Real skin covers a curved range around it, so treat it as a rough guide.

## Use a style

A **style** is a look with a name. It belongs to the library, so you can use it on any photo or video in any project. On a video, the styles sit under the reference in **Match**: click one to preview it on the whole clip, set its strength, then choose **Keep Style** or **Discard**. A video uses the style as it was learned; a photo's preview also adjusts to how the photo starts.

1. **Learn one.** In **Match**, choose **Learn from a Before and After…**, choose **Grade → Learn a Style…**, or drop the picture on the **Styles** section. The picture can show two copies of a photo, or one photo split by a straight line, side by side or one above the other. If the before and the after are separate files, choose both at once. Diagonal and curved splits don't work.
2. **Check it.** ThemeGrade guesses where the halves meet and which side is the before. Drag the line, or use the slider and the arrow buttons, if the line is off the join. Choose **Swap Before and After** if the sides are the wrong way round. The check picture puts the before with your style beside the real after. When both sides look the same, the style is right. A straight horizon can look like a join, so always look at the line. A weak result says so, and you have to tick a box to save it.
3. **Save it.** Give it a name and choose **Save Style**, or **Save and Preview on This Photo**.
4. **Use it.** Click the style to preview it on the open photo. Move **Strength**, then choose **Keep Style** (⌘Return) or **Discard**. Keeping saves one new version and never approves. The style replaces any LUT on the photo.
5. **Use it on many photos and videos.** Select them in the library and choose **Grade → Apply to Selected… → Use a style**.
6. **Mix styles.** **Mix Styles…**, under the styles or in the **Grade** menu, puts up to four styles at the corners of a square. Drag the dot between them and the open photo shows the mix. An empty corner means no change, so dragging towards it makes the mix gentler. **Save as Style** keeps the mix as a new style of its own.

<img src="images/manual/08-learn.jpg" width="920" alt="The Learn a Style sheet">

<sub>1 The line between the halves. 2 Swap Before and After. 3 The check picture. 4 Save Style.</sub>

<img src="images/manual/09-style.jpg" width="920" alt="A style previewed on a photo of sand dunes">

<sub>1 Click a style. 2 Strength. 3 Keep Style.</sub>

<img src="images/manual/17-mix.jpg" width="920" alt="Mix Styles, with Golden Hour, Teal Evening and Faded Film in three corners and a sunset coast as the preview">

<sub>1 A style for each corner. 2 Drag the dot between them. 3 Save as Style.</sub>

**Adapting.** Pasting the same numbers onto every photo goes too far on some and not far enough on others. **Adapt to this photo** first moves exposure, contrast and saturation part of the way towards the picture the style was learned from, and the line under **Strength** says by how much. These are the ordinary **Adjust** sliders, so you can change them after keeping the style. On a dark photo it also lifts the shadows just enough to keep their detail, and the line then shows **blacks**. Untick it to use the style exactly as learned.

**Your own grades.** **Save This Grade as a Style…** keeps the open photo's adjustments and LUT under a name. Protected areas, regions and local contrast stay with the photo.

**Rename and remove.** Use the menu beside a style. Photos that already use a removed style keep their look, and Undo (⌘Z) puts the style back.

**Limits.** A style changes colour and tone across the whole picture. It can't copy a new sky, retouching, sharpening or light added to one area. A split picture only shows the colours beside its line, so a style learned from one is less certain about other colours than one learned from two copies.

## Unsaved changes and moved originals

If ThemeGrade closes before you save a change, for example after a crash or power cut, the next launch offers it back. **Restore** (Return) puts the change back on the photo or clip, still unsaved; save or discard it from the strip at the bottom of the window. **Decide Later** (Esc) keeps it for the next launch, and **Discard** deletes it.

ThemeGrade links to photos and videos where they are, so the library stays small. This includes phone photos (HEIC and ProRAW). If a linked file is moved, renamed or edited in another app, the viewer says it can't find the original. Choose **Locate Original…** and pick the same file. If you moved a whole folder, choose **File → Find Originals…** and pick the new folder: ThemeGrade finds every file by its content, also after renaming. The sample is copied into the library, so it always opens.

If macOS ever reads a phone photo slightly differently after an update, a line under the photo says so. Your grades don't change.

## Remove things and free space

Anything you add can be removed. Right-click a photo, video, project, version, style or theme, or use the **⋯** menu beside it. **⌘⌫** removes the open photo and any you selected. Nothing asks first: **Undo** (⌘Z) puts it back, and so does the **Undo** button that appears at the bottom of the window. ThemeGrade never deletes your original files.

What you remove waits in **Recently Deleted** for 30 days: at the foot of the library, or **File → Recently Deleted…**. Put things back from there, delete one for good, or choose **Empty Now** to free the space at once. ThemeGrade says how much it freed.

* **Versions.** The **⋯** menu beside **Versions** keeps only the current version, or deletes the previews you tried and didn't keep. The original and an approved version always stay.
* **Theme examples.** **Withdraw** an example or a rule and the theme forgets it from then on. A theme that a project uses can't be deleted; choose another theme there first.
* **Settings → Storage** shows what each project, the records of exports and the previews take up, with a button beside each.

**Backups.** ThemeGrade copies your library once a week and keeps the last three. **Settings → Storage** restores one: your library goes back to how it was, the next time ThemeGrade opens, and the library it replaced is kept in the list. **File → Back Up Library…** saves a copy where you choose, such as another disk. A backup holds your grades, areas, styles and themes, not your original photos and videos.

**Copies from ThemeGrade 0.2.** Version 0.2 kept a large copy of every phone photo. In **Settings → Storage**, choose **Use My Originals…** and the folder with your originals. A copy is replaced only when its original gives exactly the same picture.

## Move a project to another Mac

Choose **File → Save Project Bundle**. **Include Original Sources…** copies the original files in; **Linked Originals…** makes a smaller bundle, and the other Mac asks you to locate each original. On the other Mac, choose **File → Open ThemeGrade Bundle…**. A bundle appears as a folder named `.themegrade`. Opening a bundle of a project that is already in the library changes nothing, and an older copy of a project that has changed since is refused.

## Share a theme

To send a theme to someone, open **Themes** in the library, choose the theme's **⋯** menu, then **Export Theme…**. The sheet shows the theme, its version, its rules and its example photos. The file includes each example photo and its result at preview size, and any reference picture they used. Your original files stay on this Mac. Turn on **Look only** to leave every picture out. The file then holds only the theme's rules, so the copy can match differently from yours. Look only needs at least one rule. To add a theme someone sent you, choose **File → Import Theme…**. It arrives as a new theme, and no project switches to it until you choose it. If you already have a theme with the same name, the new one is called "Name (imported)" and yours stays unchanged. A theme that is already in your library isn't imported again. A damaged, altered or oversized file is refused and nothing is imported. Exporting and importing never approve a grade or teach a theme, and nothing is uploaded.

## Sample images

The sample photo is NASA's Apollo 17 "Blue Marble" and the reference is NASA's "Blue Marble 2002". Both are NASA public-domain images; their use does not imply endorsement by NASA.

The photographs in this guide's pictures are CC0 photos from Wikimedia Commons. Their photographers are named at the end of the [README](../README.md).
