<div align="center">

<img src="docs/images/logo.png" width="88" alt="ThemeGrade logo">

# ThemeGrade

### Automatic Grading Machine. Give a reference and we try to recreate m!

Colour grading by example, for the Mac. Pick a reference, match it, fine-tune one part of the picture, and export.
Your media never has to leave your computer.

![macOS 14 or later](https://img.shields.io/badge/macOS-14_or_later-2b2d31?style=flat-square&logo=apple) ![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-2b2d31?style=flat-square) ![Works offline](https://img.shields.io/badge/works-offline-b9e87f?style=flat-square) ![Development build](https://img.shields.io/badge/status-development_build-f2b45f?style=flat-square)

[Install](#install) · [What it does](#what-it-does) · [How well it works](#how-well-it-works) · [Picture manual](#picture-manual) · [Build it](docs/development.md)

<img src="docs/images/hero.jpg" width="920" alt="ThemeGrade showing a mountain lake before grading on the left and after grading on the right">

</div>

## Install

On an Apple Silicon Mac with macOS 14 or later, paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/TiggieF/ColourGrade2/main/install.sh | bash
```

The [installer](install.sh) downloads the latest release, checks its SHA-256 checksum, puts `ThemeGrade.app` in Applications and opens it. It's short, so you can read it first. A previous copy goes to the Trash.

> **About the download.** The current release is 0.2.0, from 17 December 2026. Everything added since then comes in the next release: **Copy the Mood**, the Overview, video with the photo tools, scopes, crop, noise reduction and finish, HEVC, and the tools in the last rows of the table below. If you have 0.1.0, the same command updates it and keeps your projects.

<details>
<summary><b>Install by hand</b></summary>
<br>

Download `ThemeGrade-macos-arm64.zip` from the [latest release](https://github.com/TiggieF/ColourGrade2/releases/latest), unzip it and drag **ThemeGrade** into Applications.

This is a development build that Apple hasn't notarized, so macOS blocks the first launch after a browser download. Open it once, then choose **System Settings → Privacy & Security → Open Anyway**. The one-line installer downloads with `curl`, which macOS doesn't quarantine, so it skips this step.

</details>

## What it does

### Copy a finished look

Have a finished picture of the same scene? **Match to Reference** notices, works out the whole grade and puts it on your photo. It still works if the finished picture was cropped, made smaller or saved as a JPEG.

<img src="docs/images/copy-a-look.jpg" width="920" alt="A plain photo of a beach at dusk, a small finished picture of the same beach with a warm pink and gold sky, and ThemeGrade's large result with the same colours">

<sub>Real output. The typical colour difference from the finished picture fell from 18.9 to 0.7 (median ΔE76 over the whole photo).</sub>

### Turn any before-and-after into a style

Found a before-and-after picture you like? ThemeGrade learns the edit between the two halves and saves it as a named style. One click then puts it on any photo, and it adjusts to how that photo starts.

<img src="docs/images/styles.jpg" width="920" alt="A misty lake, a foggy forest and a city street at night, each in its original form and in three learned styles: Golden Hour, Teal and Orange, and Quiet Fog">

### Give a whole shoot one look

Select your photos, pick a style or a reference, and grade them all at once. Every photo gets its own version, so undo works photo by photo.

<img src="docs/images/whole-shoot.jpg" width="920" alt="Six photos, each split down the middle with the original on the left and the Golden Hour style on the right">

### Give a group of photos one mood

The reference doesn't have to show the same place. Select a group of photos and choose **Copy the reference's mood**. Each photo gets the reference's light and colours, worked out from where that photo starts. Skin changes least.

<img src="docs/images/copy-the-mood.jpg" width="920" alt="A beach at sunset as the reference, beside six photos of other places, each split with the original on the left and a version with the sunset's warm light on the right">

<sub>Real output at full strength: one sunset, and six photos of other places. A night sky stays blue, because only the mood is copied. For a lighter touch, lower the strength or choose **Match each to the reference**.</sub>

### Grade one part of the picture

Deepen a pale sky and leave the ground as it is. **Add Area** finds the **sky**, **subject**, **people** or **background** for you. You can also drag a **fading line**, the graduated filter photographers use for skies, or place an **oval**.

<img src="docs/images/fading-line.jpg" width="920" alt="Sand dunes under a pale sky, a fading line dragged down from the top of the sky, and the result with a deeper sky">

### Start from the original colours

Phones and cameras often film in a flat, grey format. ThemeGrade recognises labelled clips and restores their colours before you grade. If a flat clip doesn't say how it was filmed, you compare the likely formats on your own footage and pick one. It covers 20 camera formats.

<img src="docs/images/restore-colours.jpg" width="920" alt="The same video frame twice: flat and grey on the left, with its colours restored on the right">

### Make a photo clearer

**Make Clearer** measures how soft and grainy a photo is, removes that much blur and brings out fine texture. It uses no generative AI, and it goes easy on faces.

<img src="docs/images/make-clearer.jpg" width="920" alt="A close crop of a snowy mountain, soft on the left and clearly sharper on the right">

### Everything else in the app

All of this is built too:

| | |
|---|---|
| **Protect what matters** | Keep skin, a logo or a brand colour as it is while everything else changes. It can also suggest faces and text to protect. |
| **Grade video** | Finds the shots, gives each its own grade and follows changing light. Sliders, curves, `.cube` files and styles work on video as on photos. Exports ProRes masters, H.264 or smaller 10-bit HEVC with the original audio. |
| **Fine-tune by hand** | Exposure, warmth, tint, contrast, saturation, tone curve, split toning and `.cube` files, with a waveform, parade and vectorscope. |
| **Finish for posting** | Crop and straighten with shapes for posting, noise reduction, glow, soft highlights and grain, and sizes for the web, Instagram, YouTube or 4K. Exports keep the camera details and leave out the place unless you ask. |
| **See the whole shoot** | The Overview shows every photo and video with its grade. Even Out makes a set match, Adjust Together moves them as one, Try a Style shows a look on all of them, and Tidy Up points out blurred shots and near copies. |
| **Find a look without sliders** | Four Choices shows four versions and narrows down with each pick. Mix Styles blends up to four looks with one dot. ⌘K finds any command by typing it. |
| **Never lose work** | Every grade is a version you can return to. Unsaved changes come back after a crash. |
| **Fit into your workflow** | Opens camera RAW, iPhone HEIC and Display P3 photos, and H.264, HEVC and ProRes video up to 4K. Exports 16-bit PNG, JPEG, `.cube`, before-and-after cards and Final Cut Pro XML. |
| **Check for everyone** | See the picture as people with the three common kinds of colour blindness see it. |
| **Stay private** | Everything runs on your Mac, with no account. An optional cloud planner is off by default. It uses your own Anthropic key, sends small previews only when you use it, and lists what it sent. |

ThemeGrade suggests and you decide. It never approves a grade for you, and it learns only from the looks you choose to teach it.

## How well it works

We tested the current source ourselves, on photos kept back from tuning. The edits to copy were made by scripts, many with ThemeGrade's own controls, so a real photographer's edit can be harder. Nobody outside has repeated these tests yet.

| | | Tested on | Likely range |
|---|---|---|---|
| **98%** | of finished pictures of the same scene are noticed. The copied look is then typically too close to tell apart | [31 photos, 124 tests](docs/how-it-works.md#same-scene) | 95 to 100% |
| **83%** | of matches from a *different* scene end up closer to the right look than the untouched photo | [31 photos, 310 tests](docs/how-it-works.md#different-scene) | 77 to 88% |
| **21%** | closer to the right look, averaged over all of those matches | [the same tests](docs/how-it-works.md#different-scene) | 18 to 25% |
| **98%** | of softened photos end up closer to the sharp original with **Make Clearer** | [16 photos, 576 tests](docs/how-it-works.md#make-clearer) | 95 to 100% |
| **2 seconds** | to copy a whole look, and 0.8 for a match from a different scene, 95% of the time | [one Mac, with an M2 Pro](docs/how-it-works.md#speed) | Slower on older Macs |

It isn't perfect. A match from a different scene can look too subtle, the sky finder can mistake bright rock for sky, and areas, noise reduction, crop and **Make Clearer** work on photos but not on video yet. [How it works, and how well](docs/how-it-works.md) has every result, the limits and the maths.

## Picture manual

The numbers in each picture match the numbers below it.

**Start here:** [1 Open](#1--open-your-photos-or-video) · [2 Pick a look](#2--pick-the-look-you-want) · [3 Match](#3--match-and-keep-it) · [4 Fine-tune](#4--fine-tune) · [5 Export](#5--export)
<br>**Go further:** [6 One area](#6--grade-one-area) · [7 Protect](#7--protect-colours) · [8 Learn a style](#8--learn-a-style) · [9 Use a style](#9--use-a-style) · [10 Many photos](#10--grade-many-photos-at-once) · [11 Clearer](#11--make-a-photo-clearer) · [12 Flat video](#12--restore-flat-video) · [13 Shots](#13--grade-video-shot-by-shot) · [14 Go back](#14--go-back-to-any-version) · [15 Whole shoot](#15--see-and-tidy-the-whole-shoot) · [16 Four Choices](#16--find-a-grade-by-picking) · [17 Mix styles](#17--mix-styles)

### 1 · Open your photos or video

<img src="docs/images/manual/01-start.jpg" width="920" alt="The start screen, with Import Photo, the drop area and Try the sample numbered 1 to 3">

1. Choose **Import Photo** or **Import Video**.
2. Or drop your files anywhere on the window.
3. Just looking? **Try the sample** opens a photo and a reference, ready to match.

### 2 · Pick the look you want

<img src="docs/images/manual/02-reference.jpg" width="920" alt="The Match panel beside a reference picture and the photo, with Change, Match to Reference and Side by Side numbered 1 to 3">

1. Choose a **reference**: a photo or a video frame with colours you like. Use **Change** to swap it.
2. Choose **Match to Reference**.
3. **Side by Side** shows the reference above your photo.

### 3 · Match, and keep it

<img src="docs/images/manual/03-match.jpg" width="920" alt="A match preview, with the Strength slider, Keep Match and Discard numbered 1 to 3">

1. You see a preview first. Move **Strength** for more or less of the look.
2. **Keep Match** saves it as a new version.
3. **Discard** puts everything back.

A reference of the *same* scene copies the whole look. A reference of something else gives a gentler match. For its warmth and colours too, choose **Copy the Mood**.

### 4 · Fine-tune

<img src="docs/images/manual/04-adjust.jpg" width="920" alt="The Adjust panel with a before and after view, the sliders and the tone curve numbered 1 to 3">

1. Choose **Before / After** and move this slider to compare.
2. Drag a slider to change the photo. Click a number to type it, or double-click a name to reset it.
3. Open **Tone Curve** and **Split Tone** for finer control.

### 5 · Export

<img src="docs/images/manual/05-export.jpg" width="920" alt="The export sheet for six photos, with Export, the folder, the format and the name numbered 1 to 4">

1. For one photo, use **Export** at the top right. For several, select them and choose **Export…** here.
2. Choose a folder.
3. Pick **PNG, 16-bit** for the best quality, or **JPEG** to share.
4. Name the files. `{name}` is the photo's own name. Nothing is ever replaced.

The **Export** menu can also save the colours as a LUT (a `.cube` file) for other apps, and tells you how close the file is. For video it offers a **ProRes 422 HQ Master** and an **H.264 Review Copy**.

### 6 · Grade one area

<img src="docs/images/manual/06-area.jpg" width="920" alt="A fading line over the sky above sand dunes, with Add Area, the two ends of the line and the Exposure slider numbered 1 to 4">

1. In **Adjust**, choose **Add Area**, then **Sky**, **Subject**, **Person**, **Background**, **Fading Line** or **Oval**.
2. For a fading line, start the drag where the effect should be full.
3. Let go where it should end. The red tint shows what will change.
4. The sliders now change only that area. Choose **Whole Photo** to go back.

### 7 · Protect colours

<img src="docs/images/manual/07-protect.jpg" width="920" alt="A city at night with a small protected box on a lit arch, and the Protect panel numbered 1 to 3">

1. In **Protect**, drag a box on the photo. Everything inside keeps its colours as you grade.
2. Or start from **Skin tones**, **Brand colour** or **Custom region**.
3. **Suggest areas** looks for faces and text. You decide which ones to use.

### 8 · Learn a style

<img src="docs/images/manual/08-learn.jpg" width="920" alt="The Learn a Style sheet, with the line between before and after, Swap, the check picture and Save Style numbered 1 to 4">

Choose **Learn from a Before and After…** in **Match**, and open the picture.

1. Check that the line sits on the join. Drag it if it doesn't.
2. If the sides are the wrong way round, choose **Swap Before and After**.
3. Look at the check picture. If both halves look the same, the style is right.
4. Give it a name and choose **Save Style**.

### 9 · Use a style

<img src="docs/images/manual/09-style.jpg" width="920" alt="A style previewed on sand dunes, with the style, the Strength slider and Keep Style numbered 1 to 3">

1. Click a style to preview it.
2. Set the **Strength**.
3. Choose **Keep Style**, or **Discard**.

### 10 · Grade many photos at once

<img src="docs/images/manual/10-many.jpg" width="920" alt="Six selected photos and the Apply sheet, with the selection, Apply, Use a style and the Apply to 6 Photos button numbered 1 to 4">

1. ⌘-click the photos you want, or ⇧-click for a whole run.
2. Choose **Apply…**.
3. Copy the open photo's grade, match each photo to the reference, or use a style.
4. Choose **Apply**. Protected areas are never copied between photos.

### 11 · Make a photo clearer

<img src="docs/images/manual/11-clearer.jpg" width="920" alt="A mountain photo after Make Clearer, with Sharpness, Texture and Remove numbered 1 to 3">

In **Adjust**, choose **Make Clearer** under **Clarity**.

1. **Sharpness** sets how much of the blur is removed.
2. **Texture** brings out bark, fabric and stone.
3. **Remove** takes both off.

Zoom to 100% to judge it. It helps a photo that is slightly soft. It can't rescue one that is badly out of focus.

### 12 · Restore flat video

<img src="docs/images/manual/12-formats.jpg" width="920" alt="A flat clip shown in six camera formats, with Compare Formats, the chosen format and Use This Format numbered 1 to 3">

Labelled clips, such as iPhone HDR and Apple Log, are restored by themselves. For a flat clip with no label:

1. Choose **Compare Formats…** in the notice.
2. Pick the one where skin, sky and greys look natural. If you know the camera, pick its name.
3. Choose **Use This Format**. You can change it later and keep your grade.

### 13 · Grade video shot by shot

<img src="docs/images/manual/13-shots.jpg" width="920" alt="The Shots panel, with Detect Shots, the cuts on the timeline and Set In numbered 1 to 3">

1. In **Shots**, choose **Detect Shots**.
2. Check the cuts it found. Choose **Add Cut Here** for any it missed.
3. Use **Set In** and **Set Out** to choose which frames a change covers. Then grade in **Match** and **Adjust** as usual.

### 14 · Go back to any version

<img src="docs/images/manual/14-history.jpg" width="920" alt="The History panel, with a version and Approve numbered 1 and 2">

1. Every change is kept in **History**. Click a version to preview it, then use it.
2. **Approve** marks a version as final. ThemeGrade never does that for you.

### 15 · See and tidy the whole shoot

<img src="docs/images/manual/15-overview.jpg" width="920" alt="The Overview of a summer trip, with Golden Hour tried on every photo and Tidy Up's result, with More, Show Blurred, a photo's marks and the tried style numbered 1 to 4">

Press **G** to see every photo as a tile, grouped by scene.

1. **More** (⋯) holds **Tidy Up** and **Try a Style** when the window is narrow.
2. **Tidy Up** finds blurred photos and near copies. **Show Blurred** or **Show Near Copies** shows only those. Nothing is removed unless you remove it.
3. The marks under a tile say why it was picked out.
4. **Try a Style** shows one style on every photo. **Use on Selected…** applies it; **Stop** brings back your grades.

### 16 · Find a grade by picking

<img src="docs/images/manual/16-four-choices.jpg" width="920" alt="Four Choices on a photo of a bridge over a bay, with a version, Your pick and Keep Your Pick numbered 1 to 3">

Choose **Four Choices…** under the sliders in **Adjust**.

1. Click the version you like best. Four closer ones appear.
2. **Your pick** shows the last one you chose. A few picks are usually enough.
3. Choose **Keep Your Pick** to save it as a new version.

### 17 · Mix styles

<img src="docs/images/manual/17-mix.jpg" width="920" alt="Mix Styles, with the corner menus, the dot and Save as Style numbered 1 to 3">

Choose **Mix Styles…** under the styles in **Match**.

1. Put a style in each corner, or leave one empty for a lighter mix.
2. Drag the dot between them. The picture shows the mix.
3. Name it and choose **Save as Style**. It is an ordinary style you can rename or remove.

### Handy keys

| | | | |
|---|---|---|---|
| ⌘O | Import a photo | ⌘2 | Before / After |
| ⇧⌘O | Import a video | ⌘5 | Side by Side |
| ⇧⌘M | Match to Reference | hold \\ | See the original |
| ⌘Return | Keep the preview | ⌥⌘0 | Zoom to 100% |
| ⇧⌘C, ⇧⌘V | Copy and paste a grade | ⌘E | Export |
| ⌘K | Search for any command | G | Overview of everything |

Need more? The [full user guide](docs/user-guide.md) covers every tool in detail.

---

<div align="center">

**ThemeGrade** · an early development build · [User guide](docs/user-guide.md) · [How it works](docs/how-it-works.md) · [Build it yourself](docs/development.md)

<sub>The photographs are by [Ganapathy Kumar](https://commons.wikimedia.org/wiki/File:Shoreline_at_sunset_(Unsplash).jpg), [Breanna Galley](https://commons.wikimedia.org/wiki/File:Desert_Dunes_in_New_Mexico_(Unsplash).jpg), [s w](https://commons.wikimedia.org/wiki/File:Misty_mountains_along_the_lake_(Unsplash).jpg), [Thomas Griesbeck](https://commons.wikimedia.org/wiki/File:Heavy_fog_above_a_forest_(Unsplash).jpg), [Zoltan Kovacs](https://commons.wikimedia.org/wiki/File:City_from_docks_at_night_(Unsplash).jpg), [Nicolai Berntsen](https://commons.wikimedia.org/wiki/File:New_York_city_center_street_at_night-time_(Unsplash).jpg), [Logan Troxell](https://commons.wikimedia.org/wiki/File:Moraine_Lake_by_surrounded_by_trees_and_mountains_(Unsplash).jpg), [Annie Spratt](https://commons.wikimedia.org/wiki/File:A_beach_in_Sydney,_Australia.jpg), [Chris Leipelt](https://commons.wikimedia.org/wiki/File:(NOT_A)_Drone_view_of_golden_gate_bridge_(Unsplash).jpg), [Justin Bisson Beck](https://commons.wikimedia.org/wiki/File:4th_of_July_Maine_sunset_(Unsplash).jpg), [ben o'bro](https://commons.wikimedia.org/wiki/File:53rd_St_Sunrise_(Unsplash).jpg), [Issara Willenskomer](https://commons.wikimedia.org/wiki/File:98116,_Seattle,_United_States_(Unsplash).jpg), [Nicolas Picard](https://commons.wikimedia.org/wiki/File:A_black_forest_walk_(Unsplash).jpg), [Mehmet Kürşat Değer](https://commons.wikimedia.org/wiki/File:A_mountain_under_the_stars_(Unsplash).jpg) and [Joshua Ness](https://commons.wikimedia.org/wiki/File:A_Night_on_Natchez_Trace_Bridge_(Unsplash).jpg), all CC0. We made the finished beach picture, the before-and-after pairs, the soft mountain photo, the shaky and second shots of the Sydney beach and the flat clip from them, to show what the app does. Every result is real output from ThemeGrade. The landscape at the top was drawn by computer. The sample project uses NASA's public-domain images [*The Blue Marble*](https://science.nasa.gov/earth/earth-observatory/the-blue-marble-from-apollo-17-1133/) and [*Blue Marble 2002*](https://science.nasa.gov/resource/blue-marble-2002/).</sub>

<sub>ThemeGrade is free to use, change and share under the [MIT licence](LICENSE). The photographs keep their own terms, given above.</sub>

</div>
