# ThemeGrade

**Colour grading by example, for photos and video on the Mac.** Pick a reference image with the look you want, and ThemeGrade matches your photo or clip to it. Then fine-tune the result, protect the colours that must not change, and export. Everything runs offline on Apple Silicon.

![Matching NASA's Apollo 17 Earth photo to the look of a MODIS Blue Marble reference](docs/images/match-reference.jpg)

## Install

On an Apple Silicon Mac with macOS 14 or later, paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/TiggieF/ColourGrade2/main/install.sh | bash
```

The [installer](install.sh) downloads the latest release, checks its SHA-256 checksum, installs `ThemeGrade.app` into `/Applications` (or `~/Applications` if you can't write there) and opens it. A previous copy goes to the Trash. Read the script first if you prefer; it is short.

**Manual install.** Download `ThemeGrade-macos-arm64.zip` from the [latest release](https://github.com/TiggieF/ColourGrade2/releases/latest), unzip it and drag **ThemeGrade** into Applications. This is a development build with an ad hoc signature, not a notarized one, so macOS blocks the first launch from a browser download. Open it once, then choose **System Settings → Privacy & Security → Open Anyway**. The one-line installer downloads with `curl`, which macOS does not quarantine, so it skips this step.

## What it does

- **Match a reference.** Choose up to three reference photos or video frames. Match the full look, colour only or tone only, at Subtle, Balanced or Strong strength, and compare the result side by side with the reference.
- **Grade one part.** Pick the sky, the subject, a person or the background, or draw a fading line or an oval, and change only that part of a photo. Areas are found on your Mac.
- **Learn a style.** Turn a before-and-after picture into a named style, then use it on one photo or many. It adapts to each photo.
- **Calibrate a look.** Learn a complete look from one reference as a 3D LUT, with separate colour and tone mixes, colour guides and protected hues.
- **Protect what matters.** Keep skin, logos or any marked area at its saved appearance while the rest of the image changes. On video, masks can be tracked across frames and reviewed.
- **Grade video.** Work on SDR clips with exact frame indexing, shot detection, per-shot grades and lighting that adapts across a shot. Export ProRes masters or H.264 review files with source-accurate audio.
- **Adjust by hand.** Exposure, warmth, tint, contrast, saturation, tone curve, split toning and imported `.cube` LUTs, with a full version history.
- **Remember a theme.** Save approved grades as examples of a named look and reuse them on new material.
- **Work with your files.** Import iPhone HEIC and Display P3 photos, camera Log files and DNG or CinemaDNG. Export 16-bit PNG, JPEG and `.cube` LUTs, or send grades back to Final Cut Pro as FCPXML.

![Before and after split view with the derived global grade](docs/images/before-after-adjust.jpg)

## Quick start

1. Choose **Import Photo** or **Import Video**, or **Try the sample** to explore.
2. In **Match**, choose **Photo…** or **Video Frame…** to pick the look you want.
3. Choose **Match to Reference** and compare in **Side by Side** or **Before / After**.
4. Fine-tune in **Adjust**, protect areas in **Protect**, and choose **Export**.

The step bar above the viewer walks through these steps, and **Help → ThemeGrade Guide** explains each one.

The [user guide](docs/user-guide.md) covers calibration, regions, lighting changes and camera media in detail.

## Privacy

ThemeGrade works fully offline. Your media, grades and project library stay on your Mac. An optional cloud planner can suggest grades through the Anthropic API. It is off by default and needs your own API key, which is stored in the macOS Keychain. Each request is limited to downscaled sRGB previews and the grade context, and the app lists what each request included.

## Status

This is an early development build (version 0.1.0).

- The automated suites pass: 322 native Swift tests and 56 Python analysis-worker tests.
- The app is ad hoc signed, not notarized.
- The optional cloud planner has not been verified against the live API and does not yet work with current Claude models.
- Live Final Cut Pro round trips, VoiceOver checks and real camera-footage validation are still open. See the [release readiness audit](docs/tg-071-release-readiness.md).

## Build from source

You need Xcode on an Apple Silicon Mac and [`uv`](https://docs.astral.sh/uv/). FFmpeg is optional, for test fixtures.

```bash
git clone https://github.com/TiggieF/ColourGrade2.git
cd ColourGrade2
tools/themegrade bootstrap
tools/themegrade test-native
tools/themegrade package
open dist/ThemeGrade.app
```

See [developing ThemeGrade](docs/development.md) for the test suites, benchmarks and release steps. Product decisions live in [the specification](themegrade-spec/00_START_HERE.md), and verified results in [the development evidence](docs/development-evidence.md).

## Credits

The screenshots use NASA's public-domain images [*The Blue Marble* from Apollo 17](https://science.nasa.gov/earth/earth-observatory/the-blue-marble-from-apollo-17-1133/) and [*Blue Marble 2002*](https://science.nasa.gov/resource/blue-marble-2002/).

## License

No license has been chosen yet, so all rights are reserved by default.
