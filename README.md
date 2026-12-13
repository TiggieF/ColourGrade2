# ThemeGrade

ThemeGrade is a native Apple Silicon Mac app for offline still and SDR video grading. The development build targets macOS 14 or later. Importing, grading and exporting files work offline. Final Cut and Resolve are optional editor handoffs.

Open `dist/ThemeGrade.app` after packaging. Choose **Open Sample** to try the still workflow. Use **Import** for stills or videos and select clips in the project sidebar. Still grading, video grading and Settings share the same window. Choose **Help → ThemeGrade Guide** for grade, mask, bundle and export instructions in Settings. The project library saves immutable grade versions, their source bindings and explicitly approved theme evidence.

**iPhone photos.** Use **Import Still** for a source or choose **Photo…** in **Match** for a reference. Supported Display P3 and HEIC photos are saved in the project as sRGB SDR renditions. Supported HDR gain maps can use their SDR rendition. Standalone PQ and HLG require macOS 15 or later for tone mapping. Check the conversion in **Inspect Match Inputs** and keep your original for HDR or wide-gamut use.

## Match a reference

1. Import a still or clip. In **Match**, save up to three photos or reference frames. Choose the active one to drive the fit. Use **Pair** to see the reference and result together. **Split** compares the original with the result.
2. In **Protect**, mark skin, a logo or another detail before matching. A still rectangle keeps every colour in that area at its saved appearance. For video, draw a mask or set its box edges with the keyboard. Save and approve the mask, then pin it. Review any tracking before extending coverage.
3. For the full look choose **Calibrate Look → Automatic**. Compare the saved grade, the proposed image and the active target. A confident same-scene fit uses corresponding colours. Otherwise the sheet labels the estimate **Tonal palette**. Set colour and tone separately, retain warm skin-like hues, protect one colour or add up to four source and target colour pairs. Use the colour wells on the LUT input and reference. Confirm **Apply to Photo** or **Apply to Whole Clip**. An existing LUT is replaced. Lighting keys and region locks are retained.
4. For a selective match start with **Full look**, **Colour** or **Tone**. Try **Subtle**, **Balanced** or **Strong** and refine the checkboxes. On a photo, preview all three strengths before choosing a version. If the scenes differ, mark corresponding regions to limit the adjustment. Preview and apply the proposal. Approval and theme learning are separate actions.
5. Toggle the chart to inspect the result histogram and compare colour, brightness, contrast and saturation. The similarity score compares preview samples and can change with framing. On photos the optional target hex value compares a selected area with a brand colour. Check the exported file for final colour.

**Choosing a method.** Calibrate Look is independent of the selective match checkboxes. The fit uses one photo or paused video frame and one reference. For different scenes, choose **Add colour guide**, sample the same material in both pictures and choose **Add pair**. Conflicting pairs need a separate region. If a logo and the sky share a colour, protect the logo with a region. The LUT affects all occurrences of a similar colour. The full-fit ΔE76 reading measures matched samples before mix adjustments and regional edits. Lower values mean smaller colour differences. A local grade cannot recover missing highlights.

**Matching texture.** Local contrast starts off. **Match** estimates the remaining fine detail from corresponding areas after fitting colour. **Manual** adjusts shadows, midtones and highlights separately. Compare at full resolution, especially on skin, noise and high-contrast edges. Render the photo or movie to keep the effect. **Remove local contrast** preserves the colour table, strength and pins for selective fitting or .cube export. Undo restores the spatial pass.

### Keep the look as the light changes

Pause and bracket one shot in **Shots**. Choose the route that fits your clip.

* **Fit a new look.** In **Match → Calibrate Across Frames**, choose two to five frames. Mark a stable patch or select an approved track and use **Calibrate on** that subject. The first selected frame sets the lighting target. Review every proposed frame after each adjustment. The look covers the clip. Lighting keys cover the chosen interval.
* **Keep a saved look.** Open **Match → Adaptive lighting** and pick a frame with the light you want. Mark a patch that stays in place or measure an approved subject track. Use a neutral surface for white balance. Increase smoothing for brief fluctuations. Keep intentional fades and inspect skipped frames before applying.
* **Follow a person.** In **Protect**, choose **Find faces and people…** or draw a mask. A suggestion is an editable box. Save and approve the mask, choose **Track Frames** and review the track. Back in **Match**, choose **Correct subject separately** to adjust light before the creative look. Enable **Also adapt background** for a second stable patch outside the track. If the subject crosses it or either reading becomes unreliable, both readings pause. A pin keeps the original appearance on each frame, including changes in brightness. Avoid pinning the area you want to stabilise.
* **Verify the result.** With a reference open, pause the saved grade and choose **Match → Check colour drift…**. Select **Active reference** for matching views, **Paused frame** for a target within the shot or **Stable patch** for an area that stays put. Choose **Check every frame** and jump to flagged frames. **Unverified** means there is too little evidence to score a match. Repeat for each shot.

