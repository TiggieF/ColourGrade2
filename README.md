<div align="center">

<img src="docs/images/logo.png" width="88" alt="ThemeGrade logo">

# ThemeGrade

### Automatic Grading Machine. Give a reference and we try to recreate m!

Colour grading by example, for the Mac. Pick a reference, match it, fine-tune one part of the picture, and export.
Your media never has to leave your computer.

![macOS 14 or later](https://img.shields.io/badge/macOS-14_or_later-2b2d31?style=flat-square&logo=apple) ![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-2b2d31?style=flat-square) ![Works offline](https://img.shields.io/badge/works-offline-b9e87f?style=flat-square) ![Development build](https://img.shields.io/badge/status-development_build-f2b45f?style=flat-square)

[Install](#install) · [What it does](#what-it-does) · [How well it works](#how-well-it-works) · [User guide](docs/user-guide.md) · [Build it](#build-from-source)

<img src="docs/images/hero.jpg" width="920" alt="ThemeGrade showing a mountain lake before grading on the left and after grading on the right">

</div>

## Install

On an Apple Silicon Mac with macOS 14 or later, paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/TiggieF/ColourGrade2/main/install.sh | bash
```

The [installer](install.sh) downloads the latest release, checks its SHA-256 checksum, puts `ThemeGrade.app` in Applications and opens it. It's short, so you can read it first. A previous copy goes to the Trash.

> **About the download.** The current release is 0.1.0, from 13 December 2026. Features marked **New** below came later. To use them now, [build from source](#build-from-source).

<details>
<summary><b>Install by hand</b></summary>
<br>

Download `ThemeGrade-macos-arm64.zip` from the [latest release](https://github.com/TiggieF/ColourGrade2/releases/latest), unzip it and drag **ThemeGrade** into Applications.

This is a development build that Apple hasn't notarized, so macOS blocks the first launch after a browser download. Open it once, then choose **System Settings → Privacy & Security → Open Anyway**. The one-line installer downloads with `curl`, which macOS doesn't quarantine, so it skips this step.

</details>

## What it does

### Copy a finished look

Have a finished picture of the same scene? **Match to Reference** notices, works out the whole grade and puts it on your photo (New). It still works if the finished picture was cropped, made smaller or saved as a JPEG, or if people and lights moved in between. Brighter tones stay brighter than darker ones, so gradients stay clean (New). For more control, **Full Look Match** lets you compare first, hold chosen colours and export the look as a `.cube` file.

<img src="docs/images/full-look-match.jpg" width="920" alt="A finished reference frame above, and the matched photo below with the same warm light and contrast">

<sub>Real output. The typical colour difference from the reference fell from 16.3 to 0.6 (median ΔE76, measured on pixels the match didn't learn from).</sub>

### Turn any before-and-after into a style · New

Found a before-and-after picture you like? ThemeGrade finds the two halves, learns the edit between them and saves it as a named style. Then one click puts it on a photo, or on a whole batch. Each style adjusts to how the new photo starts, so dark photos keep their shadow detail.

<img src="docs/images/styles.jpg" width="920" alt="One photo in its original form and in three learned styles: Golden Hour, Teal Night and Faded Film">

### Grade one part of the picture · New

Darken a sky without touching the mountains. **Add Area** finds the **sky**, **subject**, **people** or **background** for you. You can also drag a **fading line**, the graduated filter photographers use for skies, or place an **oval**. Every area has its own sliders.

<img src="docs/images/fading-line.jpg" width="920" alt="A fading line dragged across the sky, with full effect at the top and none below the mountains">

### And the rest of the job

| | |
|---|---|
| **Make a photo clearer** · New | Measures how soft and grainy a photo is, removes that much blur and brings out fine texture. It never invents detail, and it goes easy on faces. |
| **Protect what matters** | Keep skin, a logo or a brand colour exactly as it is while everything else changes. It can also suggest faces and text to protect (New). |
| **Grade a whole shoot** · New | Match, style and export many photos at once. Each one gets its own version, so undo works photo by photo. |
| **Grade video** | Finds the shots, gives each its own grade and follows changing light. Exports ProRes masters or H.264 review files with the original audio. |
| **Fine-tune by hand** | Exposure, warmth, tint, contrast, saturation, tone curve, split toning and `.cube` files. |
| **Never lose work** | Every grade is a version you can return to. Unsaved changes come back after a crash (New). |
| **Start from the original colours** | Recognises iPhone HDR, Apple Log and other labelled video, and restores its colours before you grade. If a flat clip doesn't say how it was filmed, you compare the likely formats on your own footage and pick one. Covers 20 camera formats (New). |
| **Fit into your workflow** | Opens camera RAW, iPhone HEIC and Display P3 photos, and H.264, HEVC and ProRes video up to 4K. Exports 16-bit PNG, JPEG, `.cube` and Final Cut Pro XML. |

ThemeGrade suggests and you decide. It never approves a grade for you, and it learns only from the looks you choose to teach it.

## Your first grade

1. Choose **Import Photo**, **Import Video** or **Try the sample**.
2. In **Match**, pick a photo or video frame with the look you want.
3. Choose **Match to Reference**, set the strength and choose **Keep Match**.
4. Refine it in **Adjust**, protect areas in **Protect**, then **Export**.

A step bar above the photo always shows what comes next. The [user guide](docs/user-guide.md) covers everything else.

## How well it works

These are our own tests of the current source, on photos kept back from tuning. Speeds are from a MacBook Pro with an M2 Pro chip.

| | Result |
|---|---|
| Match from a finished picture of the **same** scene | Noticed in 98% of pairs. The result is typically 0.45 from the right look, where the sliders alone get to 4.4 (average CIEDE2000; about 1 is just visible) |
| Match from a photo of a **different** scene | 21% closer to the right look than leaving the photo alone, and better in 83% of pairs |
| A style on a photo that starts out differently | 33% closer than pasting the same edit on |
| Following a mask through video | Agrees with OpenCV, the standard library for it, to a thousandth of a pixel |
| Finding the two halves of a before-and-after | Right in 98% of our test pictures |
| **Make Clearer** on a softened photo | Closer to the sharp original in 98% of 576 tests, with 2.6 times the gain of ordinary sharpening |
| Sky outline | 98.7% of pixels right on a typical photo, 89.4% on the hardest tenth |
| Speed of **Match to Reference** | Within 0.8 seconds for a different scene and 2 seconds when it copies a whole look, 95% of the time |
| Speed of **Full Look Match** | The main calculation takes under 2 seconds, 95% of the time |
| Speed of **Make Clearer** | Under a second for 24 megapixels |
| Moving a slider on one area of a 12-megapixel photo | Redraws in 24 milliseconds |

**Where it still falls short**

- A match from a different scene is careful, so it can look too subtle. One picture can't show whether its warmth came from the light or the edit, so ThemeGrade mostly leaves warmth to you and says so.
- A copied look changes colours, not places. If the finished picture has added fog, glow or darker edges, ThemeGrade copies its overall look and says so.
- The sky finder can mistake bright rock or sea for sky. Check the red tint before you grade.
- For faded, low-colour looks, it can guess the wrong half as the "before". It tells you when it isn't sure, and one click swaps them.
- Areas and **Make Clearer** work on photos, not on video yet.
- HDR video becomes normal video, because ThemeGrade doesn't export HDR. The camera formulas are checked against the makers' published numbers, but no clip straight from a Log camera has been tried yet.
- **Make Clearer** helps a photo that is slightly soft. It can't repair one that is badly out of focus or shaken, because that detail was never recorded.

The [stage plans](docs/next-stage-plans.md) record every test, including the ones that missed their mark.

<details>
<summary><b>Under the bonnet</b></summary>
<br>

- **Full Look Match is a convex optimisation problem.** It solves for a colour table of 17 × 17 × 17 points at once, under rules that keep tones in order and protected colours in place. The solver is written in Swift on Apple's Accelerate library. It came within 0.005% of an independent solver on ten test problems.
- **Noticing the same scene is geometry.** It finds matching corners in the two pictures and works out how one was cropped, scaled or tilted. Then it checks that the detail really lines up, and that the copied look doesn't turn the photo's own light and dark around.
- **Matching a different scene uses a small regression.** It was trained on photos with known edits, so it can tell a look from its scene. It's a short table of numbers, not a large neural network.
- **Sharpening is measured, then solved.** Blurring a photo again weakens its sharp edges much more than its soft ones, and that shows how soft it was to begin with. A Wiener filter, the linear filter with the least average error for that much blur and grain, then undoes it.
- **Colour runs on the GPU with Metal.** A matching CPU version takes over when Metal isn't available.
- **Every grade is a recipe.** The app stores the steps and leaves your original alone, so a saved version can always be drawn again.

</details>

## Private by default

Matching, styles, areas and export all run on your Mac. Your photos, videos and library stay there, and there's no account.

There's one optional extra, off by default: a cloud planner that suggests grades through the Anthropic API with your own key, kept in the macOS Keychain. It sends small previews and the grade details only when you use it, and it lists what each request included.

## Build from source

You need Xcode on an Apple Silicon Mac and [`uv`](https://docs.astral.sh/uv/).

```bash
git clone https://github.com/TiggieF/ColourGrade2.git
cd ColourGrade2
tools/themegrade bootstrap
tools/themegrade package
open dist/ThemeGrade.app
```

Run the tests with `tools/themegrade test-native` and `tools/themegrade test-worker`.

| Read next | |
|---|---|
| [User guide](docs/user-guide.md) | Every tool, step by step |
| [Developing ThemeGrade](docs/development.md) | Tests, benchmarks and releases |
| [Specification](themegrade-spec/00_START_HERE.md) | How it's designed and why |
| [Development evidence](docs/development-evidence.md) | What has been verified |

## Status

ThemeGrade is an early development build. More than 400 native tests and 70 analysis tests cover it. These checks are still open: live Final Cut Pro round trips, a VoiceOver review by a person, real camera footage, and the cloud planner against the live service. The [release readiness audit](docs/tg-071-release-readiness.md) has the full list.

## Credits and licence

The landscapes on this page were drawn by computer for ThemeGrade. They aren't photographs. The screenshots and grades are real output from the app. The sample project uses NASA's public-domain images [*The Blue Marble* from Apollo 17](https://science.nasa.gov/earth/earth-observatory/the-blue-marble-from-apollo-17-1133/) and [*Blue Marble 2002*](https://science.nasa.gov/resource/blue-marble-2002/).

No licence has been chosen yet, so all rights are reserved by default.