[Lighting and camera tests](docs/development-evidence.md#lighting-and-camera-stages-16-to-22) include a controlled lighting change on moving footage. Changes in light direction, clipped detail and moving shadows can still require manual corrections.

Use **Adjust** for manual edits, **History** for saved still versions and **Shots** for video cuts, ranges and output options. While paused, choose **Fit → Inspect Source Pixels** for 100% viewing. Video exposure and saturation drafts follow each clip occurrence across playback and project switches during the session. Save the grade before exporting or quitting. Toggle the library and inspector with **⌥⌘1** and **⌥⌘2**.

**Camera originals.** Use **Import → Develop Camera Media** for the source or reference. Log requires a confirmed curve and gamut, a matching technical 3D cube and a compatible file. RAW development covers compatible mosaiced DNG photos and silent numbered CinemaDNG sequences at a fixed frame rate. Try **Highlight roll-off** and **Shadow lift** on camera media or ordinary SDR inputs. Both start at zero. Check bright detail and shadow noise in the SDR rendition before accepting it. Clipped information cannot be recreated. For Log video confirm the file’s range. A developed video reference uses one chosen frame. Leave **Keep existing references** on to add it to your set. **Match → Inspect Match Inputs** shows how the active pair was prepared and the exact reference frame. Keep the camera originals and technical cubes separately for redevelopment.

These [development features](docs/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs) need real camera and changing-light validation. Clipped detail, mixed light and lost tracks can limit matching. [Standard SDR formats](docs/match-look-stage-plans.md#verified-development-formats) remain available directly.

The [offline Mac reviewer](docs/match-look-review.md) supports blinded photo and video comparisons. Development rehearsals are kept separate from customer feedback.

The [workspace plan](themegrade-spec/27_STAGE_PLANS.md#reference-workspace) tracks the remaining [colour acceptance checks](docs/match-look-stage-plans.md#reference-first-acceptance-sequence) and [architecture upgrades](themegrade-spec/27_STAGE_PLANS.md#architecture-upgrades).

## Develop on macOS

Use the Apple Silicon Xcode toolchain and `uv`. Optional video fixture generation and independent file checks use FFmpeg and FFprobe.

```sh
tools/themegrade bootstrap
tools/themegrade contracts
tools/themegrade test-core
tools/themegrade test-worker
tools/themegrade test-native
tools/themegrade package
open dist/ThemeGrade.app
```

Bootstrap creates a local Python environment, resolves the locked dependencies and verifies the SQLite amalgamation. The development bundle places its Python and NumPy runtime inside the sandboxed `AnalysisHost.xpc` service. The app passes read-only handles for staged derivatives. The service owns Python's process and pipes. The bundle is locally ad-hoc signed. Production signing, notarization, and shipped-entitlement checks are separate release gates.

For synthetic end-to-end checks:

```sh
tools/themegrade smoke
tools/make-video-fixtures
tools/themegrade smoke-video "$PWD"/.build/video-fixtures/{cfr-h264.mp4,prores-hq.mov,portrait-vfr.mp4}
```

Run `tools/themegrade benchmark-video /path/to/tagged-sdr-clip.mp4` for three ProRes master exports. It retains the verified masters and timing, memory and thermal-state logs under `.build/benchmark-video.*`. Run `tools/themegrade benchmark-video-preview /path/to/tagged-sdr-clip.mp4` to measure warm draft updates and uncached seeks through the native viewer model.

Product stage and acceptance decisions live in [the specification](docs/spec/00_START_HERE.md). Use [the handoff](themegrade-spec/17_CODEX_HANDOFF.md) for the active checkpoint and [development evidence](docs/development-evidence.md) for verified results.


## Local macOS checkouts

The repository and the archived P2 build live in this folder. On the development Mac, the current P0–P4 integration checkout is under `.worktrees/colourGrade-p0-p4`. Run current build commands from that checkout. The handoff identifies the verified app bundle and any in-progress worktrees.
