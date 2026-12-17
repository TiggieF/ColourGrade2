# ThemeGrade P0–P2 development evidence

Recorded 25 November 2026. The development application runs on the local Apple Silicon Mac. The phase verdict depends on the latest results below and the required checks in [23_RELEASE_GATES.md](../../themegrade-spec/23_RELEASE_GATES.md).

Most `.build/` paths below, including every path under `.worktrees/colourGrade-p0-p4`, were local working records in the `p0-p4` worktree and were never in Git. That worktree was removed on 13 December 2026. Its logs, JSON reports, notes and scripts are archived as `colourGrade-evidence-records-2026-12-13.tar.gz` beside the repository, under the same `.build/` paths. The packaged apps, rendered media and workflow scratch were deleted. The primary checkout's own `.build/evidence/` was not changed.

## UI review stages N10 to N13

15 December 2026 · Apple Silicon. The stages come from the [UI review](ui-review-2026-12-15.md); each has its claims, pass criteria and evidence table in the [next stage plans](../next-stage-plans.md#n10--quick-fixes-from-the-ui-review).

- N10 (`1a6ad55`) and N11 (`5902b67`) are complete. N11 fits a match once at full strength and blends locally, so the Strength slider is live, and Keep Match saves one version at the strength shown.
- N12 (`3740b0e`) adds dropping files, Open With, right-click menus, signed slider values, a draggable tone curve, split-tone hue and amount, zoom, hold to compare and Copy and Paste Grade. The packaged `dist/ThemeGrade.app` declares photos and movies with rank Alternate.
- N13 adds video timecode, video warmth, tint and contrast with crash recovery, Side by Side in the video picker, protected areas outlined and drawn on the photo, Settings → Export with a recorded JPEG quality and Export Again, and first-frame pictures for videos.
- With N13 in place, `xcrun swift test` passed 168 Swift Testing tests in 47 suites and every XCTest case. The Python worker suite passed 58 tests and `tools/check-spec.py` passed.
- The screens were checked as off-screen renders of the real views: the match tray, History, the Adjust panel, zoom, the held original, the right-click menu contents, the outlines in Protect, the video Adjust panel and picker, and Settings → Export. Two checks need the running app and an unlocked screen: right-clicking (N12-T03) and dragging a box on the photo to open the area picker (N13-T04).

## iPhone photo import

13 December 2026 · Apple Silicon · macOS 27.0.1. [Stages 23 and 25](match-look-stage-plans.md#colour-managed-import-stages-23-to-26). Review the working records under `.build/evidence/iphone-20261213/`.

- Tracking build `f7d23800031f12c056530933d3de81a2db0637a34659daeea43107cff7fd91d2` passed signature, inventory and static distribution checks. The copy under `output/iPhone-Photo-Import` ran import, a grade adjustment and PNG16 export on all four HEIC fixtures. The bundled sRGB sample also passed a separate-process reopen. See `package.log`, the four fixture logs and `smoke.log`. The release test run passed 196 XCTest cases and 125 active Swift Testing cases, with the large preview test passed separately for 322 total.
- The real import entry point accepted a rotated Display P3 HEIC as the source and generated Apple-framework HEIC fixtures with an ISO gain map and standalone 10-bit PQ as references. The originals retained their byte hashes. The source and references had digest-bound conversion records. A project with included sources preserved both reference renditions in a fresh library and reproduced its exported sRGB PNG byte for byte. See `PhoneStillImportTests` in `complete.log`.
- The independent matrix check compared the standard Display P3 sample against the known linear sRGB transform. Tagged sRGB PNG kept its previous import route. Tagged sRGB HEIC and Display P3 JPEG passed. Adobe RGB remained outside the new route.
- The native decoder probe used the supplied mountain image converted to tagged HEIC and generated gain-map, PQ and HLG charts. Neutral patch levels in the tone-mapped PQ result were 0.217, 0.496, 0.905 and 1.000 in encoded sRGB. HLG returned 0.217, 0.495, 0.906 and 1.000. The gain-map output used the SDR photo rendition. See `probe.log` and `hlg.log`.
- These are controlled format and replay tests. No untouched iPhone original or physical macOS 14 test system was available. Standalone PQ and HLG conversion requires macOS 15 or later. HDR outputs, HDR movies and wide-gamut editing are separate scope.

## Lighting and camera stages 16 to 22

12 December 2026 · Apple Silicon · modified `p0-p4` at `f66f16a`. [Acceptance plan](match-look-stage-plans.md#lighting-and-camera-stages-16-to-22). The working records are under `.build/evidence/lighting-16-22-20261212/`. The machine retained all original media. The experiments used isolated libraries and the local renderer.

### Build and native checks

The ad hoc tracking build `1dc2cb5ebf371a9acdcef8d9a96089f35b8c2353f34e17b95835371fabd51e29` passed inventory, signature and static distribution checks. Eight packaged workflows passed for export safety, stills, regions, video, both selective fits, tracking and IPC. A separate same-Mac transfer reproduced linked and included exports. See `package.log`, `smoke.log` and `portable.log`. The copy beside the example movies passed strict signature verification and ran bundled tracking on the rotated VFR fixture through portable import and a local ProRes render. See `user-check.log`. The outer P2 app is still archived separately.

* 320 native tests passed. XCTest ran 196 cases. Swift Testing ran 123 in the main pass plus the separately enabled large preview test. See `complete.log` and `preview.log`. The C++ suite passed, as did 56 worker, 41 evaluation and three tooling tests. See `core.log` and `python.log`.
* The mountain still returned identical PNG16 bytes for the calibrated and optional detail versions from Stages 13–15. Median ΔE76 across 69,864 held-out pixels was 18.4378 for the source, 2.7686 for the automatic colour fit and 2.7710 for the custom comparison. The alignment recovered 70 pixels. The unrelated example fell back to the palette. See `exercise.log` and `trial.bvQXlj`.
* The same still held as a ProRes frame produced a single person candidate and no face. The 187 × 335 box at (190, 258) included grass and missed the tip of the raised hand. It produced an unsaved draft and left the revision unchanged. A blank frame offered no candidates. This was a detection check only. See `.build/light16/mountain.B9flgI/preview.png` and `.build/light16/mountain.log`.
* A tracked test card exercised separate subject lighting with and without a creative look. The native sheet harness applied 24 global keys and 19 pre-grade keys. A separate check matched preview and replay with a nonlinear LUT, local contrast, saturation and a non-overlapping pin. The composition check covered 441 pairs of readings with maximum gain error below 4 × 10⁻¹⁶. See `.build/light16/frames.log`, `lock.log` and `probe.log`.
* Each 480-frame exposure and white-balance fixture reached a maximum ramp p95 absolute error of 0.01011 stops. The largest plateau standard deviation across the two was 0.00162 stops or less. These runs use controlled changes. Temporal smoothing defaults to a 125 ms radius.
* A 6000 × 4000 RICOH GR III DNG with 80% roll-off and 50% lift moved the first percentile of the maximum RGB channel from 0.03766 to 0.05428. Four pixels at the encoding ceiling moved below it. This demonstrates tone redistribution. It cannot establish restoration of clipped data. See `.build/evidence/latitude-20-20261212/trial.cPjLJ5/stats.log` and the nearby `sheet.MWWnwK` previews. Tests also cover Log, ordinary SDR and CinemaDNG.
* The drift scan uses a chosen reference, paused frame or stable patch. The default limits are 4 units on the CIELAB a* and b* plane and 0.25 stops. Clipping checks use the full render. A scan starts on request and handles up to 10,000 indexed frames within one shot. Tests cover unreliable correspondence, cancellation, stale reviews and cut boundaries. The Mac harness verified navigation to a flagged frame. See `.build/reference-drift/scan.log`.

### Motion and exposure

The 66-frame Ingenuity excerpt has real motion and a controlled synthetic change of up to −0.75 EV with a warm shift. Footage credit — NASA/JPL-Caltech/ASU/MSSS, PIA24583. The three silent ProRes HQ copies share the Apollo 17 reference fit and exact intervals. The independent decoder compared both shifted exports with the graded clean control. See `motion.KFo8W0/report.json` and `score.log`.

| Independent check | Fixed grade | Adaptive grade |
| --- | ---: | ---: |
| Separate terrain patch, p95 absolute stops | 0.6321 | 0.0585 |
| Moving body, 11 checkpoints, p95 absolute stops | 0.5363 | 0.0329 |
| Steady interval, standard deviation in stops | 0.00755 | 0.00864 |

### Full-look stability

A separate experiment used a tagged RICOH preview as a different-scene reference. Each pair compared a fixed and adaptive version of the **same** fitted colour table within that clip. The verification patch was disjoint from the meter. Drift is relative to the graded first frame. Required coverage was 100%, with p95 limits of 0.10 stops and 4 units on the CIELAB chromatic plane. All four scored runs covered 66 of 66 frames.

| Look and input | Fixed → adaptive p95 absolute stops | Fixed → adaptive p95 chromatic distance |
| --- | ---: | ---: |
| 50% control | 0.0354 → 0.0297 | 1.368 → 1.401 |
| 50% shifted | 0.8999 → 0.0464 | 2.657 → 1.424 |
| 100% control, second patch | 0.0513 → 0.0492 | 1.861 → 1.996 |
| 100% shifted, second patch | 1.4448 → 0.0858 | 3.591 → 2.359 |

The initial full-strength check rejected the first patch on both clips (`field.hSf00j`). The 50% repeat retained that patch (`field.2KLvVw`). For the follow-up full-strength run (`uniform.vPUd3Y`), a search on the first ungraded control frame selected a same-size area with lower luminance spread. It spans [850000, 100000, 900000, 150000] in millionths. The meter and pass criteria stayed fixed. Compare each pair within its own row. Choosing the second area after a failed attempt makes this an exploratory result. Both clean controls showed a small increase in chromatic drift. Keep adaptation optional.

### Repeat with a new shot

From the integration root, run `xcrun swift test -c release --no-parallel` to create the test-enabled Mac modules. Before packaging, run `tools/evaluation/verify-lighting-session CASE.json NEW_OUTPUT_FOLDER` with an unused output path and a tagged SDR reference. Use one shot. Media paths are relative to the case file. Select two to five ordered zero-based frame indices. Give disjoint boxes in normalised millionths from the upper left, in left, top, right, bottom order.

```json
{
  "clip": "shot.mov",
  "reference": "reference.png",
  "frames": [0, 18, 47, 65],
  "meter": [200000, 150000, 250000, 200000],
  "holdout": [600000, 150000, 650000, 200000],
  "adaptBalance": true,
  "lookStrength": 0.5,
  "maximumP95EV": 0.1,
  "maximumP95Chroma": 4,
  "minimumCoverage": 1
}
```

The tool compares rendered frames before encoding. A completed scan writes hashes, per-frame measurements, clipping, coverage and the decision to `report.json`. An invalid anchor can stop the scan before any report. Keep its error and record any changed parameters. The controlled results leave natural sunlight transitions, moving skin and logos, independent viewer acceptance and public distribution open.

## Calibration stages 13 to 15

12 December 2026 · Apple Silicon · modified `p0-p4` at `f66f16a`. [Acceptance checks](match-look-stage-plans.md#stages-1315--calibration-across-subjects-and-lighting). The working records and private media stay under `.build/evidence/calibration-13-15-20261212/`. The test modules used local imports, isolated libraries, real native rendering and portable projects. No paid editor or cloud service was used.

### Verified local package

The ad hoc tracking build `34a67c286d0b8e1316a90d30da1ec858aec9216c7f9878da6a8bf01500f397ac` passed the package inventory, code signature and static distribution audit. See `package.log` and `distribution-audit.json`. The native suite passed 192 XCTest methods and 110 Swift Testing tests. The optional large-photo test ran separately and passed, bringing the total to 303. The C++ suite and 100 worker and tooling tests passed. All 41 evaluation tests also passed on a repeat with the newly compiled fixture renderer. Check `complete.log`, `preview.log`, `core.log`, `python.log` and `new-core-evaluation.log`.

All eight offline workflows passed for export safety, stills, regions, video, both selective fitters, tracking and IPC. A ninth transfer check moved the packaged app into a clean folder and reproduced both included and linked projects with exact PNGs, two reviewed masks and three indexed references. See `smoke.log` and `portable.log`. These are local same-Mac checks. The wider distribution and third-party editor gates remain open.

### Photo and colour checks

Automatic recovered the original 70 px horizontal displacement. The fit used the source and target without a supplied transform, guide or preset. The sheet's screened 49,780-pixel sample measured 18.50 → 2.84 median ΔE76 before mixing. The independent PNG check used the same fixed overlap, label exclusions and 69,864 withheld pixels as the Stage 12 measurement. For texture, 1,056 complete withheld 8 × 8 blocks were available. Each block contributed the absolute difference between the two standard deviations of square-root linear luminance. Smaller values indicate closer agreement on that measure.

| Export | Median ΔE76 | p90 ΔE76 | Median texture difference |
|---|---:|---:|---:|
| Original | 18.4378 | 25.5804 | 0.012388 |
| Colour fit | 2.7686 | 6.7942 | 0.004355 |
| Colour fit with matched contrast | 2.7950 | 6.8821 | 0.004102 |
| Earlier custom grade | 2.7710 | 6.7812 | 0.004399 |

The optional texture pass reduced the median local contrast difference by 5.8% and increased the colour difference by about 0.03. Leave it off by default. The estimated shadow, midtone and highlight gains rounded to +10%, +18% and +6%. Both previews reported zero clipped pixels. The Metal output differed from the decoded CPU PNG16 by at most 0.000009 per channel. Both photos replayed byte-for-byte from separate project imports. The unrelated control selected the tonal palette. A one-image comparison cannot establish quality across other people or scenes.

### What to verify when changing the implementation

- Use `LocalContrastTests` to check edge, noise, alpha, protected shade and warm hue handling, CPU/Metal agreement, invalid manifests and the standalone LUT guard. Standard tables retain manifest 1.0.0. Detailed tables use 1.1.0, share the vertex blob and bind the settings by digest. Spatial rendering follows the global table and precedes local layers and saved locks.
- Use `CalibrationMixTests`, `ReferenceAlignmentTests` and `ProjectiveAlignmentTests` for swatch conflicts, exact protected colours, order, alignment, rejection of unrelated scenes and the original fast path. Use `StillLookCalibrationTests` and `LocalContrastRemovalTests` to check pinned photo replay, worker restrictions and undoable removal.
- Use `MultiFrameCalibrationTests` with the generated five-frame variable-rate ProRes ramp. The application measures a stable surface on frames 1–4 with a boundary before frame 5. The checked frames 1, 3 and 4 measured 0.000, −0.094 and −0.108 EV of correction. The prior key after the boundary remains. Check interval rejection, cancellation, edits, stale selection, all-frame review, reopened settings and exact timestamp and duration arrays.
- The local `exercise.sh` checks the still review and exports. `measure.py` and `texture.py` inspect the saved files. `frames.sh` uses private AppKit windows and test events to exercise the video sheet. It checks applying with an unfinished guide blocked, discarding the draft and saving the checked look. This is separate from an interactive VoiceOver pass.

Human acceptance for unrelated subjects, camera-specific accuracy, natural lighting and flicker, and public signing remain open. A spatial pass cannot be represented by a standalone colour table. A stable surface and known shot boundaries are required for the measured lighting workflow.

## Stage 12 advanced reference matching

12 December 2026 · Apple Silicon · modified `p0-p4` at `f66f16a`. Local evidence is under `.build/evidence/stage12-20261212/`. The [Stage 12 contract](match-look-stage-plans.md#stage-12--advanced-reference-matching) covers the separate **Match → Calibrate Look** action. The selective study fitters keep their previous behaviour. No images were uploaded. Personal media, the project and the two local readbacks are outside version control.

### 12A and 12B · Quality and method selection

The release-test module used the native Mac import, review, apply, export and portable project paths in `exercise.swift`. The previous calibration and any manual shift or overlay coordinates were unavailable to the fitter. It found a 70 px horizontal offset and no vertical offset. It trained on 199,962 colour pairs and checked 49,780 other pairs from reserved tiles. The app's screened sample measured 18.505 → 2.840 median ΔE76. The 33³ full fit used no skin protection, guide or manual adjustments. One CPU fit and preview took 0.69 seconds.

A separate OpenCV measurement of the PNGs reused the original 69,864 withheld comparison pixels for every method. It excluded both captions, the logo and frame edges, and used the same 32 px tile split. These fixed pixels differ from the smaller, automatically screened sample in the sheet. Regional columns below are medians over the corresponding full patches. Lower means closer in CIELAB. Local evidence is in `measure.py`, `exercise.log` and `trial.yHmU0o/measurements.json`.

| Grade | Median ΔE76 | p90 | Sky | Mountain | Grass | Skin patch |
|---|---:|---:|---:|---:|---:|---:|
| Source | 18.44 | 25.58 | 13.92 | 19.78 | 22.88 | 19.96 |
| Prior enhanced | 11.02 | 19.10 | 13.55 | 19.20 | 8.50 | 16.93 |
| Tonal palette on this pair | 5.01 | 12.04 | 1.35 | 4.80 | 6.32 | 13.08 |
| Automatic calibration | 2.77 | 6.79 | 0.87 | 2.03 | 4.79 | 1.78 |
| Earlier custom calibration | 2.77 | 6.78 | 0.79 | 2.03 | 4.80 | 2.03 |

The two 2.77 readings establish similar median error on one same-scene example. There are visible differences in the finest grass texture and some surface detail. The tonal palette fit uses statistics from the whole image, including the evaluation areas, so its row is descriptive only. On an unrelated Earth photo paired with the mountain reference, Automatic selected Tonal palette. The export replayed exactly. That test verifies route selection, not aesthetic acceptance. Independent Core tests also cover translated crops, a 2× resolution change, rejected ambiguous geometry, contradictory pairs, limited alpha, tone ordering, identity and out-of-sample colours.

### 12C to 12E · Native workflow and regressions

- The offscreen AppKit render of the SwiftUI sheet and reference panel was visually inspected in `trial.yHmU0o/native.png` and `controls.png`. The three views, selected method, controls, clipping readings and Apply action were visible. A programmatic second review with skin retention, a swatch and a guide produced a different table. The accessibility text dump was empty in this offscreen check. VoiceOver, keyboard traversal and live colour-picker interaction remain manual.
- The actual calibration PNG16 reopened and replayed byte-for-byte from a portable project in a second library, SHA-256 `2dc68a38decaa2e879dad7c99f202f840848fde4c5fd9e96fa14d32642896cf8`. The maximum Metal difference from the decoded PNG was 0.00000811. Independent trilinear evaluation of the exported sRGB cube at every fourth pixel differed by up to 0.00000785. Compared crops agree to 8-bit display precision. The two additional routes also passed portable replay.
- `StillLookCalibrationTests` verified unchanged locked pixels, changes outside a lock, no preview writes, stale settings and reference rejection, and exact portable replay. `VideoLookCalibrationTests` exercised a different-layout still against an indexed VFR frame, rejected a stale seek, preserved an exposure curve and checked all five reopened ProRes frame times, durations and colour changes. Whole-clip calibration uses a fixed LUT. Stage 7 lighting remains separately controlled.
- After loading the optional fixtures and local worker dependencies, `all-tests.sh --skip-build` ran 181 XCTest cases and 107 active Swift Testing tests. The remaining large-still test passed separately, giving **289 native tests**. The logs are `complete.log` and `preview.log`. The earlier `native.log` lacked 17 XCTest inputs. A sandbox restriction on the CPU query affected one evaluation check. The authorised rerun in `python-verified.log` passed 56 worker, 41 evaluation and three interchange tests.
- Tracking package `85963e5eec1d17453325e87e070fe6f97540f3e6712c0132b1bb52532a58cfac` passed local signature, inventory and static audit of 103 native binaries. The eight packaged workflows passed in `smoke.FKQ3if`, covering still export safety, stills, protected regions, video, the two existing reference fitters, tracking and helper recovery. The Stage 12 photo experiment used the same sources linked to the native release-test modules, independently of those existing packaged checks. This is an ad hoc development package. No public distribution, new camera qualification or human acceptance study was performed.

## Match Look stages 6 to 11

12 December 2026, Apple Silicon, modified `p0-p4` checkout at `f66f16a`. The following checks use local media and disposable libraries. All paths are relative to `.worktrees/colourGrade-p0-p4`.

**Build.** The Stages 6–11 tracking-enabled ad hoc app in `dist/ThemeGrade.app` has build ID `56044363a5321f53180cf9cab78dc1c6e1579cd6bc0d5134edd0b23d8736df5d`. All current logs below live under `.build/evidence/stages-6-11-20261212/` unless a different path is given. No release was published.

| Check | Result | Local evidence |
|---|---|---|
| Native Release | 165 XCTest and 104 active Swift Testing tests passed. Both optional tests passed separately, bringing the total to 271. The 4K still warm image-ready p95 was 14.96 ms over 100 edits. This excludes display presentation. | `native-release.log`, `preview.log`, `motion.log` |
| Worker and tools | 56 worker, 41 evaluation and 3 interchange checker tests passed. | `python-release.log` |
| Local app | All eight packaged workflows passed. The checksum inventory, ad hoc signature and static audit covered 103 native binaries. Two archived libraries upgraded from schemas 1 and 2 to 3 and rolled back with the same rendered digest. | `smoke.log`, `distribution.log`, `distribution-audit.json`, `migration.log` and `.build/evidence/package-migration.{lxDCla,2xYXAH}/report.json` |
| Blinded playback | A new four-pair rehearsal used this build and separate targets per direction. All six clip playbacks completed. The four synthetic responses leave customer acceptance unmeasured. | `review.log` and `.build/match-look-reviewer/rehearsal.hN7H2fTn/report.json` |
| Motion | This package fitted the control and shifted inputs. The native test reopened, applied and exported 66 keyframes. Independent scoring passed the predeclared motion thresholds. | `motion/report.json` |
| Ricoh GR III | Both fitters exported the full-size approved DNG rendition as source and as reference against the embedded camera rendition. Four additional 6000 × 4000 sRGB PNG16 files passed the technical checks. | `ricoh-camera.log`, `ricoh/final-audit.json` |
| Mixed inputs | Both fitters applied a grade to all 36 combinations. All 72 exports passed independent replay, covering 36 stills and 612 video frames. The worst output p99 was 0.00000764 for stills and 0.001660 for video, rounded up. All 36 video reference samples and 24 developed photo samples matched the requested input within the fixture limits. | `matrix/report.json`, `matrix.log`, `fixtures/` |

**Stage 6.** The [Mac reviewer](../match-look-review.md) verified one assigned participant folder with four development cases, including six complete playbacks. The Swift test resumed a checkpoint. The Python scorer retained the baseline for each of the four photo/video directions. All responses were synthetic. See `.build/evidence/match-look/stage6-viewer/verify-final.log` and `.build/match-look-reviewer/rehearsal.idBTzzWR/report.json`. No human judgments or camera-specific quality decisions were collected.

**Stage 7.** Two 480-frame controlled ProRes runs preserved picture intervals and audio timing. The worst ramp p95 was 0.01011 EV. One subject-only track reduced the sampled residual to 0.01011 EV. The outside patch stayed unchanged. A second correction after pinning preserved the measured centre across 24 samples. The separate 66-frame archived motion experiment used a synthetic exposure and colour change. On a terrain patch outside the meter, peak error fell from 0.639 to 0.059 EV. Eleven coarse moving probes fell from 0.567 to 0.037 EV. Terrain plateau variation rose from 0.00755 to 0.00864 EV. Check `.build/evidence/lighting-next-20261212/{release-2.log,release-motion.log,motion/report.json}`. A natural transition, faces, logos and visible flicker still need review.

**Stages 8–10.** Nine focused tests passed in `.build/evidence/camera-next-20261212/safety-1.log`. They covered conflicting profile and range selections, a known copied rendition, altered technical settings, rotated DNG, a changed decoder identifier and missing calibration. A GR III example retained the same 6000 × 4000 PNG16 digest as before. The silent CinemaDNG test rejected a cadence or calibration change, cancelled after frame one without a partial preview and reproduced the sequential pixels at seek indices 2, 0, 1, 2 without the originals. These checks establish regression coverage for the tested decoder. They cannot identify the correct transform for an unknown camera.

**Stage 11.** Each approved development is now part of the asset's import manifest. Both directions between a Log clip and a DNG photo reopened in a portable project with the original settings, exact chosen reference and a second ordinary SDR reference. A normal import of the same PNG carried no development data. Tests rejected swapped and altered records. Offscreen SwiftUI renders of the camera sheet, reference panel and mixed-input inspector are under `.build/evidence/stages-6-11-20261212/ax.XUbknT/`. They establish layout only. The offscreen harness exposed zero accessibility nodes and cannot establish live VoiceOver behaviour.

The independent checker `tools/evaluation/native_camera_matrix.py --check-pixels` uses FFmpeg to decompress the small fixtures. NumPy implements the colour equations from [spec 05](../../themegrade-spec/05_COLOR_ENGINE.md) separately from the app. The checker compares RGB for PNG and luma plus each chroma plane at the stored 4:2:2 geometry for ProRes. The limits per frame are mean and p99 absolute normalised signal errors of 0.0002 and 0.001 for photos, 0.004 and 0.02 for video. Each synthetic Log input is checked against the known red-halving transform. Each video reference is independently decoded at its selected presentation sample. The large SDR JPEG reference uses a digest check because the app scales it down. The output checks start with the approved rendition. They do not validate a camera's colour science, a user's preference or new protections.

To repeat the pixel comparison, use [the controlled run commands](#reproduce-the-controlled-runs) with `--check-pixels` on the matrix command. Use a small upright opaque RGB24 or RGB/RGBA16 PNG as the source, at most two million pixels. This development fixture uses `.build/evidence/integration-next-20261212/modis-assumed-srgb.png`. The stored test scripts `matrix.sh` and `motion.sh` document the precise local paths. Repeats need fresh destination folders.

## Local release verification on 12 December 2026

This earlier check used `.worktrees/colourGrade-p0-p4`, branch `p0-p4` with local changes on `f66f16a`. The ad hoc tracking-enabled package had build ID `2c741aa1e19ce5bf1e5474aa4accbf18f3d8919d5862721af3752222b38032a5`. Its local logs, distribution audit, SBOM and migrated-library pointers are in `.build/evidence/finish-20261212/`.

| Check | Evidence |
|---|---|
| Interactive preview while exporting 4K | On the M2 Pro with 16 GiB and macOS 27.0.1, the real 1024 × 700 SwiftUI workspace delivered each of 100 Metal preview updates through WindowServer. The p95 was 51.48 ms idle and 59.64 ms with a separate occurrence exporting UHD ProRes. The test checked the requested centre pixel within one sRGB code on all 200 updates. Independent inspection matched all 288 source intervals and all 576,000 mono PCM samples. The measured event was a programmatic exposure draft and the endpoint was the corresponding window frame timestamp. The test did not measure display scanout or human input delay. Reproduce with `tools/benchmark-preview-presentation`. Logs in `.build/evidence/presentation.OaL00R/`. |
| Keyboard video mask | Protect → Manual Masks → Set Box with Edge Controls opens the four independently labelled percentage sliders. Enter accepts the selection and Escape cancels. The authored rectangle uses the paused source frame and the same normalised geometry and review path as pointer drawings. A rotated VFR native test rejected stale requests and verified saved inside/outside raster coverage. Offscreen imagery confirmed the controls and overlay. Computer Use approval for the disposable test app was denied, so full VoiceOver speech, live focus navigation and OS Reduce Motion remain unverified. |
| Source/reference matrix | Both built-in matchers applied a grade in all 36 source/reference pairs and exported 72 verified files from that package. The matrix used controlled Log and RAW input examples. The independent checks confirmed PNG16 sRGB, 10-bit Rec.709 ProRes, original geometry, exact sample intervals and audio configuration. `matrix/report.json`. |
| Real camera DNG | A camera-native 6000 × 4000 Ricoh GR III DNG decoded to tagged PNG16 through Core Image. The independent TIFF inspection identified a Bayer CFA subimage and a distinct 6000 × 4000 embedded JPEG. Both native matchers applied an editable grade and exported full-size sRGB PNG16 in both directions between the developed photo and its camera preview. This checks one sample and its outputs, with no calibrated scene reference or human judgement. `ricoh/final-audit.json`. [Source file and CC0 declaration](https://github.com/tellodaniel/revelraw-sample-raw-files) |
| Adaptation with real motion | The Apollo 17 reference fit, creative ops and timing were frozen on two versions of the Ingenuity excerpt. A known exposure fall to −0.75 EV and a warm shift were applied to one version. After adaptive review, save, reopen and export, all 66 exact intervals and the silent 1280 × 720 ProRes HQ format were preserved. Peak EV error fell from 0.639 to 0.059 on a separate terrain patch and from 0.567 to 0.037 across 11 coarse moving fuselage checkpoints. Plateau variation rose from 0.00755 to 0.00864 EV. Readings cover a controlled relight with assumed Rec.709. A natural transition, tracking accuracy and skin or brand colour remain unmeasured. `.build/evidence/lighting-motion-20261212/report.json`. |
| Review preparation | Four archived pairs were packed with randomised sides, original media, exact reference samples, response template and candidate mapping kept outside the review folder. All four are marked development and there are zero viewer responses. Use the linked Stage 6 protocol for independently enrolled customer media. `development-review-pack/review/`. |
| Installation readiness and recovery | Eight packaged workflow smokes passed. The Release run passed 165 XCTest and 92 Swift Testing cases. The optional archived motion case passed in its separate run. The worker and evaluation suites passed 56 and 29 cases. The static audit covered 103 native files and the CycloneDX SBOM verified against the same package. The package migrated schema 1 and 2 in disposable libraries, verified SQLite integrity and restored both backups. Rollback reproduced the exact saved render. The archived apps refused the upgraded database. `package-audit-migration.log` points to the individual reports. |
| Editor interchange | The exact package passed four automated FCPXML return cases covering mono, rotated stereo, drop-frame and relocated connected audio. Independent checks verified the picture intervals and PCM. The LUT oracle initially changed integer RGB codes during float conversion. It now preserves decoder codes and normalises them before FFmpeg trilinear application. The original 65³ cubes passed the unchanged tolerances. The 800 × 800 MODIS case reached 0.001160 maximum and 0.000366 p99 absolute channel error. Three regression tests cover the corrected LUT checker. Final-package relocation runs preserved a LUT, two reviewed masks and three indexed reference samples, plus exact video timing and 48,000 PCM samples. Logs in `.build/evidence/editor-release-20261212/`. The available Final Cut installation lacks usable subscription access and Resolve is absent. Live host checks remain open. |
| Helper and diagnostics | The packaged sandbox entitlement inventory, IPC cancellation/crash/retry workflow, diagnostics omission canary and six synthetic worker-input tests passed. The exact helper still needs runtime isolation checks in the Developer ID release configuration against network, canonical database, unrelated files and credentials. `helper-check.LEF2DATs/`. |

## Native lighting and camera integration

12 December 2026. The active checkout is `.worktrees/colourGrade-p0-p4` at modified `f66f16a`. The tracking-enabled ad hoc package is a local development build. This entry covers reference tools, A2–A4 and the experimental parts of [Match Look stages 7–11](match-look-stage-plans.md#adaptive-lighting-and-camera-inputs). All paths in this entry are relative to that checkout. Logs, receipts and media are under `.build/evidence/integration-next-20261212/`.

**Verified package.** Build `77756f258b215dbbd2767b947b2138c67cde9fedc4897bc26bbbc2572e64bf7e` passed package inventory and local signature checks. The eight workflows in `package-integrated.log` and `smoke.p26mGS/` cover still export safety, still grading, protected regions, video, baseline and enhanced reference matching, bundled tracking and IPC cancellation/crash recovery. The complete Release run in `integrated-release.log` passed 256 native tests (165 XCTest and 91 Swift Testing) including optional camera, lighting, tracking and large-preview checks. Worker tests passed 56 cases and evaluation tests passed 29. Distribution signing and notarisation remain open.

**Stage 11.** The matrix paired six source types with six reference types, using distinct renditions in both roles. All 36 baseline and all 36 enhanced fits produced changes. The native runner checked worker results, saved grades and reopened identities. The external checker verified recipe and media digests, PNG16 sRGB or limited-range 10-bit Rec.709 ProRes, exact video intervals and audio configuration. `matrix-final/report.json` contains the 72 receipts and technical input identities. The first and final packages produced byte-identical PNGs for all 36 still results. MOV creation timestamps differed. Independent FFmpeg stream hashes and FFprobe timelines agreed on all 36 decoded video results, including audio where present. See `audit.json` and `decoded-streams.json`. This exercises the developed-media path with controlled fixtures. The four camera inputs are synthetic and some source/reference pairs derive from the same chart.

### Architecture and native controls

Two parallel runs stalled. The first process sample found all 12 cooperative threads waiting in AVAssetReader packet indexing. A dedicated serial executor removed this bottleneck. The second found ten threads waiting for two decoder leases while the holders were reading. Asynchronous callers now suspend between immediate admission attempts. The two-reader limit remains unchanged. Verification reads file pairs sequentially so each comparison can complete with one free decoder. The regression `parallelProbesAgreeOnExactFrameIndex` inspects and decodes the first picture from 24 simultaneous requests. It and the full parallel run passed in `integrated-admission2.log`. Severe I/O delays can still hold up the serial index queue.

- A2 retains one unsaved exposure and saturation interval per video occurrence during the session. A duplicate occurrence and a second project retained their own adjustments. The exported ProRes pictures and presentation intervals agreed with the control when changing selections during export. Stale base grades were refused. The tests cover range changes, cancellation and preservation of other animated fields. The 10,000-key recipe limit still applies.
- A3 splits first import into background media preparation and revision-checked publication. Decoded still pixels and the resized preview are reused. The video index and fingerprint are prepared before mutation. On this Mac, stripping EXIF from a JPEG without an ICC profile still yielded a reported sRGB profile name. Explicit EXIF or ICC checks now trigger a declaration when needed and reject changed bytes at confirmation. Tests cover source and reference roles, cancellation, switching projects, and source replacement before export.
- A4 moves tracked-mask chunk, range and preference evaluation dispatch into `ThemeGradeWorkflows`. Persistence retains verification and atomic publication. All 19 targeted tests passed, including cancellation and worker failure. `workflow-tracking-comparison.json` compares the rotated VFR fixture before and after extraction. All 21 plane digests and 21 manifests agreed after normalising fresh identifiers. Six revisions were approved. The five exported picture intervals and decoded picture hash also agreed. That tracking fixture was silent. The ranker stays inactive.
- The reference inspector retains three independently editable targets and fits one at a time. Tests cover mixed photos and frames, approval eligibility and forged retrieval results, candidate-only comparison and applying a chosen strength. Preview similarity and clipping, cast and skin-shift warnings are heuristics. The skin check uses a box drawn by the creator. The lighting timeline warns on a fast reversal of the metered area across consecutive samples. A cut, gap or exclusion breaks the comparison.

The AppKit checks in `visual.log` and `strengths.log` rendered the native workspace offscreen at 1024 × 700, 1220 × 800 and 1440 × 900, plus the 790 × 460 camera sheet. The two Earth images produced three distinct proposals with the real local development worker. Applying Balanced saved that grade alone and created zero approved examples. The theme retrieval tests used injected rankings. The native checks did not exercise VoiceOver or physical display presentation.

### Measured import and lighting behaviour

The initial isolated Release run in `release-perf2.log` used a generated 3840 × 2160 PNG16, a 1280 × 720 preview and a 5 ms main-actor heartbeat. The first call returned in under 1 ms. Admission completed at 561 ms and the first Metal image was ready at 587 ms. The longest heartbeat interval was 32 ms. Ten warm-up changes preceded 100 measured exposure edits. Event to image-ready latency was 14.17 ms median, 15.01 ms p95, 15.18 ms p99 and 16.91 ms maximum by nearest rank. Six CPU re-selections returned in 1–2 ms and had images ready at 616–651 ms. The full-size identity PNG matched decoded input pixels. These are local image-ready measurements. Display presentation time, memory pressure and slow removable media still need measurements.

The **final** Release binary was measured twice. In the entire parallel test suite, competing main-actor work coincided with a 119.91 ms warm image-ready p95 and a 500.57 ms maximum. The first import heartbeat gap reached 1,829 ms. This misses the 100 ms target under that workload. In the isolated rerun (`final-performance.log`), admission took 587 ms and the first Metal image was ready in 612 ms, with a 22 ms maximum heartbeat gap. The 100 warm changes measured 14.94 ms median, 16.49 ms p95, 21.12 ms p99 and 28.28 ms maximum. Six CPU selections returned in 1–2 ms and produced images in 640–672 ms. The parallel run deliberately places independent tests on the same main actor. Profile actual presentation while grading during export before extrapolating to a creator session.

`tools/evaluation/native_lighting_fixtures.py` generated two 192 × 108, 24 fps, 20-second Rec.709 ProRes HQ clips with 48 kHz stereo PCM. The centre card was 0.18 in display-linear light. Exposure followed the 0, −1, +1, 0 EV schedule. The second clip added opposite red and blue gains of 0.12 stops per EV with luma normalisation. The initial bitstream-only tags were insufficient for AVFoundation. The final generator writes the MOV colour declaration too.

| Native decoded export | Samples | Worst absolute plateau mean, EV | Largest plateau SD, EV | Worst ramp p95, EV |
|---|---:|---:|---:|---:|
| Exposure | 480 | 0.01027 | 0.00115 | 0.01011 |
| Exposure and white balance | 480 | 0.01027 | 0.00161 | 0.01011 |

The neutral card’s largest measured red/green and blue/green residual was zero at decoded precision. Both native runs checked the comparison, stale proposal refusal, undo, redo, reverse-order replay, source intervals and stereo audio. A separate VFR case preserved existing animation. The reviewed tracking run used the central card on frames [48, 72), applied a local layer, reopened the grade and exported the complete clip. At sample 62 the centre residual was 0.01011 EV. The outside probe and the centre outside the interval had zero maximum change in the measured red channel. This static card isolates coverage and time. A moving face and a product passing through mixed light need separate tests.

### Reproduce the controlled runs

Use the bootstrapped Mac checkout, local FFmpeg and a packaged development build. Create the standard clips with `tools/make-video-fixtures` if needed. Set `PHOTO` and `REFERENCE_PHOTO` to two distinct supported, tagged stills. The optional subject export also requires `THEMEGRADE_TEST_TRACKING_RESOURCES` pointing to the development worker runtime with the pinned tracking dependency.

```sh
trial="$(mktemp -d "$PWD/.build/evidence/lighting-camera.XXXXXX")"
.build/venv/bin/python tools/evaluation/native_lighting_fixtures.py "$trial/charts"
export THEMEGRADE_TEST_LIGHTING_MOV="$trial/charts/chart.mov"
export THEMEGRADE_TEST_LIGHTING_WB_MOV="$trial/charts/chart-wb.mov"
export THEMEGRADE_CAMERA_MATRIX_DIR="$trial/camera"
xcrun swift test --filter 'AdaptiveLightingTests|SubjectLightingTests|CameraDevelopmentTests|CameraSafetyTests|MatchInputTests'
.build/venv/bin/python tools/evaluation/native_camera_matrix.py \
  --developed "$trial/camera" --photo "$PHOTO" --reference-photo "$REFERENCE_PHOTO" \
  --video .build/video-fixtures/cfr-h264.mp4 --reference-video .build/video-fixtures/rotated-vfr.mp4 \
  --out "$trial/matrix"
```

### Reference evidence and remaining risks

The archived tests use the two Earth images and the 66-frame Ingenuity excerpt. The final app verified nine exports in `mars-final-baseline/` and `mars-final-enhanced/`, including a selected-shot edit preserving an authored ramp. Four stills retained 800 × 800 resolution. All five 1280 × 720 movies retained 66 exact picture intervals and no audio, consistent with the source. The reference movie was a separate rotated VFR fixture. The archived MODIS JPEG has no verified embedded colour declaration. The local engineering copy explicitly assumes sRGB. The Mars stream retains the earlier engineering assumption of limited-range BT.709. The unrelated bright-band experiment was repeated in `real-exposure/report.json`. Both global fitters missed the 0.15 EV target on both affected photos. Pairing corresponding regions met the target on both photos, all three synthetic stills and all four video samples. These nine samples include four frames from one clip. There were zero customer judgements.

The synthetic camera fixtures use a generated technical cube, tagged gradient and video inputs, a 512 × 384 mosaiced DNG and a three-frame sequence at 24 fps. The reference variants use a distinct gradient, rotated VFR movie and alternate DNG exposures. The camera tests check invalid and truncated inputs, transform identity, a changed cube before approval, source orientation, audio configuration, exact intervals and developed still/movie patch agreement. No independently calibrated sensor chart or vendor transform was supplied.

**Still open.** Collect a continuous daylight-to-interior take with a face, neutral patch and logo. Record the camera, gamut, range, technical transform and original hashes. Include a flash, occlusion and deliberate fade. Review all frames at normal speed and measure drift in the same tracked regions against creator-approved targets. Complete the blinded Stage 6 study, per-camera qualification, accessibility checks, host testing and distribution gates. A passed file check cannot establish creative preference or constant colour in every lighting condition.

## Environment

- Apple M2 Pro, 12 CPU cores, 19 GPU cores, 16 GiB memory, local APFS storage and AC power.
- macOS 27.0.1 build 26A434, Xcode 26.2 build 17C52, Swift 6.2.3 in Swift 6 language mode and Apple Clang 17. SDK 26.2, minimum binary deployment 14.0. Execution was verified on the installed OS.
- CMake 3.30.9 and the bundled CPython 3.11.18/NumPy 1.26.4 runtime. Bundled SQLite 3.51.3 source ID `737ae4a34738ffa0c3ff7f9bb18df914dd1cad163f28fd6b6e114a344fe6d618`. The Python transitive lock and SQLite archive verification are part of bootstrap.
- The native application is a locally ad-hoc-signed development bundle. Provider integration used controlled HTTP fixtures. Live credentials and editor hosts belong to other capability checks.

## Verified native workflows

| Gate or case | Observed evidence |
|---|---|
| P0 standalone still | Opened the generated tagged 2×2 sRGB fixture through the installed app UI. Set Exposure to +1 EV using the accessibility control, saved with Command-S, quit and reopened. The visible slider still read 1 EV. The packaged separate-process test also compared source, recipe and CPU-render digests. |
| P0 analytic exposure | +1 EV on linear 0.125 yielded 0.25 before encoding and matched the independent sRGB oracle. Native CPU/Metal maximum error across the checked workload was 1.29379332e-5, below the 2e-5 gate. |
| P1 real still | The release app graded NASA Apollo 17 Blue Marble and fitted against a second NASA image. Recipe controls outside the selected reference facets stayed fixed, original bytes were unchanged, theme evidence remained same-theme, and replay in a separate process reproduced the render digest. Decoded PNG16 peak error was 7.5921416e-6, within one code step. JPEG and a 17³ cube plus manifest reopened/validated. |
| P2 video UI | Imported the tagged 8-bit H.264 fixture through the native file picker and ran playback to frame 24 of 24. The latest verified automation covers the named accessibility controls and the app's visible outcome. |
| P2 video pipeline | Release smoke at `ceab4b7` passed H.264/AAC, ProRes 422 HQ/PCM and portrait VFR. It exercised exact FrameIndex, the bundled worker's shot analysis, scoped keyframes, ProRes master, explicit CFR H.264 review and reopened persisted recipes. |
| M02/M03/M04 | The limited 8-bit neutral Y endpoints 16/235 mapped exactly to the 10-bit legal endpoints 64/940. A legal-range 10-bit neutral ramp retained all 877 tested codes, with zero maximum code error for the decoded identity export. Matched full/limited H.264 patch comparison had normalized MAE 0.002116 and maximum 0.007324. |
| M05/M09/M10 | Rotated source returned an upright 108×192 master. ProRes patch interiors gave normalized MAE 0.0002842 and maximum 0.0012207 over 16,200 channels, below 0.003/0.02. A PQ/BT.2020 file was rejected before grading. |
| M08/M15 | Native tests checked mono 48 kHz and half-sample 44.1 kHz trim rounding, AAC priming, unsupported multichannel rejection and explicit omission. Independent stereo 44.1 kHz PCM decoding preserved left/right peak positions at samples 4400/6600 and the source amplitudes. |
| M11/M13 | Cancellation and exclusive publication tests passed. A scoped 32 MiB disk image was filled until 8,192 bytes remained. AVFoundation returned ENOSPC and no final or partial output remained. The isolated image was detached and removed. |

The real stills were sourced locally for verification. [NASA Apollo 17 Blue Marble](https://science.nasa.gov/earth/earth-observatory/the-blue-marble-from-apollo-17-1133/) · [NASA Blue Marble 2002](https://science.nasa.gov/resource/blue-marble-2002/)

## Performance on this Mac

The release performance run used `d0b9263`. It was one fresh process per 0.5-second, 24 fps H.264 source, with no audio and no concurrent benchmark. The app verified both outputs and offline grade replay.

| Source | Index | Shot analysis | Seek and prepare 1280-pixel preview | Master export | Peak RSS |
|---|---:|---:|---:|---:|---:|
| 1920×1080 | 15 ms | 1.598 s | 220 ms | 1.328 s | 249 MiB |
| 3840×2160 | 15 ms | 4.100 s | 444 ms | 4.217 s | 510 MiB |

The UHD master took 8.43× the clip duration and missed the proposed 1.5× target. These runs establish observed timings on the stated fixtures. They provide no repeated measurement or percentile for the complete video UI.

The independent renderer benchmark used 20 warm-up and 200 timed frames, repeated five times at 1280×720. PFM-01/02/03 Metal GPU p95 was 2.179/1.344/1.762 ms, while C ABI render p95 was 12.807/12.294/12.998 ms. These metrics exclude source decode, preview presentation and export.

## Evidence files

The current workspace retains bootstrap, test, benchmark and media evidence in `.build/evidence/` and trial outputs in `.build/workflow.*` and `.build/video-workflow.*`. The source repository does not include the downloaded NASA images or scratch media.

## Integrated P0–P2 checkpoint

The packaged regression matrix ran the generated still and real still end to end, including persisted same-theme retrieval and separate-process replay. The packaged still workflow also bound its frozen export to the verified codec capability, persisted the snapshot through the native export job and checked the output receipt.

The final video smoke repeated H.264/AAC, ProRes HQ/PCM and portrait VFR. For M12, each trial created two independent clip occurrences bound to the same source asset. A different scoped grade and different output hash were verified for the second occurrence. For M14, a native 24 fps ProRes test requested 5/24 s on either side. It supplied 2/24 s of available lead-in and 5/24 s after the edit, with 11 exact output frames. Recovery tests covered interruption before completion, reconciliation after publication, cancelling a retry, rejecting an existing destination and retaining frozen settings after a live edit.

The bundled capability report uses an actual generated encode/decode probe. It verifies tagged still import, PNG/JPEG output, TIFF variants, LUT and CPU/Metal paths, and video ProRes HQ+PCM and H.264+AAC output. Both video encoders reopened six exact 24 fps intervals and the audio impulse at sample 1000. First launch checks the build/OS-bound report before enabling export presets. Cloud remains off by default and live provider inference remains unverified. The deterministic native app works without provider credentials.

### Concurrent 4K verification

A separate 3-second, 72-frame 4K24 source ran a native full-resolution ProRes export alongside a 1280-pixel preview processing workload. Both delivered all 72 frames and callback evidence confirmed overlap. The joint interval was 28.594 s. Preview processing p95 was 400.76 ms. Peak RSS was 820,707,328 bytes, about 783 MiB. A subsequent export was cancelled after frame processing began and left no published output. The test used the Metal backend, a global recipe and no audio in this concurrency fixture. It measures preview processing rather than display presentation. Evidence is in `.build/evidence/uhd-concurrency.log`.

### P2 viewer and decoder follow-up

The native verification used the generated 3840 × 2160 H.264 clip. Fit reported a 1280 × 720 proxy. Switching to 100% showed the previous-preview label during the render, then reported the full 3840 × 2160 image with horizontal and vertical scrolling. Playback returned to Fit. Pausing surfaced a cancellation error in the first candidate build. After correcting the Swift renderer bridge, playback paused on frame 7 of 72 and the valid proxy remained visible. A regression test checks the Swift cancellation type.

Keyboard navigation on the earlier packaged build moved from Import to Detect Shots, Export and Previous Frame. Space stepped from frame 24 to 23. The presentation slider stepped to frame 22 with Left Arrow. The exposure slider responded to Right Arrow, and Space on Save Scoped Grade saved +0.40 EV. The video slider now exposes a human-readable frame number and source time. These observations cover keyboard focus and the accessibility tree on the exercised controls. VoiceOver speech and Reduce Motion remain unverified.

The updated decoder precomputes the bilinear chroma coordinates per axis and uses the same weights for both channels. One matched 12-frame UHD run measured 4.031 s before and 3.500 s after for master export. FFmpeg independently decoded both masters to 10-bit 4:2:2 and returned the same video SHA-256, `2d36cf1d0ac8f46c7ce173da01742480834e62111baf40f6907be475aefe0fc8`. The neutral 10-bit fixture kept all 877 legal luma codes with zero difference on the first identity-graded frame. The six-source smoke verified H.264, ProRes, VFR, the neutral ramp, physical rotation and UHD, including full-size original/graded viewer buffers and the bounded reference proxy.

The viewer candidate's 72-frame overlap retest completed in 26.272 s, with 406.21 ms p95 preview processing latency and 774,619,136 bytes peak RSS. Both streams retained all 72 frames, and cancellation after export began left no final output. Raw runs are in `.build/evidence/p2-uhd-{before,after}.log`, `.build/evidence/p2-zoom-video-matrix.log` and `.build/evidence/p2-zoom-uhd-overlap.log`. The single-run comparison is fixture-specific. The 1.5× UHD export target remains unmet.

The `tools/themegrade benchmark-video SOURCE` command runs three fresh app processes with the same global grade and uses the native ProRes writer with source audio enabled. It checks every reopened presentation interval and saves the build manifest, master, hashes, PCM sample count, wall time, thermal state and process RSS for each run. A short AAC fixture preflight retained 24 frames and 48,000 PCM samples.

### P2 acceptance extensions

- All three 60-second UHD masters retained 1,440 exact 24 fps presentation intervals and 2,880,000 PCM samples each. Independent FFmpeg checks confirmed all intervals and all 60 audio impulses in each master, with zero sample offset. Export times were 410.280, 392.934 and 445.005 s, or 6.55–7.42× clip length. Peak RSS ranged from 926,498,816 to 1,688,010,752 bytes. Thermal state was nominal at the start and end of each run. The series used the `65dac9d` package, AC power and a repeating 4K24 source. Some development validation overlapped the series. Record it as observed throughput on this Mac.
- All three 60-second 1080 × 1920 masters also retained 1,440 exact intervals and 2,880,000 PCM samples each, with zero sample offset across each set of 60 audio impulses. Export times were 112.954, 122.035 and 113.121 s, or 1.88–2.03× clip length. Peak RSS ranged from 486,375,424 to 595,345,408 bytes. All six export checks used the same archived package. The first portrait input lacked verified Rec.709 primaries and transfer metadata and was rejected; the measured input was generated anew with all three Rec.709 tags. The native and independent results are in `.build/evidence/p2-60s-{uhd,portrait}[-independent].log`.
- The packaged 1080p viewer run used 20 warm-up requests and 100 measured requests per group. Warm draft update p95 was 32.56 ms. Uncached seek p95 was 199.72 ms. The endpoint was the finished viewer image in the native model. The draft changed pixels before saving, Discard restored the saved pixels, and Save created the intended grade version. The desktop check also observed the unsaved status and the restored export action after saving. Raw timing is in `.build/evidence/p2-hd-viewer.log`.
- An export of the 192 × 108, 10,000-frame stream preserved every source interval. It took 24.489 s. The observed RSS during seven samples over the final 12 s ranged from 54.3–59.3 MiB. This stream stresses frame count at a small resolution. The 72-frame overlap and 60-second UHD cases exercise higher pixel loads separately.
- Independent decoded-pixel hashes verified the two occurrence outputs on H.264, ProRes and VFR. Every frame before the scoped boundary was identical between occurrences, and every frame inside the graded half differed. The scene-match fixture applied −0.75 EV to the selected flat shot, preserved an authored exposure ramp in the reference and an excluded shot, and rejected an animated target.
- Direct Core Video tests cover all eight orientations, including mirrors, on an asymmetric source. The pre-render 10-bit ramp preserves all 1,024 values, including values outside the nominal range. The V16 and V17 exact-time cases cover hold restoration at a shot boundary and a scoped edit inside a linear interval.
- The packaged importer rejected PQ, HLG and Log fixtures. It also rejected tagged SDR fixtures at 61 fps, 4160 pixels wide and 1801 seconds long before creating a project. The raw results are in `.build/evidence/p2-media-negative.log`.
- The native worker connection has bounded writes and reads, one active worker slot, version and handler negotiation, and input staging limits. Native tests passed write timeout, cancellation during a blocked write, closed pipes and malformed JSON. The packaged worker still completed both still smokes and all six video fixture smokes. The latest native suite ran 46 tests, and the worker suite ran 13 tests.
- The paused video workspace posts a coalesced assistive-technology announcement for the loaded clip, source time, saved grade and scope. Its Swift build passed. The speech and Reduce Motion checks require an unlocked desktop session.

### P2 media fixture inventory

These are archived development results from the primary checkout's `.build/evidence/` directory. The owner contract defines the required oracle for every fixture. A named evidence file identifies the recorded result, which can cover a narrower subcase. [Media acceptance fixtures](../../themegrade-spec/10_MEDIA_AND_EXPORT.md#11-acceptance-fixtures-and-tolerances)

| Fixture | Development evidence and remaining coverage |
|---|---|
| M01 tagged sRGB PNG identity | The native capability probe round-tripped sRGB PNG16 within one code value. See `native-capabilities.json`. The separate graded still smoke measured peak error 0.00000447 against its rendered buffer. |
| M02 limited-range neutral | The production decoder mapped Y=16/Y=235 with neutral chroma to exact opaque black/white before encoding across all 24 fixture pixels. The earlier encoded output oracle recorded codes 64 and 940. |
| M03 range metadata | Nine pre-encode full/limited bars met an analytic nearest-code bound. Peak differences from their independent RGB′ targets were 0.00229019 and 0.00251946. Paired peak difference was 0.00329907 across 108 channel samples. Spec 10 §4.2 records the derived acceptance bounds for these nearest-code patch interiors. |
| M04 10-bit working values | `p2-video-decode-tests.log` covers all 1,024 pre-render ramp codes. The independent identity export retained all 877 tested legal codes with zero maximum difference. |
| M05 orientation | `p2-video-decode-tests.log` covers eight orientation and mirror modes. The independent rotated export was upright at 108 × 192. The later desktop portrait walkthrough verified frame position and viewer modes for the archived portrait VFR fixture. |
| M06 CFR | `p2-60s-uhd-independent.log` and `p2-60s-portrait-independent.log` each compare 1,440 intervals across three published masters. |
| M07 VFR | `p2-zoom-video-matrix.log` records source-timing master and explicit CFR review for the portrait VFR source. The native verification checks every master interval against the frozen source range. |
| M08 PCM sync | The six long-run masters in the independent logs each have 2,880,000 PCM samples and zero offset across 60 impulses. The independent 44.1 kHz stereo record retains left and right impulse positions at 4,400 and 6,600. |
| M09 ProRes patches | `independent-workflow-review.json` records mean 0.0002842 and maximum 0.0012207 across 16,200 normalized channel samples, below the declared bounds. The later packaged media oracles add PSNR and SSIM on two synthetic patterns. Representative human review remains open. |
| M10 unsupported HDR | `p2-media-negative.log` records native refusal for PQ, HLG and declared Log. |
| M11 cancellation | `final-native-tests.log` records writer cancellation, exclusive publication and recovery tests. The overlap benchmark also cancelled during export and found no new final file. |
| M12 repeated occurrences | `p2-final-occurrences.log` and `p2-occurrence-pixels.log` record distinct clip IDs and masters from the same sources, with per-frame comparison of graded and unaffected intervals. Import and reference acceptance in the external editor remain deferred. |
| M13 disk exhaustion | `encoder-bounded-disk-full.txt` records AVFoundation wrapping ENOSPC on an isolated image and zero published or visible partial output. |
| M14 handles | The native occurrence encoder case in `final-native-tests.log` requests 5/24 s per side, truncates lead-in to 2/24 s and writes 11 exact frames. External-editor timing acceptance remains deferred. |
| M15 unsupported audio | `final-native-tests.log` records rejection of multichannel input and successful video-only export only after explicit omission. |

### Single-window workspace

The packaged `0fd90b3` app uses one native workspace scene. On the Mac desktop I closed the two earlier test copies and launched one updated copy. Command–Comma opened Settings inline. Selecting the UHD clip and importing the portrait VFR fixture both used the same main window. Video import appeared as an attached Open sheet. Returning from Settings kept the portrait clip at frame 1 of 16. The still and video packaged smokes passed on the updated bundle.

### Acceptance limits

- The native keyboard/AX work demonstrated import, named controls, exposure save, reopen, playback and scoped video edits. The full VoiceOver and Reduce Motion walkthrough required for G-P1 remains open.
- Native exports use the selected clip occurrence and its explicit source range. Multiple graded occurrences can produce separate deliverables. A single assembled multi-clip video is outside the verified workflow.
- The observed 4K export missed its aspirational throughput target. Display presentation timings and the complete desktop walkthrough remain open. The memory samples cover the specified fixture durations and dimensions.
- Tracked masks, appearance locks, preference ranker activation, editor round trips and production distribution remain open. The `p0-p4` integration branch includes FCPXML 1.10 preflight and exact native cut mapping, offline preference training and portable manual mask geometry. The FCP tests use synthetic 24 fps decoded media with and without embedded QuickTime timecode. The mask tests cover source coordinates, ordered corrections, little-endian raster bytes, feathering and alpha preservation. Desktop mask editing and review, host round trips and bundled Apple DTD validation remain open.

Raw exact outputs and test counts are in `.build/evidence/smoke-p0-p2-{generated,real,video}.log`, `.build/evidence/final-native-tests.log`, `.build/evidence/final-worker-tests.log`, `.build/evidence/final-core-tests.log` and `.build/evidence/native-capabilities.json`.

## P3 integration evidence

The `p0-p4` branch contains the inline manual mask editor and an immutable MaskBundle contract. Headless tests verify exact VFR sample binding, rotated portrait coordinates, stale-project and source rejection, independent occurrences, and a portable round trip. The desktop gesture and assistive-technology checks remain open.

The native manual review action approves the exact indexed frame of a saved anchor. It records one explicit user review event and a new immutable revision in the same transaction, preserves the active grade and creates no learning records. Tests cover rollback, stale requests, wrong source or occurrence, and rejection of a portable approved revision without its review event. The coordinator can authenticate a reviewed mask for a bound occurrence and exact range. Renderer and final-export calls to that API, and desktop review interaction, remain open. The headless review suite passed 68 XCTest and 18 Swift Testing tests, including the live local ranker and OpenCV worker tests.

The OpenCV development profile used CPython 3.11.18, NumPy 1.26.4, and headless OpenCV 4.10.0.84 on Apple Silicon. The worker verified an injected exact flow and a real OpenCV synthetic translation. Its fixtures cover confidence and review spans, VFR source time, explicit invisibility, and authorized staged outputs. The native Swift test exercised a real local worker, verified each staged plane and rejected a mismatched revision before any plane reached the consumer. It confirmed cleanup after success and failure.

The native coordinator now publishes one chunk against a reviewed, unfeathered manual anchor. The successful job and immutable proposal commit together, and its exact review spans and planes survive reopen and portable replay. Headless tests exercise exact variable-rate timestamps, stale context, duplicate requests and rollback after a failed commit. The development API receives its working-linear proxies from its caller. Trusted native decoder wiring, multi-chunk scheduling and the desktop tracked review workflow remain open.

An exploratory real-motion check ran the pinned Farneback implementation on source samples 8–60 from NASA's Mastcam-Z recording of Ingenuity. FFprobe supplied the exact sample times. The 512 × 288 proxy used an assumed sRGB interpretation for the untagged download and the measurements used coarse visual fuselage boxes marked before tracking. Both runs flagged all nine visually out-of-frame checkpoints for review and returned unknown visibility with retained coverage at each. Neither run created an explicit invisibility mark. Mean box IoU at the nine visible checkpoints excluding the two anchor positions was 0.538 in both runs. The second run reacquired the target at sample 48 with a new anchor, then flagged a loss at sample 52. Box IoU was zero at all three measured later checkpoints. This exercises the failure and review diagnostics on one cut excerpt. Native import, masked render, a representative corpus and interactive review remain open. The credit is NASA/JPL-Caltech/ASU/MSSS. [Source footage](https://science.nasa.gov/resource/mastcam-z-video-of-ingenuity-taking-off-and-landing/)

The ignored `.worktrees/colourGrade-p0-p4/.build/evidence/tracking-real-ingenuity/` directory holds the source download, timestamps, annotations, local run script and per-frame `result.json`. The source SHA-256 is `fc25082c855f6881039d7204952a8cdc3a9cd3973f4fa611ecefa0360a668c2a`. Run the script with the integration `Analysis` and `AnalysisDependencies` resource paths in `PYTHONPATH` and the pinned bundled Python. The fresh rerun reproduced all 106 per-frame records and summary metrics exactly after excluding wall time.

The fixture ranker suite validates tie-weighted log loss, decisive accuracy and calibration on a source-grouped split. The coordinator stores inactive evaluation records and rejects stale or activation-claiming results. The production registry remains inactive pending real comparison features, protected-fixture evidence, and held-out B3/B4 results. The integrated worker suite passed 39 tests.

The Swift comparison selector admits up to eight compatible inputs, shows up to three, filters duplicate recipes and failed gates, and limits each turn to two distinct pair offers. It scores a pair by 32-feature distance, with optional probabilities from an already authorized ranker. Skipping records no preference. Seven tests cover the selector. The desktop comparison flow still needs matched, frozen render evidence and feature extraction before it can use this selector.

The final integrated headless suite passed 81 XCTest and 18 Swift Testing cases with both pinned local worker profiles enabled. The run is saved in the integration worktree at `.build/integration-tg-055-comparison-selection-swift-test.log`.

### Native tracking from source video

The opt-in, ad-hoc-signed development bundle at integration commit `a675164` ran the tracking smoke using its own packaged Python and OpenCV dependencies. AVFoundation read three exact VFR presentation samples at PTS `1/30`, `2/15` and `1/6` from a rotated H.264 fixture. The proposal reopened with 288 × 512 planes, orientation 8 and both propagation directions around the approved anchor. The workflow rejected an off-index range, stale project revision, unavailable tracking worker and changed source bytes. Cancellation after the real worker returned left no saved proposal. The same bundle passed the still and separate-process replay smoke and retained all 16 source frames in a VFR master. Results are in `.build/evidence/tg048/packaged-{tracking,still-regression,video-regression}.log`. The workflows ran headlessly. The existing single-window development app continued to run. The inline desktop action and the tracked-span review and correction workflow still need desktop and end-to-end evidence.

### Native local colour renderer

`p0-p4` now has an opt-in CPU and Metal render path for ordered, frame-resolved local layers. The tests cover signed intermediates, exact identity and target at the blend endpoints, alpha preservation, opacity, layer order, and tile coordinates. Native CTest and all five Swift colour tests passed. The maximum CPU–Metal channel difference was `2.4177134e-06` across 32,768 RGBA samples with a global LUT and two overlapping local layers, within the `2e-05` tolerance. The renderer receives already resolved mask planes and operations. Typed recipe admission, authenticated sample selection, preview and final-export routing remain open. Raw output is in `.build/integration-tg-050-local-render-test-core.log` in the integration worktree.

### Native Final Cut timeline import

The schema test used the FCPXML 1.10 DTD from Final Cut Pro Creator Studio 12.3 build 450152 on macOS build 26A434. The validator pins DTD SHA-256 `32cbad28022f9a2033acdc25d0583b16d2e12745dc5efe4fa8f16e27aa59ff53`. It passed a bare DOCTYPE and a document without a declaration, rejected an unknown attribute with the Apple DTD, rejected an external declaration before DTD validation and rejected a changed schema. The Apple file was read from the installed app and remains outside the source and distribution bundle. [Apple DTD documentation](https://developer.apple.com/documentation/professional-video-applications/document-type-definition)

The import test used six native H.264 SDR frames with a one-hour QuickTime timecode. A cut/gap/cut timeline persisted two exact source trims sharing one media record, with separate grade and mapping IDs. The native command rejected a changed movie and rolled back on an injected transaction failure. Repeating the same command replayed its receipt. The portable bundle restored the mapping and the original XML bytes. The test runs are in `.build/integration-fcpxml-dtd-test.log` and `.build/integration-fcp-timeline-import-test.log`. This verifies the coordinator and artifact closure. Desktop import, Apple DTD redistribution and editor-host round trips remain open.

### Final Cut duplicate timeline writer

The return fixture uses two independently rendered ProRes replacements for repeated cuts from one source. The writer verified each replacement's picture timing, dimensions, codec, digest and linked PCM programme. The output had a new project identity, retained cut and gap timing, names, markers and connected-audio positions, and passed the reviewed Apple DTD and a fresh native mapping. One replacement rebases to a zero source origin. The other preserves the source timecode. The original XML and media hashes were unchanged. Missing, stale, duplicated and mismatched replacement evidence was rejected. The writer returns XML, a manifest and handoff text for a native publication job. Reopening the imported project for export, replacement job and workspace wiring, and the editor-host round trip remain open. Unresolved relative connected-audio links require relinking. Unresolved absolute links can be carried in the return report for relinking.

The integrated `c627422` headless Swift suite passed 83 XCTest and 22 Swift Testing cases with the reviewed Apple DTD and both pinned local worker profiles enabled. The integration log is `.build/integration-fcpxml-return-writer-swift-test.log`.

### Tracked review, saved local grades and native Final Cut publication

The signed, tracking-enabled development package at `2ec6355` passed three headless workflows. The Swift suite passed 88 XCTest and 23 Swift Testing cases with the installed Apple DTD and both pinned worker profiles. The Python worker suite passed 39 tests. The package passed strict deep ad hoc signature verification. Build, worker and packaged workflow output are under `.build/evidence/p4-turn/` in the integration worktree. The Swift log is `.build/tg049-headless-swift.log`.

- A rotated VFR fixture produced three exact presentation samples and a same-track retrack between two approved anchors. The workflow authenticated a one-sample approval and kept the prior approved digest valid after correction. Targeted tests verified explicit invisibility and portable replay of the corrected track. The current workflow tracks one bounded chunk.
- A neutral SDR fixture showed a saved local grade in the native viewer and agreed across shuffled CPU and Metal frames. The master retry used the saved mask after a later working-grade edit. Decoding the three-frame ProRes master showed the local edit inside the approved region on the intended frame. The retry and viewer proof is in `local-grade.log`.
- Final Cut workspace import builds an ordered cut and gap list. Regression fixtures verified that reopening and portable media relinking preserve clip IDs, exact trims, independent grades and the original XML. The included-originals fixture reopened a digest-named movie after deleting the external copy. A new session needs the original `.fcpxmld` again to reauthorize bundle-relative connected audio.
- The packaged return command reopened the archived timeline and rendered two separate ProRes replacements. Both contained six frames and 12,000 mono PCM samples with the intended clipped handles. Independent FFmpeg decoding matched the corresponding nonrepeating source audio byte for byte. Decoded encoded-RGB means were 0.34843 and 0.62027 for the two global exposures. On the reviewed local frame, the means were 0.46458 inside the region and 0.34843 outside. The FCPXML retained the cut and gap timing and resolved both relative media references after the atomic directory rename. A simulated interruption after the rename recovered the SQLite job from the published files. An existing destination survived a separate publication attempt. See `final-cut.log` and `pcm.log`.

These are development-build and generated-fixture results. The actual Final Cut and Resolve host runs, desktop interaction, owner media acceptance, appearance locks and the release validation gates remain open.

### Editor and distribution access on the target Mac

Final Cut Pro Creator Studio 12.3 build 450152 opened to the subscription screen on macOS 27.0.1 build 26A434. The editor did not open, so the live import and re-export of the generated timeline remain pending. The headless Final Cut proof above still establishes the local XML, media, timing and recovery checks. [Apple’s XML import and export guide](https://support.apple.com/en-ph/guide/final-cut-pro/verdbd66ae/mac)

The local application inventory returned no installed Resolve bundle under the system and user Applications directories. The signing inventory returned one Apple Development identity and zero Developer ID Application identities. Signed distribution, notarization, clean-machine verification and the Resolve media/LUT host check remain pending. The live host check opened Final Cut once and closed it at the subscription screen. Development packages and native fixture runs use command-line verification and leave the existing ThemeGrade window available.

### Saved appearance locks and sandboxed analysis

The native development bundle built from clean `370a865` passed the packaged appearance-lock, still replay, rotated VFR tracking and Final Cut return checks. It uses one workspace scene. The appearance controls live in the video inspector and the verification processes ran headlessly. The bundle is at `.worktrees/colourGrade-p0-p4/.build/p4-lock-analysis-verified/ThemeGrade.app`. The Swift suite passed 95 XCTest and 23 Swift Testing cases with the reviewed Apple DTD and both pinned local worker profiles. The worker passed 39 tests, arm64 CTest passed, and `codesign --verify --deep --strict` passed for the ad hoc bundle. Raw output is in `.build/evidence/p4-lock-analysis/` in the integration checkout.

- The appearance-lock fixture pinned an immutable ancestor with a local keyframe, changed the global exposure and balance, and verified an exact three-channel match to the ancestor inside the solid mask. The edited colour outside was retained. Preview rendered the locked frame and the reopened three-frame ProRes master retained its colour. Independent inspection reported ProRes HQ, 10-bit 4:2:2, BT.709 and three decoded frames. CPU and Metal differed by at most `1.4901161e-08` in this fixture. A derived 1600 × 960 fixture exercised source-resolution lock composition followed by downsampling for preview. Its maximum CPU–Metal difference was `6.556511e-07`. Explicit unlock created a new grade and left the saved locked grade available.
- The state tests cover exact range binding, incompatible overlap on a source sample, local edits that conflict with locks, nested baselines, deduplicated artifacts, portable round trips, and blocked export snapshots with missing baseline pins. Sixteen nested baseline edges replayed. A seventeenth was rejected atomically. Native renderer tests cover signed baseline values, tiled coordinates, same-baseline mask union and bit-exact alpha. The separate two-batch 1080p fixture measured a maximum CPU–Metal RGB difference of `9.18284059e-7`.
- The packaged worker used the bundled Python runtime for still descriptors and retrieval, and the pinned OpenCV runtime for tracking and corrective retracking on the rotated VFR fixture. A separately instrumented ad hoc copy of the helper and its sandbox-inheriting Python each received permission errors for a synthetic SQLite file, an unrelated file and a loopback connection. The native control accessed all three. The package also rejected a caller-provided Python runtime path. Keychain isolation on a shipping build, Developer ID signing, notarization and a clean-machine install remain pending.
- The Final Cut return regression rendered two ProRes cuts with six frames and 12,000 mono PCM samples each and recovered a simulated interruption after publication. Live editor acceptance remains pending as described above.

### Diagnostics report in Settings

The development package at `4a90ef4` adds the redacted diagnostics report to the existing Settings view. The JSON preview is the payload saved through the main window's attached file panel. The report reads build metadata, macOS version, recipe and engine versions and the status of known native capabilities. The export canary verified that an injected private path, free-form probe evidence, unknown identifier and invalid build ID were omitted. The packaged JSON matched its build ID and recorded 13 capability statuses. The check used synthetic private values. The desktop interaction and remaining release privacy checks still need acceptance evidence.

The same package passed the 95 XCTest and 23 Swift Testing cases, strict deep signature verification, appearance-lock ProRes replay, offline still replay, bundled VFR tracking and native Final Cut return. The latest local build is `.worktrees/colourGrade-p0-p4/.build/p4-diagnostics-verified/ThemeGrade.app`. Verification logs and the generated report are under `.build/evidence/p4-lock-analysis/` in that worktree.

### Optimized native integration package

The clean `f791516` package is an optimized arm64 development build with an ad hoc signature. It passed the exact package checksum verification for 3,506 paths and the signed dependency inventory check. The integrated Swift run passed all 100 XCTest and 23 Swift Testing cases with the reviewed Apple DTD and both pinned worker fixtures. The worker passed 40 tests and the packaging verifier passed its two focused tests. The package passed headless diagnostics, still replay, reviewed tracking, locked ProRes replay and native Final Cut return. Evidence is in `.build/evidence/p4-native/` and the app is at `.build/p4-native-verified/ThemeGrade.app` in the integration worktree. The existing ThemeGrade workspace stayed open throughout the headless runs.

- In the native region planner fixtures, reviewed target selection binds one exact mask and version. Candidate materialization covers local parameter, opacity, layer and lock requests. An unauthorized target or a protected local overlap fails before publication. The inline workspace offers explicit Region selection and deterministic clarification for supported direct spatial phrases. Provider transport used a stub and the desktop interaction remains open.
- Packaged sequential tracking reused an exact shared sample in both directions on rotated VFR media. Cancellation preserved the earlier chunk and the worker resumed after reopen. Portable import authenticated the chain, and an uncertain boundary stopped continuation. Each proposal still needs its own review. A single assembled approved revision for continuous export remains open.
- Portable export and import enforce a 100,000-object budget. A 100,001-entry manifest failed before project publication. The three existing portable round-trip and tamper cases also passed.
- The package records the directly verified SQLite archive and the pinned NumPy and OpenCV archive hashes with staged wheel records. The detached post-sign catalog SHA-256 is `6e7d3cd51d6d3dcb5c11fa7915205aa964761416f9eb2bb3c09cee776131b020`. The original CPython archive digest and complete redistribution review remain pending, along with the live editor and distribution checks above.

The optimized package preserved all 72 frames during concurrent global-grade UHD preview and ProRes export. Preview processing p95 was 440.9 ms. The concurrent interval took 27.706 seconds and peak resident memory was 775,127,040 bytes. Cancelling the follow-up export after frame processing started left the output destination empty. That run measured one synthetic 3-second clip and completed preview images. The extended spatial-grade, repeated throughput, memory-pressure and display-presentation gates remain open. The raw run is `p4-native/uhd-concurrent.log`.


### Spatial rendering on Apple Silicon

The Release CMake benchmark at `21a5517` ran on the Apple M2 Pro Mac14,9 with 12 CPU cores, 19 GPU cores, 16 GiB memory, APFS storage, macOS 27.0.1 build 26A434 and AC power. For each case, five repeats each used 20 warm-up frames and 200 measured frames. Results use nearest-rank percentiles. The render call includes lock preflight, CPU preparation, transfers and command completion. GPU time comes from completed command buffers. Fixture generation and the two pre-clamp baseline renders are outside the timed call. Some runs overlapped development builds. Raw results, hardware and toolchain information, artifact hashes and thermal snapshots are in `.build/evidence/p4-spatial/` in the integration checkout.

| Source size | Four moving local layers ABI / GPU p95 (ms) | Eight moving local layers ABI / GPU p95 (ms) | Two distinct, disjoint appearance locks ABI / GPU p95 (ms) |
|---|---:|---:|---:|
| 1280 × 720 | 9.654 / 1.678 | 16.767 / 2.648 | 19.012 / 0.757 |
| 1920 × 1080 | 18.619 / 3.924 | 16.994 / 5.470 | 46.836 / 2.132 |
| 3840 × 2160 | 63.959 / 15.001 | 60.073 / 20.179 | 165.705 / 8.647 |
| 2160 × 3840 | 75.484 / 15.445 | 59.933 / 20.492 | 136.905 / 9.074 |

The 720p matrix also covered identity, the creative global recipe and the 33-grid LUT. All 15 measured cases produced 1,000 ABI times and 1,000 completed GPU times. In the two short alternating pairs, limiting conflict validation to shared bilinear support reduced UHD two-lock ABI p95 from 1,333.4 to 331.9 ms and from 698.0 to 281.7 ms. Final-frame checksums matched before and after in both UHD and both 720p pairs. Reusing the bounds during composition also preserved the checked frame hashes. The follow-up short 720p run was noisy at p95, so it does not establish an additional speedup. Native CTest exercised the bilinear-overlap regression and bit-identical results within each backend for repeated, reordered and simultaneous full-frame and tile requests across two independent render streams.

These are synthetic renderer measurements. End-to-end locked and multilayer viewer latency, repeated spatial export throughput, sustained thermal behavior, memory pressure and a companion-editor run remain open.


### Paused integration checkpoint

The optimized Apple Silicon development package built from clean `92a770d` is at `.worktrees/colourGrade-p0-p4/.build/p4-workflow-verified/ThemeGrade.app`. Strict deep signature and detached package verification passed. The catalog SHA-256 is `af5853a653a06b95328a1d05cd0e9bf3d73d5cc62ac39606739842707a765d8c`. The full Swift run passed 111 XCTest and 23 Swift Testing cases with the local fixtures enabled. The worker passed 40 tests and the provenance verifier passed both tests. Logs and the archived replay command are in `.build/evidence/p4-workflow/` in the integration worktree.

- The packaged sandboxed tracker assembled two independently approved chunks into one five-frame rotated VFR mask, restored the approved revision from a portable bundle and rendered its local grade into a five-frame ProRes master. The checks retained exact presentation intervals and the source hash. In the main video inspector, assembly requires authentic constituent review and an agreeing shared sample. A cancelled commit, gap or conflicting seam leaves the prior grades and proposals intact.
- The packaged still comparison ran with the frozen `tg-pref-features-1` inputs. Skip wrote no judgment, a second offer was distinct, and the turn stopped after two offers. Equal, Neither, pinned rules, stale context rejection, Preview, Apply and separate offline replay passed. The result covers global still candidates in the existing comparison tray. The held-out and user evaluations remain open.
- Both archived schema-1 development apps wrote disposable fixture libraries. The new package reproduced their recipe and pixel hashes after migration to schema 2. The older apps reproduced those hashes from their respective restored schema-1 backups and rejected the migrated copies. Both backup database hashes and all 96 artifact hashes and lengths were verified independently. Existing export stages, populated recovery journals and injected rollback were covered in the migration tests. [Migration and recovery evidence](tg-067-migration-recovery.md)
- The authorized portable-copy regression rejected a nested symbolic link and verified a regular file copied beneath the chosen directory. The linked and included-source bundle round trips, oversized catalog and tampered object regressions passed.
- The appearance-lock smoke on a 1600 × 960 fixture measured a maximum CPU–Metal channel difference of `6.556511e-07`. Native preview and the reopened ProRes master retained the protected RGB. The diagnostics report, exact Final Cut XML timing and recovery, and sandboxed still replay also passed. The package was tested headlessly using disposable library copies. The existing ThemeGrade window stayed open.

P4 remains open. Live Final Cut last reached the subscription screen. The rechecked application and signing inventories still showed no installed Resolve and no Developer ID Application identity. Clean-machine installation and production signing and notarization remain open. The user asked to pause after this checkpoint. The unfinished evaluation worktree is described in the canonical handoff.


### Local project folder consolidation

On 26 November 2026, all 30 linked Git worktrees moved under the primary `colourGrade/.worktrees/` directory. Git registration, branch heads and tracked and untracked status were checked before and after. The move rebased 33 symlinks and 13 ignored virtual-environment launchers or configuration files. Archived evidence retains its original recorded paths. Worktree paths in the handoff are relative to the primary checkout.


The original Swift and CMake caches retained absolute module paths. The integration checkout archived those generated caches inside its own `.build/` and rebuilt from the consolidated path. The relocated checkout passed 110 Swift tests, 40 worker tests and the native renderer checks. The preserved signed app passed its detached byte-catalog check and completed still import and offline replay with an empty inherited environment from the new folder. No Final Cut tests ran during this checkpoint.

The optimized local build at `3a0cc91` adds **Help → ThemeGrade Guide** inside the existing Settings view, with export instructions gated by the native capability checks. The tracking-enabled bundle is `.worktrees/colourGrade-p0-p4/.build/p4-local-guide-verified/ThemeGrade.app`. Signature, package checksums, empty-environment still replay and bundled VFR tracking through assembled-mask ProRes export passed. Guide interaction and a clean secondary Mac install remain unverified. Raw logs are in `.build/evidence/p4-local-finish/` in the integration checkout. [Release readiness audit](../tg-071-release-readiness.md)


### Integrated evaluation, spatial workflow and portability

- The integration evaluation command completed all nine B0–B5 methods and controls on three held-out synthetic clips. Regenerating the Markdown report reproduced its exact SHA-256. The fixture-trained ranker’s log loss was 0.704922 and retrieval-only’s was 0.767042. Their paired difference interval was [−0.138746, 0.002391], across three synthetic sessions with decisive comparisons. B4 changed one of three selections. The occlusion fixture recorded 557 false-positive pixels and three visible re-entry frames with target loss. The ranker remains inactive. Human judgments, protected activation fixtures and authorized held-out footage remain open. The integrated report, split manifest and machine-readable results are in `.build/evidence/p4-integrated-local/evaluation/` in the integration checkout.
- The native spatial benchmark measured warmed model assignment p95 at 36.934 ms for four layers and 448.909 ms with one pinned lock. All seven short ProRes masters preserved the six source intervals. The tested clip has one spatially active source sample. The cancel run acknowledged in 2.172 ms and settled in 23.433 ms with no additional packed frame or output publication. Physical presentation and sustained-load acceptance remain open. [Spatial workflow measurements](tg-057-spatial-workflow.md)
- The focused portable suite passed all seven tests. A valid engine name mixed with a null entry reproduced the earlier malformed-manifest bug. Current import rejects malformed or unavailable engine requirements before copying objects. The aggregate byte limit admits the exact catalogue-plus-media size and rejects a one-byte short budget. Removing a required object prevents publication, and restoring it permits exact source replay and integrity verification. No second Mac was used.


The optimized development package from clean `bbaa0c1` is at `.worktrees/colourGrade-p0-p4/.build/p4-integrated-local-verified/ThemeGrade.app`. The integrated checkpoint passed 112 Swift tests, 40 worker tests, both provenance tests, the detached byte catalog, strict signature verification, headless still import and replay, diagnostics export, and sandboxed five-frame VFR assembled-mask ProRes export. Final Cut tests were excluded at the user's request. The package catalog SHA-256 is `5d27aa837180d2999784196b56272c40747a98d18b8d606cd0eb2269654619fa`. The local inventory showed zero Developer ID Application identities and no Resolve app in the standard Applications folders. G-P4 remains open.


### Native theme evidence walkthrough

The disposable single-window desktop run used the tracking-enabled development bundle from clean `89ea702`, build ID `0ca1f38084e4a101ba074d26804c3a55852b82cddf30780c32fbc4bbca109e68`. Settings displayed a temporary Application Support path inside the integration checkout. The temporary library was seeded by the packaged synthetic still workflow and had a saved +1 EV grade.

- The native sidebar reopened the fixture at +1.00 EV. The theme evidence inspector opened as an attached sheet. Expanding the recorded approval showed theme scope, explicit user action, source range, result grade and labels for the original and approved previews.
- The approved-example gallery showed source-media, luminance, colour-profile and selected-aspect filters. The Video filter excluded the synthetic still. Switching to version 1 exposed the separate project-pin and current-theme actions. The persistence test also covers selected aspects, recorded reasons, revocation, rollback, reopen and portable import.
- Dismissing the sheet returned to the main workspace. The Settings button and Diagnostics preview worked inside the same main window. The test app was quit. A complete keyboard-only menu path, VoiceOver speech, Reduce Motion, and the entire end-to-end T-UI-02 workflow remain open.

The independently repeated evidence-browser test run passed 34 selected XCTest cases, including the ranker worker against the dedicated local fixture. Logs are in `.build/evidence/p4-evidence-browser-merge/`. The native C++ renderer suite and seven Swift colour tests passed at the same source revision. CPU/Metal maximum channel differences across the tested global and local workloads were 0.0000129379332 and 0.0000024177134. See `.build/evidence/p4-evidence-desktop/core.log`.


### Integrated preview reuse and confirmed project removal

The tracking-enabled Apple Silicon development app from clean `9cd09f1` is at `.worktrees/colourGrade-p0-p4/.build/p4-preview-removal-verified/ThemeGrade.app`. Build ID is `9b4d341295d4150e1410419a24c440cd1ddf8bedfd0f35499ef40d7ded9a49b7`. The detached package catalogue SHA-256 is `ee0a6118747360ddb0309a72ca75c8b1d7f4265bac82e47a0865fbfa0dad6875`. The ad hoc signature and detached verification passed. The integrated Swift run passed all 116 selected tests, with zero skips and no Final Cut cases. The worker passed all 40 tests. The packaged still workflow and separate-process replay, diagnostics and five-frame rotated VFR tracking, portable reopen and assembled-mask ProRes export passed. Package and smoke evidence is in `.build/evidence/p4-preview-removal/`, alongside `.build/integration-preview-removal-swift-test.log` in the integration checkout.

The integrated removal tests use disposable libraries. They exercise exact retry, stale revision, active-job rejection, retired-export admission, rollback under write failure, linked and shared managed sources, reopened theme evidence and retained tracked masks. On the Mac desktop the project-specific confirmation appeared as an attached sheet, listed what is kept and focused Cancel by default. Escape returned to the existing workspace with both projects listed. The desktop check stopped at cancellation. Physical deletion of managed source copies requires a separate confirmed, dependency-aware maintenance operation.

The locked-preview optimization and its before/after timing, output hashes and resource limits are recorded separately. [Spatial workflow benchmark](tg-057-spatial-workflow.md#paused-locked-preview-source-reuse)


### Native regional correction and export walkthrough

The single-window walkthrough used package `9cd09f1` and a disposable library created by the bundled tracking verifier. The source was a synthetic 16-frame VFR clip with a rotated raster. The desktop viewer displayed it in the expected 360 × 640 portrait orientation.

- Opened the approved tracked assembly for frames 3–7, jumped to frame 3 at 0.133 s, pinned its saved appearance, and stepped to frame 4 at 0.167 s. The lock remained visible.
- Selected a different revision labelled Needs Review for frames 3–6. Frame 4 showed unknown visibility, zero confidence and an anchor-required marker. The general approval action was disabled and the prior appearance lock was retained. Drew and saved a correction box on frame 4, explicitly approved its anchor, retracked with the bundled worker, and approved the new proposed frames 3–6. The existing lock continued to refer to the earlier saved grade and approved assembly.
- Exported the locked grade through the attached save sheet. Independent FFprobe comparison verified all 16 source presentation intervals and two exact source durations of 1/30 s and 1/10 s through one second. The reopened 360 × 640 ProRes 422 HQ master was 10-bit 4:2:2 with BT.709 metadata. The successful SQLite receipt matched the file SHA-256, and the frozen recipe contained one local layer and one appearance lock. SQLite integrity and foreign-key checks passed.
- The silent fixture’s save sheet said it would preserve audio even though the final snapshot correctly recorded an omitted audio track. The exported timing and pixels use the frozen recipe. The later `8db1aa2` package updated the label and estimate to use the same selected audio track as the output configuration.

Raw input/output probes, hashes and the checked receipt identifiers are in `.build/p4-region-desktop.jX8Hi1/independent-export.json` in the integration checkout. The source SHA-256 is `28d197388c6cdb6c31ee93890c970ecab9e59f7fea75bc1aaafda27cbeb124e4` and this master SHA-256 is `7ca0c9e2396eabf6ce97ac2f4035788833d979f5cbc0ac41140985f1dedccbef`. This run covers the native box path, review, correction, pinning and export on the test clip. Representative moving-footage performance, brush and polygon desktop gestures, and screen-reader checks are still open.

### Preview cache retention and audio preflight

The tracking-enabled Apple Silicon development package from clean `8db1aa2` is at `.worktrees/colourGrade-p0-p4/.build/p4-preview-cache-verified/ThemeGrade.app`. Its build ID is `74bf09a858b57bf3b4cc43fc97ec89207458f61dc77ba66e9c3c5a816ddd2390`. Strict signature and detached byte verification passed. The catalogue SHA-256 is `3fd05bc7cc316ba1ca84afdf88565f10e64d2f9286f8b6bdc1a40ec0274d1a97`.

- **Clear Preview Cache** drops the bounded paused-video input buffers and rebuildable local-preview binding. A cache generation prevents queued or already-decoded older requests from refilling the cleared entries. The packaged Metal verifier proved cache hit → clear → miss for local and locked paths, exact pixels, stale-request isolation and saved locked replay with a freshly opened coordinator. Removing the write guard reproduced a stale refill in the implementing worktree. The separate packaged still workflow also replayed in a new process.
- In the regional test library, Settings showed cached buffers at 7 MB and then zero immediately after clear. The main window reopened the same preview frame with the saved appearance lock. The reported count covers bounded retained video cache entries. The current display keeps its own buffers. The same clear handler is wired to macOS warning and critical memory pressure. Actual OS pressure delivery and process-wide memory savings remain unmeasured.
- The ProRes save sheet reads **No source audio** for the silent VFR clip. A synthetic 48 kHz mono AAC clip displays **Preserve audio programme** and estimated 563 KB for the H.264 review. Turning off **Preserve source audio** changes that sheet to **Video only** and 550 KB. The save-sheet checks were cancelled after reading the estimates.

The non-Final Cut Swift run passed all 116 selected tests with zero skips. Static inspection checked the Apple Silicon load commands of all 103 native files inventoried in the package. The bundle declares macOS 14.0 and the files declare either 11.0 or 14.0 as their minimum. Actual execution on macOS 14 remains open. Logs are under `.build/evidence/p4-preview-cache/` in the integration checkout. The synthetic regional source, receipt and produced master are recorded in the preceding walkthrough.

### Executable P0 reference fixtures

The clean integration commit `29340dc` passed TG-F001–006 in an arm64 release build with CPU engine `tg-color-1`, ABI 1 and SQLite 3.51.3. All 53 assertions passed across six cases, with zero skips. Eight synthetic fixture artifacts were generated and checked against manifest SHA-256 `b8f9311ca9e7b579a0041ed4590d65893d26a93c9659dd14ecd1913db6e1ea73`.

| Case | Verified outcome |
|---|---|
| TG-F001 | Invalid v4 or uppercase UUIDs and malformed digests rejected by the production contract decoders. Valid generated IDs and digests passed. |
| TG-F002 | All six forbidden tick/timescale encodings were rejected. |
| TG-F003 | Exact rational normalization and half-open sample boundaries matched the presentation index. |
| TG-F004 | C01–C04 CPU encoded values met the absolute per-channel tolerance of 0.000002. Both provenance mismatches were rejected and left the destination untouched. |
| TG-F005 | The nonmonotonic, missing-operation and reordered-operation recipes produced no compiled recipe or output. |
| TG-F006 | The real library refused UPDATE and DELETE on the saved grade. The grade, recipe digest, pointers, revision and original survived reopen. |

Replay from the bootstrapped integration checkout with `tools/p0-reference-fixtures.py --out .build/evidence/p0-fixtures-integrated` using the pinned Python and Apple SDK environment. Use a fresh output directory for another run. The recorded report SHA-256 is `26fde01c3465b6bc01954279c24ccbd93a8489cacb16c12c623e8c219c88fea2`. This catalogue is limited to the six named local fixtures. Build-bound mappings for the remaining G-P0 IPC, durability and colour cases are open.

### Native real-still walkthrough

The tracking-enabled development app from clean `8db1aa2` opened one isolated library and used the archived Apollo 17 Blue Marble source and NASA MODIS reference. Command–O opened the source picker. The workspace selected only Contrast, previewed the reference match and current treatment at 256 × 256, and applied the reference match. The persisted fit modified only Contrast, from 1 to 0.90625. A +0.50 EV manual adjustment saved with Command–S changed only Exposure.

Shot approval and Add to Theme were separate actions. The database recorded a shot-scoped selection, shot approval, and theme-scoped approval in order, with one approved example. After quitting and reopening, the inspector still showed +0.50 EV and 0.90625 contrast, and the theme browser displayed the remembered pair. The reopened grade exported to a 1881 × 1881, 16-bit PNG with embedded sRGB IEC61966-2.1. The export receipt independently matched SHA-256 `16249f93824bb602dc0477407218a99f3056e10b10eb24ff5236852df9997322`. Both input files matched their earlier recorded hashes and SQLite reported integrity and foreign keys clean.

The walkthrough combined keyboard shortcuts, an accessibility slider and pointer interactions. Tab focused Undo Grade after export. VoiceOver speech, Reduce Motion, a complete keyboard-only route and CPU fallback through the desktop remain open. The PNG and independent report are under `.build/p1-real-desktop.9eumsE/` in the integration checkout.

### Build-bound IPC and pinned bundled runtime

The independent merged replay at `9d3a35c` passed all 15 selected Swift and 10 Python cases for T-IPC-01/02/03/05. The framing regression reproduced rejection of a valid 8,192-byte header when a separator arrived in pieces. The fixed parser waits for the rest of the separator while retaining the complete-header limit. The suite also exercised concurrent grade commands on separate SQLite connections, unknown method and scope rejection, and cancellation arriving before or after completion. These checks used local synthetic fixtures. [IPC evidence and replay commands](p0-ipc-acceptance.md)

The same source produced a tracking-enabled arm64 development app under `.worktrees/colourGrade-p0-p4/.build/p4-cpython-verified/ThemeGrade.app`. The package uses the verified CPython 3.11.18 release archive from Astral's 20261026 build. Archive SHA-256 is `f3e1cd83a7f1d70e58b0d69102c18bd6867d2f973068dc5cbfd5822e445c66df`. An independent comparison of the archive against the sealed runtime found 2,028 identical normal file payloads and 10 identical link targets. Four archived bytecode files were pruned and the interpreter was signed for the analysis sandbox. The bundled library's install name remained `@rpath/libpython3.11.dylib`, and the manifest listed no absolute non-system dependency paths. The archive mismatch regression refused to stage output. [Astral release](https://github.com/astral-sh/python-build-standalone/releases/tag/20261026)

Strict signature and detached checksums passed. The catalogue SHA-256 is `07d4c68f338a621694dbbd23576bd0fde17f86a5840d2a5a2851434a3477aaa0`. With an empty inherited environment, the package completed still workflow/replay and bundled rotated VFR tracking through portable reopen and assembled-mask ProRes export. Logs and the independent archive comparison are in `.build/evidence/p4-cpython-archive/` in the integration checkout. Full runtime redistribution terms, production signing and a clean-machine runtime test remain open.

### Linked video source validation

The tracking-enabled Mac build from clean `20933bc` is in `.worktrees/colourGrade-p0-p4/.build/p4-linked-video-identity-verified/ThemeGrade.app`. Strict signature and detached integrity verification passed. The catalogue SHA-256 is `030a916467256b91155d768248e17db4851cf4f715d8853b261ed749e77095fa`. The integrated non-Final Cut Swift suite passed all 120 selected tests. The Python worker suite passed all 43 tests and the package provenance suite passed all three.

The native regression reproduced stale preview acceptance before the change. The verified implementation checks the linked source's current filesystem version before binding prepared pixels. If metadata changed, it verifies SHA-256 and length. The packaged regression rejected a same-length replacement on a warm seek, cold seek, source inspection, during a decode, before playback, and after playback started. Both tested sources had the same presentation index. A same-byte metadata change cold-decoded identical pixels and the saved spatial grade still replayed. The previous cache validation remained green. This is evidence for the exercised linked-source transitions, with latency on the new path still unmeasured. Logs are in `.build/evidence/p4-linked-video-identity/` in the integration checkout.


### Native video reference selection and application

The package from `20933bc` opened the synthetic target and the reference picker in one main workspace. The keyboard opened the file chooser for a distinct portrait VFR source. Selecting display frame 8 persisted one manual video reference at zero-based sample 7 and rational PTS 13/30 s. An independent FFprobe result agreed, and the content store verified the source and selected derivative hashes.

The bundled local worker completed the reference fit, the workspace showed it ready for review, and **Apply Reference Match** committed the worker's candidate as a hold keyframe at the target's time zero. The persisted job used the selected reference ID and exact options. No approved example was created. SQLite integrity and foreign-key checks passed. The developer evidence is at `.build/p2-reference-desktop.SAgDT6/independent-reference-report.json` in the integration checkout. This covers the representative-frame route in the media contract. The bounded segment implementation is recorded below.


### CPU fallback, shared still comparison and schema 3

The packaged `6100613` CPU diagnostic simulated Metal acquisition failure and used the actual Studio CPU renderer for import, approved +1 EV grading and reopen. It reproduced the viewer pixels and full-resolution CPU render. Native PNG16 readback peak error was 0.0000075921416 for the 1881 × 1881 NASA still and 0.0000044703484 for the generated 2 × 2 chart. The diagnostic reopens a second coordinator in the same process and encodes PNG16 directly. The interactive CPU export was verified in a later build as recorded below. Physical Metal unavailability remains untested. Logs are in `.build/evidence/p1-packaged-cpu-fallback/`.

The `f147790` package centres the still split inside the rendered image, including portrait letterboxing, and shares one two-axis scroller between the grades at source-pixel scale. Five SwiftUI render test methods covered seven cases, including landscape and portrait fractions, endpoints, transparency and Retina bounds. In the desktop fixture, Tab reached **Before and after divider** and two right-arrow presses moved 50% to 60%. Source-pixel mode showed 850 × 1700 pixels and a shared scroller that moved from its centre to the bottom while keeping 60%. VoiceOver speech, Reduce Motion and horizontal panning on the desktop remain open.

The arm64 `f147790` package passed strict signature and detached integrity verification. Catalogue SHA-256 is `aa4596eb14a971defd4b0b4cf0a486d050d8304a0652a9a92b2be74324135874`. All 134 selected XCTest cases and five Swift Testing methods passed. The package replayed an archived schema-2 library after migration, and the older binary reproduced the prior render from the verified rollback backup. Headless commands dispatch before cloud settings initialization, and the isolated headless still run produced no preference files before the desktop launch. [Migration verification](tg-067-migration-recovery.md#schema-3-packaged-cross-binary-replay)


### Managed copy review in Settings

The package at `8535b95` adds **Source → Link External Original** for a live still and a separate **Managed Source Copies** section in Settings for removed projects. Review lists the affected file, byte count and digest, and displays any blocking reason. Confirmation is bound to the exact reviewed copy and an idempotent command. Migrated schema-3 libraries safely report a retirement hold. The guarded backend keeps an active or interrupted job, an approved result or another durable use from losing its source.

In a fresh disposable library, the native app linked a byte-identical external original, then soft-removed the fixture project. Settings showed the 92-byte managed copy and its digest. The destructive confirmation named the file and project, disclosed that the external original and saved evidence would be kept, and focused Cancel. Escape returned to Settings and both copies remained. The independent database check found one removed project, both location rows and zero retirement intents. The confirmed-removal path ran in synthetic coordinator tests. No production library was used.

The arm64 `8535b95` package passed strict signature and detached integrity verification. The catalogue SHA-256 is `9e5ba00a0d483632ef5c3b3c8de7ab24bdf59817109ce48f5d87edac4e87c622`. All 135 selected XCTest cases and five Swift Testing methods passed. Bundled rotated VFR tracking also passed through portable reopen and assembled-mask ProRes export on schema 3. Logs and the independent desktop check are in `.build/evidence/p4-managed-controls-verified/` in the integration checkout.

### P2 pre-encode range oracles

The native Core Video decoder reused its actual production range and chroma conversion for M02 and the scoped M03 fixture. Nine paired bars use independent rounded full-range and limited-range code choices. Each decoded channel was checked both against its independent target and against the paired range. The fixture-specific pair bounds, including floating-point rounding allowance, were 0.01084715 for red, 0.00699238 for green and 0.01202452 for blue. A deliberate wrong-range run failed both tests. Reversing Cb and Cr failed the chromatic comparison while the neutral endpoint still passed. The original implementation passed all nine media tests. Raw logs are in `.worktrees/colourGrade-p0-p4/.build/evidence/archived-worktrees/p2-media-range-oracles/`. Spec 10 §4.2 records this pre-encode conformance bound. Lossy export quality and the remaining media gates have separate evidence.


### Packaged unsupported media admission

The `8535b95` package refused a still with an embedded Display P3 profile and videos with declared PQ, HLG and Log transfer. It also refused the 4160-pixel-wide, 61 fps and 1801-second video fixtures. The still run left an empty schema-3 library, and the rejected video commands did not create an output library. Inputs and refusal logs are in integration `.build/evidence/p0-media-rejections.ubGkQG/`. These commands exercised the packaged admission paths in a disposable home.

### Bounded video reference segments

The implementation at `d916b6e` adds a Segment mode to the attached native video reference picker. The samples are the inclusive In and Out frames and the available interior frame nearest the exact rational midpoint, with earlier PTS winning a tie. The author chooses the sample used for the offline fit. The selection persists that primary frame first, and the optional planner receives the exact frozen selected frame IDs. The default single-frame route remains available in the same sheet.

Four segment cases, two coordinator cases and eight mocked cloud cases passed on the feature source. On the rotated VFR fixture with PTS of 0, 1, 4, 5 and 9 ticks at 30 Hz, the sampled times were 0, 4 and 9 ticks. Selecting Out as primary persisted the order 9, 0 and 4. The segment checks covered cancellation, stale completion and same-length source replacement. See `.worktrees/colourGrade-p0-p4/.build/evidence/archived-worktrees/p2-reference-segment/reference-final.log`.

The clean `1c943f9` development package contains the integrated feature. Its detached inventory, nested signatures, entitlement shape and deployment load commands passed verification. The catalogue SHA-256 is `51b94fd62f646450086511c8816b5dca79235a57dfdf42a06e647e09d7c4d847`. The bundle is at integration `.build/p4-reference-segment-verified/ThemeGrade.app` and the package logs are under `.build/evidence/p4-reference-segment-verified/`.

In the native `1c943f9` window, frames 1–11 of the archived 16-frame portrait VFR reference produced samples 1, 6 and 11. Frame 11 was explicitly chosen as primary. The independent FFprobe and SQLite check confirmed the persisted order (zero-based 10, 0, 5), rational PTS (2/3, 0, 3/10 seconds), all three derivative digests, and the identity of the primary frame in the bundled offline worker request and result. The user-reviewed match was applied as a hold keyframe at target time zero and created no approved example. See integration `.build/evidence/p4-reference-segment-verified/desktop.8QPHf6/independent-segment-report.json`.


### Persistent linked video recovery

The clean `5a1bbbc` development package adds occurrence-scoped recovery while retaining any previous preview after the source becomes unavailable. Dismissing the source warning leaves **Locate Original** available in the workspace. Playback, seeking, export and source-dependent operations remain disabled until the source verifies again. Manual exposure, saturation, save and undo remain available without source pixels.

In a fresh desktop fixture, a different valid video replaced the selected source path after frame 1 displayed. Seeking raised the source warning. After dismissal, the same workspace showed **Showing previous preview** and **Locate Original**, with Play and Export disabled. The attached chooser relinked the byte-identical original from a new path. The preview resumed at the intended frame 2 and then sought to frame 3. The independent SQLite check found a second external bookmark, the original source hash in both records, no new grade version, and clean integrity and foreign keys. See integration `.build/evidence/p4-reference-recovery-verified/desktop.SINqgn/independent-relink-report.json`.

The same package passed the bundled preview-cache diagnostic, including cold and warm seek, source inspection, playback and an in-flight decode, offline manual save and undo, exact rebound pixels, metadata-only replay and saved spatial replay. The package passed detached inventory, nested signatures, sandbox entitlements and deployment load-command verification. The catalogue SHA-256 is `c43eff7592f3e215c7d660450bb4e741a7dae1df518a9df4cad4146494ff756f`. The package is at integration `.build/p4-reference-recovery-verified/ThemeGrade.app`. The source-bound non-Final Cut regression suite passed all 142 selected XCTest cases and nine Swift Testing methods. Exact-build logs are in integration `.build/evidence/p4-reference-recovery-verified/`.


### Interactive Mac CPU fallback and PNG16 export

The clean `13f11fc` development package was launched with `--diagnostic-simulate-metal-unavailable` in a disposable home. The same renderer acquisition seam that handles ordinary startup errors selected CPU and the single workspace showed **CPU**. The native chooser imported the archived 1881 × 1881 Apollo 17 still. Exposure was set to +1.00 EV, saved with Command–S, and approved. A separate app process reopened the same approved grade and exported it through the normal 16-bit sRGB PNG save sheet. The saved PNG was identical to the same-build headless CPU verification output. Its decoded peak error against the CPU render was 0.0000075921416. Independent PNG, ColorSync and SQLite checks confirmed 1881 × 1881, 16 bits, embedded sRGB, the working and accepted grade binding, the export result digest, source SHA-256 and clean library integrity. The package catalogue SHA-256 is `be71453280729fb5ad6b969170dab1935dc1ad20fcc1082cccfbe51a36ebb99d`.

Tab focused the labelled before-and-after divider and two right-arrow presses moved it from 50% to 60%. A fresh launch without the diagnostic switch selected Metal and reopened the same +1.00 EV grade. Physical GPU failure, VoiceOver speech and system Reduce Motion remain open. See integration `.build/evidence/p1-desktop-cpu/desktop.x80fHr/independent-desktop-cpu.json`.

### Packaged P2 range, matrix, timing and codec oracles

The detached-verified `777c56d` bundle completed seven archived video workflows with unchanged source hashes. Independent FFprobe checks matched all 112 source frame intervals across the ProRes masters and separately verified the 24 fps review outputs. The two audio masters carried mono PCM24 at 48 kHz with 48,000 samples and zero offset at the impulse. A 108 × 192 rotated master had no rotation metadata and matched the independently rotated pixel reference, with both mirrors and the opposite rotation serving as negative controls.

For M03, the identity exports of tagged full-range and limited-range bars differed by 0.002188 mean and 0.007354 peak across 177,120 patch-interior RGB′ channel samples. Subtracting the independently predicted source code-grid difference left 0.000630 mean and 0.002340 peak absolute residual. Applying the wrong range interpretation to the same input planes increased mean error to 0.03198–0.03625. The package rejected SMPTE 170M matrix metadata on a retagged derivative with identical decoded YUV420P bytes and otherwise matched primaries, transfer and range. No project library was created for the rejected file. The paired pre-encode conformance tolerance is now documented from the transfer matrix and the 8-bit code grids in spec 10 §4.2. Codec quality is evaluated separately.

For M09, the tagged limited-range `apch`/`yuv422p10le` master met 0.003 mean and 0.02 peak limits against the independent clamped RGB′ reference, measuring 0.000342 mean and 0.001220 peak. The 51,840 in-gamut channel samples matched exactly. Full-coded-plane PSNR/SSIM were 35.83 dB/0.9669 over six bar frames and 31.45 dB/0.9623 over 12 moving-pattern frames. These figures include chroma resampling and clipping. Representative human review remains open. The app emitted the completion summary for each workflow and the independent file oracle passed. The replay shell did not independently capture the original app exit codes. See integration `.build/evidence/p2-packaged-media-08f0abd/independent-media.json` and `replay.md`.


### Exact VFR to CFR review picture selection

Run from the integration checkout with FFmpeg, FFprobe and a packaged ThemeGrade app. Choose a new evidence directory.

```sh
python3 tools/verify-review-sample-hold.py \
    .build/evidence/video-decode-throughput/clean/ThemeGrade.app \
    .build/evidence/review-sample-hold-local
```

The verifier generates 20 distinct picture markers at irregular source intervals, supplies a private library to the packaged video workflow, and independently decodes the source, ProRes master and H.264 review. It checks the source marker at each of the 24 exact CFR frame starts. The fixture repeats nine output pictures, drops five source pictures and distinguishes midpoint sampling at 11 frame starts. A re-encoded negative control keeps all review intervals and shifts the pictures one frame early. The verifier requires that control to fail the picture check. `report.json` records exact intervals, markers, the app build and media digests.


### Native theme evidence revocation, rollback and pinning

The clean `a912bef` app opened a clone of the generated-still library. The theme inspector showed version 2 as both the default and the project pin. Its evidence detail displayed Theme scope, the source range and the approved +1 EV grade. In the disposable library, a confirmed reasoned revocation created version 3 as the current default and that version showed no approved examples. Version 2 remained the project pin and retained its historical example.

Using **Make Current Theme Version** restored version 2 as the default. Using **Use Version in Project** on version 1 changed only the project pin. An independent SQLite comparison of the original and reopened clone confirmed evidence membership counts of 0, 1 and 0 for versions 1–3, exactly one added revocation, the final version 2 default and version 1 pin, and identical working/accepted grade IDs and recipe hash. Integrity and foreign keys passed. This covers the still theme workflow in T-UI-02. The wider video scope, correction history and gallery filter matrix remains open. See integration `.build/evidence/p1-theme-desktop/run.gA6dcJ/independent-theme-history.json`.


### Native portrait VFR playback and comparison

The `a912bef` desktop app opened the archived portrait clip in one workspace and labelled it **H264 · 8-bit · VFR** with 16 frames, 108 × 192 source dimensions and no audio. The presentation control sought to frame 8 at 0.433 s. Switching Graded Fit to Original at 100% and back preserved that frame and time. Playback advanced through frame 12 at 0.700 s and stopped at frame 16 at 0.967 s, with Play available again. The separate packaged fixture replay produced an upright 16-frame ProRes master and a 24-frame CFR review file. See integration `.build/evidence/p2-portrait-desktop/desktop.JbCciI/seed.log`. This verifies the application controls and timings for the archived portrait clip. Measurement through physical presentation remains open.

### Native reviewed tracking on the archived Ingenuity excerpt

The archived 66-frame clip has undeclared matrix, transfer and primaries, and the `a912bef` package refused it before creating a project library. For the engineering run, a stream-copy derivative assumed limited-range BT.709 with square pixels. FFmpeg and FFprobe verified all 66 decoded YUV hashes and exact frame timing against the original. The derivative is part of the evidence and does not establish the original capture profile. The original file stayed unchanged. Credit is NASA/JPL-Caltech/ASU/MSSS.

The isolated clean diagnostic app `8063c74` was built from `a912bef` plus opt-in verifier hooks. It used the packaged tracking worker and the production tracking, viewport and export services. It captured samples 8–25, with samples 23–25 marked unknown. Sample 24 retained 214 thresholded coverage pixels. The app allowed previewing the unresolved treatment and rejected an attempt to approve the whole range. Final export refused the unresolved treatment before job reservation, so no unresolved master or snapshot was created. Explicit review created a distinct manifest for samples 8–12 and unlocked final export for that range.

Independent FFprobe and pixel checks matched all 66 presentation intervals in both identity and reviewed ProRes HQ masters. Only samples 8–12 changed in the full decoded raster. At annotated fuselage centres on samples 8, 10 and 12, mean 10-bit luma increased by 56.86, 59.00 and 59.06 codes, with zero change in the three distant control windows. The coarse-box IoU was 1.000 on the seed and 0.642 and 0.909 at the two propagated checkpoints. SQLite verified one tracking job, two successful exports and clean integrity and foreign keys. See integration `.build/evidence/p3-real-motion-native.DrvEGM/independent-region.json`. This is one authorized real-motion engineering case. A representative held-out corpus, comparative preference evaluation and human temporal review remain open.


### Local Settings and media preflight alignment

The clean `cb496fc` development bundle passed detached integrity and static distribution verification. The installed manifest, a fresh runtime probe and the diagnostics report agreed on all 13 status IDs. Both capability manifests passed independent digest recomputation for all 13 probe records. The package records ten experimental checks, two unavailable capabilities, one installed unvalidated provider, seven admitted codecs, two SDR profiles and five output presets. The host and optional model test lists are empty. The detached catalogue SHA-256 is `73255af28256232f56cc26a4724165f1c598bcc2bdb5d3ace138f2d34e4061d0`.

The native Settings panel listed the formats and limits from that record. It showed HEVC unavailable and live editor compatibility unverified. The desktop app admitted the archived H.264 portrait clip and offered ProRes HQ Master and H.264 Review. Simulated failing local reports refused a mismatched H.264/PNG16 intake or export preset while retaining unrelated passing presets in Swift regression tests. The packaged still-export safety diagnostic also passed again. See integration `.build/evidence/p4-capability-integrated/independent-capabilities.json`. The release-capability report digests and signed distribution verification remain required.

### Desktop refusal and explicit omission of six-channel audio

The `cb496fc` app imported a generated H.264 MOV with six distinct 48 kHz PCM24 channels. With **Preserve source audio** selected, master export refused the unsupported programme and directed the user to choose video-only export. After the checkbox was explicitly cleared, the save sheet labelled the export **Video only**. It produced a ProRes HQ master containing one video stream and zero audio streams. The independent FFprobe check preserved all 24 exact source presentation intervals. A read-only SQLite check found one succeeded export with a content-addressed receipt that matched the published file. The original SHA-256 was unchanged and SQLite integrity and foreign keys passed. See integration `.build/evidence/p2-multichannel-desktop/desktop.1DlhYY/independent-multichannel.json`.


### Recoverable native still export publication

The prior Studio regression reproduced a PNG already at its final path without a job receipt. Reopening treated the job as interrupted. The native PNG/JPEG export now reserves the destination using the same identity-bound staging infrastructure as video. It records the staged file identity, output SHA-256 and receipt before an exclusive rename. On reopen, recovery commits that attempt's receipt only when the staged name is gone and the destination matches both identity and bytes. It refuses partial stages, hard-link impostors, equal bytes at a replacement inode and changed bytes at the original inode. A late cancel after completed publication retains the original receipt.

Six injected native Studio scenarios exercised the rename and receipt boundaries. The focused suite also passed 51 XCTest cases, including the existing video export recovery, coordinator and migration checks. The still safety diagnostic retained its alias, cancellation and successful PNG16 controls for writable and read-only originals. See integration `.build/evidence/p0-still-export-recovery/` for the prior failing run and the corrected suite. The stage recovery covers regular raster files. A crash before the staging lease is recorded can leave an empty directory, with no published output or receipt. LUT directory recovery and physical power loss remain open.


### Integrated Mac development package checkpoint

The clean `4aed82ab70541d11a57862c202f323891445feb2` build passed package
integrity, detached catalogue and static distribution verification. The
detached catalogue SHA-256 is
`d4daf8b729efbfa5ed7db3984cf9b2587bde79cf7f62144310cc08490b577a1c`.
The complete selected non-Final Cut Swift run passed 145 XCTest cases
and 14 Swift Testing methods. The exact package passed PNG16 cancellation
and alias rejection in both file modes, separate-process offline still
replay, worker cancellation and recovery, and portrait VFR export. It also passed the bundled rotated-VFR tracking, exact partial review, two-anchor correction, approved chunk assembly, portable reopen and ProRes render. The real-still CPU oracle and allowlisted diagnostics replay passed on this bundle.
Independent FFprobe verified 16 exact VFR master intervals and 24
explicit CFR review intervals. SQLite integrity and foreign keys passed
in all five fixture libraries. See integration
`.build/evidence/p4-mac-development-verified/native.0HJQxG/independent-final-package.json`.

The preceding `e7de3ff` build verified the Settings accessibility change
included here. The macOS accessibility tree exposed each capability as
its own labelled element, including Still import, Video import,
Unavailable formats and Export presets. Before the change the section
combined the rows and omitted their labels in the accessibility tree.
VoiceOver speech and system Reduce Motion remain open.

### Automated Match Look and LUT recovery on 11 December 2026

The local `p0-p4` source, based on `710dc11` with working-tree changes, produced an arm64 development package at `.build/evidence/match-look/verified/ThemeGrade.app`. The detached catalogue SHA-256 is `793323966c91c3365e4a523480031f7b32b8bc77f43b460070646d2449d8c150`. Nested signatures, the detached inventory and static distribution checks passed.

- The packaged `smoke-reference` command applied and exported all four photo/video source and reference combinations through both fitter versions. The stills exported at 1881 × 1881. The video references kept the chosen frame identity, and reopened libraries kept the exact applied recipe and reference. Logs and export directories are listed in `.build/evidence/match-look/verified-{baseline,enhanced}.log`.
- The enhanced selected-shot workflow kept each selected shot's controls steady and preserved the excluded shot. Independent FFprobe checks confirmed 16 VFR and 12 CFR presentation intervals and BT.709 ProRes tags. The CFR output retained all 24,000 original mono PCM samples byte for byte. See `.build/evidence/match-look/independent-export-check.json`.
- The reviewed video protection run kept the existing saved dependency closure, reproduced the pinned RGB exactly before encoding, changed pixels outside the protection, and reopened a six-frame ProRes result. The package log is `.build/evidence/match-look/protected-final.PJNx1K/run.log`. The fitter can preserve reviewed video regions while fitting the rest of the frame. Still protection and correspondence between selected source and reference regions remain open.
- The native LUT directory publisher journals the exact directory identity and both member hashes before atomic rename. The fault suite covered cancellation, interruption, collisions, changed members and folder substitution, and also ran the raster and video recovery regressions. See `.build/evidence/match-look/lut-recovery.log`. LUT exports interrupted by older builds predate this journal. Physical power-loss testing remains open.
- The Swift suite with the reviewed local Apple DTD and pinned development workers passed 146 XCTest cases and 47 Swift Testing methods. The final worker run passed 50 tests. The headless packaged Final Cut return produced two six-frame cuts with 12,000 PCM samples per cut and recovered after injected publication interruption. It used the installed schema as a validator. Live editor acceptance remains open.
- The blinded comparison preparation checked four development pairs against their frozen exports in `.build/evidence/match-look/verified-study/`. There were zero customer judgments. The improved matcher and selected-shot workflow remain experimental. This checkpoint used automated checks only.

### Static still protection and paired regions

The follow-up adds durable still boxes to the existing grade and mask review workflow. Still protection pins an immutable ancestor grade. A functional region match compares two chosen reference areas and creates an editable local layer. Still and video previews, portable data and exports use the saved grade and reviewed mask. Video analyses the current frame inside a reviewed mask and applies the fitted controls over that mask's approved time range.

- The packaged `smoke-still-regions` test created a 1536 × 256 PNG16, rejected a fit overlapping an appearance lock, cancelled a stale preview and applied the valid paired fit. It checked 48,300 protected and 284,756 excluded pixels and confirmed the change at 77,100 fitted pixels. The decoded PNG16 stayed within one code step of the renderer and the re-export after offline reopen was byte-identical. See `.build/evidence/still-regions/smoke-final.log` and `.build/still-region-workflow.VKOm6k/evidence.json`.
- The paired video verifier applied one local layer to a reviewed one-frame region, checked the output against the chosen dark reference patch, preserved excluded RGB and an earlier source frame, and verified the ProRes export's exact presentation intervals. The combined diagnostic passed for global protected matching and paired regional matching. See `.build/evidence/still-regions/paired-debug-run.bmErHs/run.log`.
- The native suite passed 149 XCTest cases and 49 Swift Testing methods, and the worker passed 53 tests. Persistence replay round-tripped a still lock and local layer through a portable bundle. Two new AnalysisHost staging tests passed the descriptor and output-path restrictions. The headless Final Cut export and static package audit also passed. See `.build/evidence/still-regions/`.

Only automated checks ran. The paired matches above establish scoped editing and reproducible outputs on fixtures. Customer quality, representative real-footage evaluation, and signed release acceptance remain open.

The optimized package rebuilt from clean source revision `d4658a2a9a338eb00e4f0fb91ce4ff759b56ef15` is at `.build/evidence/still-regions/clean/ThemeGrade.app`. Its detached catalogue SHA-256 is `e302b06259eb99552d88d4ee2024ff87b659a8081a59bf8ad7ceeade5ebad25c`. Package integrity and static distribution verification passed. The exact package repeated PNG16 export and offline replay, protected video matching, paired ProRes export, and the native Final Cut return. See `.build/evidence/still-regions/smoke-clean-still.log`, `paired-clean.caTAXF/run.log`, and `fcpxml-clean.9fmDun/run.log` in the same evidence directory. The native Final Cut return uses the installed schema locally. Validation inside the editor and production signing remain open.

The independent PNG check confirmed two byte-identical RGBA16 exports at 1536 × 256 in `.build/still-region-workflow.7pB0QO/`. FFprobe separately confirmed BT.709 ProRes HQ and all six exact 1/24-second intervals on the paired video master. See `.build/evidence/still-regions/paired-clean.caTAXF/independent-prores.json`.

The same package passed still export refusal and recovery for original, hard-link and symlink destinations, cancellation, and exact relink/reopen in read-only and writable fixture modes. Its bundled worker passed cooperative cancellation, hung-worker and intentional-exit containment, and recovery without changing the active grade. Logs are `.build/evidence/still-regions/clean-still-export-safety.log` and `clean-analysis-ipc.log` in the same directory.

The same clean package ran the automated six-frame, 1600 × 960 Metal spatial workload. At a 1280 × 768 preview proxy, 100 warmed requests reached viewport assignment at 33.9 ms p95 with four local layers and 219.7 ms p95 with an additional appearance lock. The run also covered repeated ProRes publication, concurrent playback and cancellation. It recorded zero reported failures and 320 MiB maximum process RSS. Physical display presentation and sustained resource limits remain open. See `.build/benchmark-video-spatial.4VkIMg/workflow/report.json`.

### Clean package automated release checkpoint

The optimized app from clean `6f9a2af01014ba04200714464ef9ec4c9637217a` is at `.build/evidence/release-automation/clean/ThemeGrade.app`. The detached catalogue SHA-256 is `8cc14852645bf40f3ff28f10ea3e3f26fb834561173d2c2cfc0481f818738e33`. Strict signature and exact inventory verification passed. The distribution report verified the nested entitlement sets and 103 arm64 deployment targets at or below macOS 14. The current host runs macOS 27.0.1, and the package uses ad hoc signing. The source passed 151 XCTest cases, 49 Swift Testing tests and 53 worker tests. Evidence is in `.build/evidence/release-automation/` in the integration checkout.

- Both fitters replayed all four source/reference pairings using the archived NASA photo and Ingenuity excerpt as source media. The independent check verified four full-size sRGB PNG16s and five BT.709 ProRes outputs, including the selected-shot workflow. Every master retained the 66 exact source presentation intervals and the source's silent audio disposition. The comparison prep authenticated all four V1/V2 pairs. See `archived-match-look/independent-native.json` and the study receipts in the same directory.
- The portable sender and two fresh recipient libraries ran with an empty inherited environment on the same Mac. Both recipients rendered the sender's PNG16 byte for byte, retained the LUT and protected still grade, and restored three video reference selections at sample indexes 15, 0 and 7 and times 29/30, 0 and 13/30 seconds. Independent SQLite readback verified two managed originals in the included bundle library and two exact external locators in the linked bundle library. Both libraries passed integrity and foreign-key checks. The relocated app retained its strict signature and passed the paired still PNG16 verifier. See `portable-independent-output.log` and `relocated-regions.log`.
- The video pipeline retained a reviewed protect region and fitted an independent paired region. Exact renderer comparisons confirmed protected and excluded pixels and the unchanged time scope. FFprobe verified all six source intervals in both Rec.709 ProRes HQ masters. The separate packaged tracking check verified review, correction, range assembly, portable reopen and localized VFR export. See `exact-video-reference-regions-independent.json` and `exact-video-tracking.log`.
- The packaged Final Cut XML return verified two six-frame handled replacements, each with the original clip's exact PCM slice. It retained the original connected audio, timecode, marker and keyword, and reconciled an injected publication interruption. Validation used the installed Final Cut 12.3 schema. FFmpeg independently checked the `65³` LUT exported from the saved grade over 1,179,648 RGB samples. Peak normalized error was 0.000067 and p99 was 0.000043. Separate standalone ProRes replays retained all 12 CFR intervals and 24,000 original PCM samples byte for byte, and all 16 correctly oriented portrait VFR intervals. See `editor-interchange.EBqNxX/`.
- The bundled worker passed cooperative cancellation, hung-worker and crash containment, and fresh-worker recovery from an empty inherited environment. Reopening retained the active grade and job history. The diagnostics check saved the exact preview bytes and excluded private test fields, paths and identifiers. See `analysis-ipc.log` and `diagnostics.log`.
- The controlled [archived-media exposure comparison](match-look-archived-engineering.md) found that the enhanced fitter handled an unrelated bright band in four Mars video samples where the baseline missed the known exposure change. Both fitters missed the same stress case on the two stills. Customer preference remains unmeasured.

The checkpoint used automated checks only. A second supported setup, actual editor imports, customer judgments, and Developer ID signing and notarization remain open.

### Faster exact UHD ProRes packing

Sampling the earlier optimized app during a 72-frame 3840 × 2160 ProRes export found that 10-bit pixel packing occupied 319 of 526 worker samples. The encoder now processes independent full-size ProRes rows in bounded parallel batches and retains the original quantization. The focused tests compared every packed code with the scalar calculation.

The `d4658a2` baseline finished the 72-frame export in 20.72 seconds. The optimized performance candidate finished it in 8.76 seconds and the clean `6f9a2af` package in 9.16 seconds. Independent FFmpeg decoding produced identical frame checksums and presentation intervals across all 72 frames for all three builds. Every run started and ended at nominal thermal state. The performance candidate was an optimized development build with uncommitted integration changes. Raw logs, the sampling report and frame manifests are under `.build/evidence/video-performance/`.

Each 60-second fixture exported three times on the M2 Pro test Mac on AC power under ordinary development load. The UHD repeats used the optimized performance candidate. The portrait repeats used the clean `6f9a2af` app. The matching earlier figures are in the [P2 acceptance measurements](#p2-acceptance-extensions).

| Source | Export times (seconds) | Times as a multiple of clip length | Peak RSS |
|---|---:|---:|---:|
| 3840 × 2160 UHD, 24 fps | 174.882, 167.711, 163.704 | 2.73–2.91× | 1.00–1.18 GiB |
| 1080 × 1920 portrait, 24 fps | 45.142, 44.527, 45.606 | 0.74–0.76× | 0.92 GiB |

Independent FFprobe and FFmpeg checks confirmed 1,440 exact presentation intervals, Rec.709 ProRes HQ and 2,880,000 mono PCM24 samples in every master. All 60 audio impulses in each master stayed at their original sample positions. Every run started and ended at nominal thermal state. Physical presentation and memory pressure remain unmeasured here, and the UHD repeats exceed the 1.5× target. See `long-export-independent.json`, `uhd-60s-repeat.log` and `portrait-60s-repeat.log`.

### Automated memory pressure and animated shot protection

The clean `69332129b96a06d08761accceadbd82395d2e2e5` development app is at `.build/evidence/pressure-responsiveness/clean/ThemeGrade.app`. Its detached catalogue SHA-256 is `8341604d2fddd433522b203b5c136822800a6547863a1b5c382af87ed999bdfb`. Verification passed 151 XCTest, 49 Swift Testing, 53 worker, five package provenance and three comparison-protocol cases. The packaged still verifier also reproduced the paired PNG16 byte for byte after reopen.

- A deterministic pressure transition entered the same native handler used by the OS memory-pressure subscription. It ended full-size inspection, dropped the full decoded lock cache and reduced Fit and playback from 1280 × 768 to 640 × 384. It cancelled a reserved optional shot-detection operation and blocked a new one while the pressure state held. The viewport model received all five remaining playback samples. Normal resolution returned at the same saved grade and reproduced the original pixels. Both full-size 1600 × 960, 10-bit ProRes masters preserved six intervals. Their independently decoded FFmpeg frame and timing manifests matched byte for byte. See `exact-pressure.log` and `exact-{normal,reduced}.framemd5` in the checkpoint folder. This verifies the app's policy response. OS-level sustained pressure, physical presentation and companion-editor pressure remain open.
- Match Look now refuses a shot-wide fit on time-varying global controls. The refusal occurs before a fit job is reserved. The enhanced packaged run completed all four source/reference pairings. Independent readback confirmed one fit job for the two adjacent steady shots, preservation of the existing highlight ramp over all 22 middle-shot samples, and all 66 output intervals. See `exact-enhanced-reference.log` and `exact-shot-preservation.json`. The [paired-region exposure study](match-look-archived-engineering.md#when-the-source-and-reference-share-a-region) reproduced the correct exposure when the users' selections excluded unrelated bright content. Automated numerical coverage includes two archived photos, three independent synthetic still fixtures and four sampled frames from one video.
- The distribution audit reread the native load commands and tied bundled dependency targets and licence notices to the inventory by SHA-256. The tracking package passed with 103 Mach-O files, 129 local load edges and 69 distinct notice files. The core package passed with 36 Mach-O files, eight local load edges and 65 notice files. The tracking report keeps ten redistribution decisions pending. See `distribution-audit.json` and `core-audit.json`. This is development package evidence. Production signing, notarization and runtime acceptance on a second supported Mac remain open.

### Verified linked-video recovery after metadata changes

A trace of the earlier diagnostic recorded the linked fixture's filesystem change timestamp advancing during preview after its original SHA-256 had been restored. The file retained its inode, byte length and modification time. A paused preview now discards an affected frame and retries once through the source verifier and a fresh decode before it can display a result.

The optimized package built from clean `946b38e193c87c4f44615b74897c411d88c21992` passed two fresh runs, with an inherited environment and an empty one. The deterministic diagnostic changed only filesystem metadata during a decode and required exactly two decodes, cache isolation and identical displayed pixels. The same runs rejected different bytes at the same length during seek, full-size inspection and playback. They also recovered the original source and reproduced the saved locked preview through reopen.

The app is at `.build/evidence/pressure-responsiveness/linked-recovery-clean/ThemeGrade.app`. The detached catalogue SHA-256 is `9f5789d5c445cb38e1a22b35e32664ce3c769ee3a622391d340d670f8b8f22de`. Strict package and static distribution verification passed. The Swift suite passed all 200 cases. The pressure verifier repeated on the exact package, and the independently decoded ProRes manifests again matched each other and the preceding build. See `final-cache-*.log`, `final-pressure.log`, `final-*.framemd5` and `linked-recovery-distribution.json` in that checkpoint folder.

The same package exported all four enhanced Match Look pairings. The independent readback verified the exact authored highlight ramp across the 22 excluded samples, one successful fit of the two selected adjacent shots, and all 66 master presentation intervals. See `final-reference.log` and `final-shot-preservation.json`.

### Exact-package photo, motion and migration checks

The clean `7cb61f95de326a9acf0a3412593f1f3a53f119af` development app is at `.build/evidence/video-decode-throughput/clean/ThemeGrade.app`. Detached catalogue SHA-256 `a628dab71d516083a2ddee0c57c836398b33e804b4679c774f3b8c5304022987` passed strict signature and static distribution checks. The source passed 152 XCTest cases, 49 Swift Testing cases, 53 worker tests and five provenance tests. All checks in this checkpoint were automated.

- Changing a still reference's strength or rectangle discards an unapplied regional match and restores the preview of the saved grade. Before the fix, the strength regression reproduced an old match still on screen after Apply became unavailable. The package passed that regression and exported two byte-identical 1536 × 256 PNG16 files across offline reopen. It also replayed all four enhanced Match Look pairings and retained the authored highlight ramp over 22 excluded video samples. See `exact-still.log`, `exact-reference.log` and `exact-reference-independent.json`.
- The archived Ingenuity test rejected export of unresolved tracking coverage, marked samples 23–25 invisible and reopened the results from an included-source portable bundle. Independent FFmpeg and FFprobe checks confirmed that the 15 visible samples changed, the invisible and boundary samples matched the identity decode byte for byte, and both masters retained all 20 presentation intervals. The rotated VFR regression also passed. See `exact-visibility.json` and `exact-rotated.log`. [Archived fixture details](tg-048-native-publication.md)
- The new packaged upgrade and rollback command reverified both exact app inventories and ran archived schema 1 and 2 through upgrade to schema 3 on the current development app. Separate processes reproduced the recipe and output, verified 48 and 72 original objects per library, reopened the backups in the archived apps and rejected direct downgrade without changing the newer database or WAL bytes. See `exact-migration-schema1.log` and `exact-migration-schema2.log`. [Migration reproduction](tg-067-migration-recovery.md)

### Parallel video decoding throughput

The native input decoder now initializes disjoint output rows in bounded parallel batches and keeps the existing range, chroma interpolation, orientation and RGB arithmetic. The focused suite checked all eight orientations, all 1,024 10-bit luma codes and every RGBA sample in a rotated 10-bit frame spanning multiple batches. Before this change, the short UHD profile recorded 1,584 stack samples in input decoding during the six-second observation.

Three fresh exports per variant alternated on the same 72-frame UHD fixture under ordinary development load. The baseline was the clean `946b38e` app. The optimized trial app used the new decode code and was assembled for benchmarking before the exact-package rebuild. Export times were 8.56, 8.11 and 8.18 seconds on the baseline, and 4.83, 4.69 and 5.15 seconds on the new path. The median fell from 8.18 to 4.83 seconds. FFmpeg independently decoded identical frame and timing manifests across all six masters. Each run started and ended at nominal thermal state. These runs did not control OS caches. See `short-summary.log` and `alternating-short.15cRd2/`.

The clean `7cb61f9` tracking package exported both archived 60-second fixtures three times on the M2 Pro Mac on AC power. It used fresh app processes and did not reset OS caches. The first UHD run overlapped the tail of the sanitizer investigation.

| Source | First export (s) | Following exports (s) | Clip duration multiple | Peak RSS |
|---|---:|---:|---:|---:|
| 3840 × 2160 UHD, 24 fps | 99.482 | 98.116, 99.779 | 1.64–1.66× | 0.88–1.10 GiB |
| 1080 × 1920 portrait, 24 fps | 32.844 | 33.799, 32.667 | 0.54–0.56× | 0.82–0.85 GiB |

Independent FFprobe and FFmpeg checks verified 1,440 exact presentation intervals, Rec.709 ProRes HQ and 2,880,000 mono PCM24 samples in each output. All 60 audio impulses occupied the same sample positions as on the source. Each run started and ended at nominal thermal state. The UHD series remains above the 1.5× target. See `long-export-independent.json`, `uhd-60s-repeat.log` and `portrait-60s-repeat.log`.

The exact package also overlapped UHD preview and export on the 72-frame fixture. Both paths retained all 72 samples, preview processing reached 322.6 ms p95, peak RSS was 786,137,088 bytes, and cancellation after packing started published no output. The preview measurement ends at image generation. A separate exact-package run with `MallocGuardEdges` and `MallocScribble` enabled produced the same FFmpeg frame and timing manifest as the baseline. See `exact-overlap.log` and `exact-guarded.framemd5`.

AddressSanitizer execution remains open on this toolchain. The SwiftPM XCTest helper rejected loading the sanitizer runtime under the host's platform policy. A direct instrumented app launch stalled before entering ThemeGrade, inside sanitizer shadow-memory initialization, and the test process was stopped. Logs are in `asan-video-pixels.log` and `asan-direct-sample.txt`.

### Verified before-and-after video match review

The clean `554c7e7ddb930b992e3f8d1d5b7daab0ed0f62f0` development app is at `.build/evidence/prores-transfer/clean/ThemeGrade.app`. Its detached catalogue SHA-256 `6cc2274e1499aaff40780fc9e473d5f266050dbf7cfdb007e091b4a00c7a68c6` passed strict signature, inventory and semantic capability verification. Automated tests passed 152 XCTest cases, 49 Swift Testing cases, 53 worker tests and seven package provenance tests.

- Single-shot, selected-shot, and paired-region video matches can be reviewed as side-by-side saved and candidate grades at the same indexed source presentation frame. Apply rechecks the saved revision, clip and source identity, and verifies that the proof belongs to the rendered candidate. The native renderer returned the three archived 1280 × 720 enhanced comparisons in 0.515, 0.499 and 0.479 seconds. The saved view and working grade stayed unchanged during review, and the applied grade reproduced the candidate pixels exactly. All four baseline pairings also passed, along with the protected and paired-region replays. See `exact-reference.log`, `exact-reference-baseline.log`, `exact-reference-independent.json` and `exact-protected-reference.log`.
- The independent CFR oracle verified all 24 delivery start times and their source picture IDs. It checked nine picture holds, five dropped source pictures and a deliberately shifted render with unchanged timing. See `exact-cfr-review/report.json`. [CFR reproduction](#exact-vfr-to-cfr-review-picture-selection)
- The package audit independently recomputed all 13 probe digests, derived enabled codecs and export presets from passing probes, and bound 15 worker source records to the declared worker hash. The development snapshot has empty host and optional model lists, and records the experimental, installed-unvalidated and unavailable statuses. See `distribution-audit.json`.

### Exact ProRes transfer cache and exports

Unscaled 10-bit ProRes packing now reuses exact transfer values for repeated input channels. Every cache hit compares the full Float bit pattern. A miss uses the scalar transfer and the existing YCbCr and quantization equations. The packing test covers colliding channel values, repeated values and random values across multiple row batches.

Three timed runs per variant alternated the clean `7cb61f9` baseline and a locally assembled optimized trial with the new packing path. Concurrent development work was active during this comparison. On the 72-frame UHD fixture, median export time fell from 6.79 to 4.98 seconds. The 24-frame noise fixture measured 2.61 and 2.51 second medians, with overlapping ranges. FFmpeg frame and timing manifests matched the respective baseline for all twelve masters. See `paired-short.log` and `paired-short.S6Kz2L/`.

The exact `554c7e7` package then ran both archived 60-second fixtures three times in fresh app processes on the M2 Pro Mac on AC power. The system's filesystem caches were left in their normal state.

| Source | First export (s) | Following exports (s) | Clip duration multiple | Peak RSS |
|---|---:|---:|---:|---:|
| 3840 × 2160 UHD, 24 fps | 72.171 | 80.237, 86.762 | 1.20–1.45× | 0.87–0.94 GiB |
| 1080 × 1920 portrait, 24 fps | 24.758 | 24.683, 24.761 | 0.41× | 0.91–0.93 GiB |

All three UHD runs met the 90-second target on the archived fixture. The first two reported nominal thermal state at both endpoints. The third ended at fair, and the portrait runs reported fair at both endpoints. Independent FFmpeg and FFprobe verification found all 1,440 exact presentation intervals and 2,880,000 mono PCM24 samples in every master. Each master retained the 60 audio impulse positions with zero sample offset. See `long-export-independent.json`, `uhd-60s-repeat.log` and `portrait-60s-repeat.log`.

The clean package also reproduced the baseline's 72-frame manifest with `MallocGuardEdges` and `MallocScribble` enabled. An overlapping preview and export run preserved 72 frames in both paths, reported 313.3 ms p95 preview processing and left no final file after an in-flight cancellation. See `exact-guarded.framemd5` and `exact-overlap.log`.

### Portable video, UHD masks and blinded review

The tracking-enabled development package at `.build/evidence/portable-spatial-readiness/clean/ThemeGrade.app` was built from clean `3e814549563516ece7417a8b4b0144ba8091f7a5`. Its detached catalogue SHA-256 is `05c11d2d2a4754f1485e1c52377bda2a5dd920d5d8f3d37e119c202297479a60`. Strict ad hoc signature, inventory, capability and dependency checks passed. The automated suite passed 152 XCTest, 50 Swift Testing, 53 worker, seven package provenance and seven evaluation tests.

- An export that used the verified embedded video original previously failed on retry because the managed copy is named by digest and has no file extension. The native regression imports the bundle after removing its external original, cancels a frozen export and retries through the normal job coordinator. The completed attempt preserves the source intervals, matches its publication checksum and passes the library integrity check. See `swift-tests.log` and `.build/evidence/portable-video-retry/{before-fix,after-fix}.log`.
- The same-host portable replay passed with separate sender and receiver processes, fresh receiver libraries and a physically moved original. The copied application passed strict signature verification and reproduced all 3,504 entries in the signed package catalogue. Both linked and included transfers retained the reviewed tracked mask and pinned appearance baseline. The linked recipient rejected a same-length file with different bytes. Independent FFprobe and FFmpeg confirmed that the three upright 360 × 640 Rec.709 ProRes HQ masters had identical decoded pictures at all 16 exact VFR intervals and that every master preserved all 48,000 source PCM samples. See `exact-transfer-catalogued/report.json`. [Reproduction](tg-048-native-publication.md#replay-tracked-video-after-portable-relocation)
- The two-second UHD/24 spatial fixture retained four distinct reviewed moving masks across all 48 source samples. Three ProRes HQ masters completed in 3.25, 3.12 and 3.14 seconds under observed development load. A fourth completed in 3.41 seconds while the viewport model processed all 48 samples, seven during frame packing. A fifth job settled in 26.75 ms after in-flight cancellation and published no final file. FFprobe and FFmpeg independently verified the exact intervals, 192 moving-core probes and 240 exterior probes per published master. Maximum luma error against the expected blend was 0.074 of an 8-bit code in the cores and zero outside. See `exact-spatial/{independent.json,workflow/continuous-uhd.json,run.log}`. [Fixture and measurement scope](tg-057-spatial-workflow.md#continuous-four-layer-uhd-grading)
- The Match Look study pack used archived baseline and enhanced exports from `554c7e7`. It packed all four photo/video pairings with their exact saved reference PNGs and both full exports. The scorer rehashed the pack and summarized eight synthetic observations spanning both presentation orders. The report records customer acceptance as unmeasured. See `.build/evidence/match-look/customer-review-rehearsal/{frozen/review/review.json,synthetic-score.json,python-tests-integrated.log}`. [Preparation and scoring](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)

This checkpoint used automated testing only. Rights-cleared customer acceptance, a separate supported Mac, actual editor imports and the formal release signature and notarization remain open.

### Saved video examples and Match Look study analysis

The tracking-enabled development package at `.build/evidence/customer-release-checkpoint/clean/ThemeGrade.app` was built from clean `71995113ab14d1eb45712e37a86e20569c1e1b0d`. The detached catalogue SHA-256 is `f7f5e38904e9fe70cd413ea1dac9390a91a3e8de69cdf682fae9a67e34ae8933`. Strict ad hoc signature, inventory and capability verification passed. The automated checks passed 152 XCTest, 51 Swift Testing, 53 worker, seven provenance and 11 evaluation tests.

- Remember for This Theme previously refused saved video grades containing a reviewed spatial layer or a pinned appearance lock. The native regression saves the exact selected VFR picture, verifies the original and graded PNG pixels on both sides of the mask, and confirms the persisted approval and descriptor. It also blocks an unsaved draft or pending preview and leaves the prior evidence intact when the job becomes stale. The test uses the native renderer and coordinator with the descriptor transport stubbed. See `.build/evidence/native-video-remember/{before-fix,readiness-and-stale}.log` and `swift-tests.log`.
- The packaged Final Cut XML return now handles a 44.1 kHz stereo trim whose start is between samples. In the rotated two-cut fixture, independent DTD and media checks verified two upright 240 × 320 ProRes HQ movies. One retained six silent frames. The other retained seven frames and exactly 12,862 stereo PCM samples from source positions 9188 through 22049, with a positive `1/88200 s` start displacement. The oracle also rejected a channel-swapped copy whose receipt had been updated to match its bytes. The earlier connected-audio fixture still retained its marker, keyword, clip link and both exact 48 kHz mono slices. See `exact-editor-{rotated-stereo,mono-connected}/independent.json` and `.build/evidence/fcpxml-rotated-stereo/negative-channel-swap/oracle.log`. [Interchange reproduction](tg-063-editor-interchange.md)
- A second native Match Look rehearsal used both source orders of two development stills and two development videos from the clean `3e81454` app. The resulting eight baseline/enhanced export pairs passed the blinded pack. Thirty-two synthetic observations exercised both side orders, scene-level unusable and abstention summaries, and 10,000 participant/session resamples per medium. Reversing response file order reproduced the same score. Version 1 packs remained usable for descriptive scoring. The study reports customer acceptance as unmeasured. See `.build/evidence/match-look/customer-analysis/{study.json,synthetic-score.json,version-1-pack-score.json,python-tests.log}`. [Study protocol](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)
- Both fitters ran again on `7199511`. The eight pairing receipts and the added selected-shots receipt recorded the same clean package metadata as the development app. The four export pairs packed successfully from those receipts. See `match-{baseline,enhanced}.log`, `exact-match-study.json` and `exact-match-pack/private-audit.json`. [Verified format matrix](match-look-stage-plans.md#verified-development-formats)
- The six-second UHD/24 fixture used 12 production tracking jobs to assemble four reviewed masks across shared samples 63 and 126. The four masks stayed active on all 144 source samples. Independent FFprobe and FFmpeg checked each master at every original interval and at 1,872 moving-core and exterior luma locations. Standalone exports took 9.39–9.49 seconds under observed development load. The concurrent run took 10.34 seconds and processed all 144 viewport-model assignments, 22 during packing. Cancelling after two packs settled in 26.51 ms and published no master. See `exact-spatial-extended/{independent.json,workflow/continuous-uhd.json,run.log}`. [Workload scope and measurements](tg-057-spatial-workflow.md#six-second-tracked-mask-assembly)

All checks were automated. Customer judgments, 60-second spatial and thermal performance, physical display timing, editor imports and signed distribution remain open.

### Reduced-motion workspace status

The follow-up development app at `.build/evidence/customer-release-checkpoint/accessibility/ThemeGrade.app` was built from clean `ca8e45c86590462d96f398a2f56de3f3361e2d72`. Strict signature, inventory and capability verification passed with detached catalogue SHA-256 `e7b7cd3910893a360963dbef33c7a27d087273f9cd65a5eb6131de9854a48a0a`.

Core still and video workflows display a static activity marker under the SwiftUI Reduce Motion environment and preserve any visible operation label. Two offscreen tests reproduced the motion-policy gap and then distinguished both settings with rendered pixels. Five still-preview tests passed in the same run. The full suite passed 152 XCTest and 53 Swift Testing cases. The exact package repeated protected PNG16 replay and same-host linked and included tracked-video transfer with unchanged VFR pictures and PCM. See `.build/evidence/workspace-reduce-motion/{before-fix,after-fix}.log`, `accessibility-{distribution-audit.json,swift-tests.log,still-smoke.log,portable-smoke/report.json}`. OS settings integration and VoiceOver speech remain open.

### Approved still replay and high-depth Match Look

The tracking-enabled development package at `.build/evidence/versioned-release-coverage/clean/ThemeGrade.app` was built from clean `04d0504ad0f0a113652f1d6ed4c0e6daf79013f0`. Its detached catalogue SHA-256 is `3f1f796ceed0f067bb740ca30ffbb9df83afbcf8786050f61cb48223f49f32ee`. Strict signature, dependency, inventory and capability checks passed.

- Approved stills from another project now open in a dedicated gallery replay view. The native regression verifies exact saved pixels for a global grade and an appearance lock, including after the originating project's working grade changes. Both cases retain the current project's selected reference and result. Reverting the theme pin closes the replay and refuses the example outside that theme version. See `.build/evidence/approved-still-replay/{before-fix,final}.log`.
- The independent Match Look media checker covers an oriented 16-bit LZW RGBA TIFF, a 16-bit sRGB PNG, rotated ProRes 422 HQ source with stereo PCM, and an oppositely rotated ProRes 422 reference. Four still exports retained alpha at every pixel with zero 16-bit code error. Five video exports preserved the 24 source picture codes and intervals and all 62,000 stereo PCM sample pairs. All nine exports independently showed a material colour change. On the warm still reference fixture, the median red-minus-blue difference moved from −11,000 codes towards the +24,000 target, reaching −4,657 for the baseline and −4,216 for the enhanced fit. Both routes using the video reference reproduced the code and time of the selected reference frame. Its refusal case removes verified colour tags from the ProRes reference and requires rejection before a match export is published. See `exact-match-media-target/{independent.json,baseline.log,enhanced.log,refusal.log}`. [Verified format matrix](match-look-stage-plans.md#verified-development-formats)
- The portable CycloneDX 1.6 inventory binds all 3,504 package catalogue entries, 10 component records and 103 arm64 native files for `04d0504`. Independent schema validation and byte-for-byte regeneration passed. The report still records incomplete transitive coverage and ten pending redistribution decisions. See `ThemeGrade.cdx.json` (SHA-256 `84538a13b9b81ad1795cdbd1e367167bf64d976fbc5fe83f02e254096c1c1ec3`) and `sbom-verification.json`. [Distribution requirements](../tg-069-distribution-preparation.md#reproduce-the-development-sbom)
- The clean core profile, built from `339c685` with the same native build ID, passed those same nine Match Look exports and the unknown-profile refusal. Its static audit and CycloneDX inventory verified 3,300 catalogue entries, nine components and 36 arm64 native files. The package contains no OpenCV payload. See `core/{exact-match-media-colour/independent.json,sbom-verification.json,ThemeGrade.cdx.json}`. The core SBOM SHA-256 is `8269ba934d12357a1dbc61f513d4b899a8f007b29c7352cde4c218243cd69fc8`.

The automated suite passed 152 XCTest, 54 Swift Testing, 53 worker, eight package provenance and 11 evaluation tests. See `swift-tests.log` and the named test logs in the checkpoint folder.

```sh
.build/venv/bin/python tools/evaluation/verify_match_look_media.py \
  /path/to/ThemeGrade.app .build/match-look-media-check
```

### Sustained four-layer UHD export

The clean `04d0504` tracking app reopened a copy of the previously verified six-second UHD/24 library and linked the byte-identical source. The run matched the saved frame index, recipe and four reviewed mask manifests. After an untimed warm-up, the app published 95 ProRes HQ masters in 900.061 seconds. The host reported AC power at both ends and nominal thermal state at every timed export start and finish. Median export time was 9.509 seconds in the first third and 9.341 seconds in the last third, a measured change of −1.77% under the observed development load.

The independent checker verified the SHA-256 of all 95 outputs and decoded the first, midpoint and final masters. Each decoded master retained all 144 exact presentation intervals and passed 576 moving-core and 1,296 exterior luma probes. Maximum errors were 0.074 and 0.25 of an 8-bit luma code. The benchmark exercised repeated six-second exports. Contiguous 60-second spatial performance, physical presentation timing and the companion-editor workload remain open. See `.build/evidence/versioned-release-coverage/thermal-soak/{independent.json,workflow/thermal-soak.json,run.log}`. [Sustained workload reproduction](tg-057-spatial-workflow.md#fifteen-minute-spatial-export-workload)

### Counterbalanced Match Look review rehearsal

The development pack used eight existing Match Look export pairs and four synthetic reviewer pseudonyms. The seeded roster gave each candidate two left presentations and two right presentations per pair. The independent rehearsal hashed the media at each assigned path, verified all 32 observations against the corresponding frozen presentation and reproduced the same scores with response files reversed. The scorer marked the rehearsal as `unmeasured` for customer acceptance. The automated tests also rejected changed presentation files, a response submitted under another reviewer and side IDs differing from their assigned presentation. See `.build/evidence/match-look/counterbalanced-roster/{assignment-check.json,report.json,evaluation-tests.log}`. [Study protocol](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)

### Still draft preservation and drop-frame editor return

The integrated tracking package at `.build/evidence/automated-acceptance/clean/ThemeGrade.app` comes from clean `3affbd8b249b78e208eef78b553581195833ac0c`. The detached catalogue SHA-256 is `2b1d9ab41f4f7d3e304be2079f33c0aa46a498c40d579ec858b0bbf0b686fdc9`. The exact app passed strict ad hoc signature, dependency and capability checks. Its development CycloneDX SBOM, SHA-256 `55fedb7a5e2ae8f0002dc8d103a50492812596e5ba8abd8f983d01b6b525841b`, passed regeneration and validation against the cached official schema. See `distribution-audit.json`, `ThemeGrade.cdx.json` and `sbom-schema-verification.json`.

- The still regression queues a regional Match Look response, then changes the exposure slider before the main actor applies that response. Before the fix it persisted a mask and discarded an unsaved +0.25 EV draft. The fix cancels the fit and leaves the draft, preview, project revision and saved masks intact. After save, a fresh fit applies with the +0.25 EV working change preserved. See `.build/evidence/still-region-draft/{before-fix,after-fix}.log`.
- The exact app returned a 29.97 drop-frame timeline with a nonzero origin, two repeated trims, one-second handle requests, and distinct frozen grades. The fractional picture-end mapping retains the whole last PCM sample. The native and independent checks retained 35 and 63 picture frames, all 56,056 and 100,901 source PCM samples, the marker and the keyword. The first grade still rendered as frozen after the working grade changed. The independent checker refused an altered handle-alignment receipt with identical underlying media. See `exact-editor-drop-frame/{native.log,independent.json,build-verification.json}` and `.build/evidence/fcpxml-drop-frame/wrong-handle-receipt/oracle.log`. [Reproduction](tg-063-editor-interchange.md#drop-frame-origin-and-frozen-one-second-handles)
- Both Match Look fitters repeated all nine high-depth exports on the exact package. The check preserved still alpha, upright video geometry, exact VFR ordering and 62,000 stereo PCM pairs. It refused the unknown-profile reference and reproduced the warmer still result. See `exact-match-media/independent.json`.

The integrated suite passed 152 XCTest, 55 Swift Testing, 53 worker, 13 evaluation and eight package provenance tests. The C++ core suite and eight contract schemas also passed. All of these checks were automated.

### Minute-long UHD exports and tracked-mask drift

The clean `3affbd8` tracking app assembled four reviewed tracks over one contiguous 60-second UHD/24 source, then exported the frozen grade three times. Tracking and review took 436.022 seconds. Export times were 96.318, 98.682 and 105.313 seconds, or 1.605×, 1.645× and 1.755× the source duration. All were within the 3× development target for this four-layer workload. Independent inspection verified all 1,440 exact presentation intervals and the output digest of each master.

The intended-geometry check failed on each master. Among 93 sampled frames, 26 of 372 moving-core probes and 377 of 837 intended exterior probes exceeded the unchanged tolerances. The worst exterior difference was 4.50 luma codes. The first failure, at sample 300, had 12.08% coverage from the approved track at a point intended to remain unchanged. The stored mask predicted an increase of 1.221 codes, and the decoded master increased by 1.25 codes. Across all sampled probes, the renderer agreed with the stored-mask prediction to within 0.124 code. The 187 exterior probes with zero saved mask coverage stayed exactly unchanged in every master.

The run establishes contiguous export timing and fidelity to the saved mask planes for this fixture. This measurement led to the resampling correction verified below. See `exact-minute-uhd/{independent.json,independent-timing.json,workflow/continuous-uhd.json,run.log}` and `exact-minute-uhd.log` for the original independent failure. [Contiguous benchmark protocol](tg-057-spatial-workflow.md#contiguous-60-second-uhd-export)

### Tracking recovery and portable editor return

The tracking-enabled development app at `.build/evidence/anchor-coordinate-tracking/clean/ThemeGrade.app` was built from clean `65050bb2e2227d5370d770178561ddd5cd7f4272`. Its detached catalogue SHA-256 is `011148277f11a2cdd7f067187cb33e9ec10cd80b93510b30c57f8615f033e14e`. Strict signatures, exact inventory and dependency checks passed. The development CycloneDX SBOM regenerated byte for byte and passed the cached 1.6 schema. Its SHA-256 is `4b47825402c4245d235507b8b2c5edb33ae379be0bf0bba7cb9362896611d81d`. See `distribution-audit.json`, `ThemeGrade.cdx.json` and `sbom-schema-verification.json` in the same evidence directory.

- The bundled VFR check cancelled tracking after the first saved chunk. It confirmed the editor immediately listed that proposal and resumed from the same chunk. A five-frame approved assembly survived portable reopen and native ProRes export. An uncertain checkpoint blocked continuation. Swift regressions covered cancellation during an old and an updated worker sequence, preservation of the old proposal, new sequence creation after a grade change and duplicate refusal in the current context. See `exact-vfr-cancellation.log` and `checkpoint-scoped-suite-final.log`. [Native tracking checks](tg-048-native-publication.md)
- The bundled archived Ingenuity check refused to freeze unresolved tracking and re-exported the reviewed grade after portable reopen. Independent decoding verified 20 exact intervals in each master. Samples 8–22 changed. Explicitly invisible samples 23–25 and the two surrounding samples retained identical decoded pixels. See `exact-archived-visibility.log` and `exact-archived-visibility/independent.json`. [Archived motion protocol](tg-048-native-publication.md#archived-motion-and-explicit-invisibility)
- The bundled Final Cut XML return used the recipient library's managed picture original after relocation. It refused to publish until the exact connected WAV was reauthorized and rejected a same-length altered copy. Independent validation retained two six-frame ProRes cuts, both exact 12,000-sample PCM slices, the relative connected-audio link, a marker and a keyword. See `exact-editor-portable-audio/{native.log,independent.json,portable-verification.json}`. [Portable editor return](tg-063-editor-interchange.md)
- Both Match Look fitters repeated the high-depth source and reference matrix. The four still exports retained exact 16-bit alpha. The five video exports retained all 24 picture codes and intervals and all 62,000 stereo PCM pairs. The selected video reference frame reproduced its saved time and picture code. An unknown-colour-profile reference was refused before publication. See `exact-match-media/{independent.json,build-verification.json}`. [Verified format matrix](match-look-stage-plans.md#verified-development-formats)

The automated source checks passed 154 XCTest, 55 Swift Testing, 56 worker, eight package provenance and 13 evaluation tests. The C++ core checks and eight contract schemas also passed. No manual testing was performed.

### Contiguous UHD tracking after the drift correction

The same `65050bb` package tracked the byte-identical 60-second UHD/24 fixture. It assembled four approved tracks from 48 chunks and kept all four layers active on all 1,440 samples. Tracking and review took 506.506 seconds, about 16% longer than the original run on this Mac. The three complete ProRes HQ exports took 94.013, 91.474 and 91.800 seconds, or 1.525–1.567× the source duration. Each was within the 3× development target on this workload and started and finished at nominal thermal state.

Independent decoding verified all 1,440 exact intervals in every master. The same 93 stratified samples provided 372 moving-center probes and 837 exterior probes per master. All passed the original tolerances of 2.5 and 1.0 luma codes respectively. The maximum errors were 0.074 at the moving centers and zero outside. All 837 exterior probes had zero saved coverage and unchanged decoded luma. Maximum difference from the independent reconstruction of the approved mask blend was 0.074 code. See `exact-minute/{independent.json,workflow/continuous-uhd.json,run.log}` under `.build/evidence/anchor-coordinate-tracking/`. [Contiguous benchmark protocol](tg-057-spatial-workflow.md#recheck-after-correcting-mask-transport)

The passing check applies to the repeated synthetic fixture. Representative motion and customer judgments remain open.

### Video reference draft protection and portable source names

A native rotated VFR regression opened a saved frame and queued a reference fit. Starting a manual exposure adjustment cancelled the fitting job and retained the +0.25 EV draft. The pending fit produced no grade revision and a second fit was refused while the adjustment remained unsaved. The fit action waits for the current frame when seeking. The same run passed the reference capture, remembered spatial grade and portable ProRes retry tests. See `.build/evidence/reference-draft-and-release/{video-draft-before,video-draft-after}.log`.

The portable import regression opened an embedded original stored by digest. The video workspace heading and composed accessibility announcement now use `Original.mov`, the original asset's name. The announcement retained frame 3 at 0.133 s, the saved grade and the current shot scope. The portable ProRes retry still passed. See `.build/evidence/portable-video-workspace-name/{before-fix,after-fix}.log`.

### Single-case Match Look and native package signatures

Both development packages came from clean `57ac992bbe849a97e0e1f9fc3d361e14a4ac752a`. The tracking catalogue SHA-256 is `1a535a1ff5c038c51e6a971706e7b1ff89152201dd5ef93e6ed8aad5ae61c231`. The core catalogue SHA-256 is `6e40fa1b09fcca0450add82dca36977d8a91384bcfd823080aedf95833822bb9`.

- The earlier tracking package passed 100 of 103 strict individual native signature checks. The clean tracking package passed all 103 across all architectures after signing the three OpenCV Orbbec library copies. The 87 previously valid native files from the wheels retained their exact bytes. The clean core package passed all 36 individual checks and required no wheel file changes. The independent report verified the pinned wheel records, sandbox entitlements, Python binaries and bundled library bindings. Both CycloneDX inventories regenerated byte for byte and passed the cached 1.6 schema. See `.build/evidence/reference-draft-and-release/{native-signing-independent.json,clean-tracking/,clean-core/}`. [Distribution audit procedure](../tg-069-distribution-preparation.md#reproduce-the-local-package-audit)
- Both clean packages passed the nine high-depth Match Look exports and repeated unknown-profile refusal. Their new single-case route processed an identity photo that produced byte-identical PNG16 exports from both fitters and a VFR pair that matched source sample 11 to reference sample 4 while preserving all source presentation intervals. It rejected an out-of-range index without writing the completion marker. Both completed cases made it through the blinded pack. The private audit recorded zero judgments and customer acceptance as unmeasured. See `exact-match-media/independent.json`, `exact-match-media-core/independent.json` and `exact-single-case-review/private-audit.json` in the same evidence directory. [Single-case preparation](match-look-stage-plans.md#prepare-a-single-customer-case)
- The tracking package loaded the signed OpenCV libraries and tracked four moving masks over three chunks each. Four six-second UHD masters, including export during viewport playback, retained all 144 exact frame intervals. Across 576 center and 1,296 exterior probes per master, the worst errors were 0.074 and zero luma codes respectively. A separate cancel stopped after two packed frames and published no master. See `exact-spatial/{independent.json,workflow/continuous-uhd.json,run.log}`. [Six-second benchmark protocol](tg-057-spatial-workflow.md#six-second-tracked-mask-assembly)

The automated integrated run passed 154 XCTest, 56 Swift Testing, 56 worker, nine provenance and 14 evaluation tests. Eight contract schemas also passed. No manual testing was performed.

### Approved video replay, source relink and release candidate preparation

- Approved video examples now replay the recorded presentation frame from the authenticated original and immutable grade. The native regression reproduced the saved original and result display pixels after the author changed the working grade. It covered a local grade and a pinned appearance lock, replayed from another project in the same theme, refused a changed original and refused a theme pin outside the example. See `.build/evidence/replay-and-release-candidate/native-source-tests.log`.
- The portable linked-video regression verified that locating and reopening the original used the background path. A same-length different file left the previous preview and grade intact. Relinking recovered the exact selected frame. A late completion in another project left the current inspector unchanged. The included-original export retry also passed. See `.build/evidence/native-source-relink/targeted.log` and `.build/evidence/replay-and-release-candidate/native-source-tests.log`.
- Match Look enrollment keeps unavailable cases and their private reasons alongside completed pairs. The mixed and fully unavailable rehearsals reported enrolled and unavailable counts for both media, with zero judgments and customer acceptance unmeasured. Regression tests reject preference qualification when technical coverage exceeds the frozen limit or the rated cases fall short of the declared target. See `.build/evidence/match-look/enrollment-cli.IjGreZ/{mixed-score.json,empty-score.json,final-focused-tests.log}`. [Study enrollment rules](../../themegrade-spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports)
- Developer ID candidate preparation uses its own staged capability snapshot and verifies every native signature before publishing. The automated preflight on clean `e2131a0` refused an unavailable identity before staging and preserved the previous destination. The signing-order check inspected 100 tracking libraries and 33 core libraries from the pinned inputs. Actual Developer ID signing and notarization remain open. See `.build/evidence/developer-id-release/{release-leaf-order.json,exact-refusal.OBuQZw/report.json}`. [Candidate preparation](../tg-069-distribution-preparation.md#build-a-developer-id-candidate-locally)

The exact ad hoc apps at `.build/evidence/replay-and-release-candidate/{clean-tracking,clean-core}/ThemeGrade.app` came from clean `e2131a0dafc46c8f61289169b273194ef9cedb3e`. Both passed strict inventory, native signatures and entitlement checks. The tracking catalogue SHA-256 is `6ced4fb5cbf7648a5d06d3979a902ac812bea6feead97e324efed385e13003be`. The core catalogue SHA-256 is `7f4150e077622476d51e48a3c13da98a4505b20f113c32641f5b0269540b4a56`. Their SBOMs regenerated byte for byte and passed the cached CycloneDX 1.6 schema. The tracking app's rotated VFR test repeated cancellation recovery, saved chunk review, portable assembly and exact five-frame ProRes export. The core app repeated nine standard Match Look outputs and four single-case outputs, including both unchanged photo exports. Its blinded review pack contains two development cases and zero judgments. See `native-signing-independent.json`, `exact-vfr-tracking.log`, `exact-match-media-core/independent.json` and the two packages' audit files in the same evidence directory.

The source suite passed 154 XCTest, 57 Swift Testing, 56 worker, 13 provenance and 17 evaluation tests. Eight contract schemas passed. No manual testing was performed.

### Synchronized video comparison and mask drafts

The video workspace can show Original, Result, or a split of the same presentation frame. The original and graded previews are generated from one decoded frame. A pending seek retains both sides of the previous preview together until the next frame arrives. The rendering tests exercise portrait and landscape bounds, the divider endpoints, transparent input and source-pixel display. The VFR model test verifies that both sides share the retained frame during a seek.

The video frame buttons, playback, timeline slider and Masks toggle preserve an unsaved drawing. The native regression used the bundled VFR test fixture, blocked transport for a completed drawing and an unfinished polygon, saved and read back the mask, and verified navigation after explicit discard. See `.build/evidence/split-preview-and-release-ticket/combined-native-preview-and-mask-transport.log`.

### Editable Match Look follow-up and stapled-package checks

The clean `d4a358f78ee711b1309d3e9ab257960b82e64679` development packages are in `.build/evidence/split-preview-and-release-ticket/{clean-core,clean-tracking}/ThemeGrade.app`. Their detached catalogue SHA-256 values are `768a4cb70c8651c8d2427d04919ea67b9deb7141817288b87c85f7e029fff4db` for core and `321af630e0bbb4ccd2185590dfbb2ef923fcd9e86628adff55e35eeec94fdfa1` for tracking. Strict audits verified all 36 core and 103 tracking native files. Both software inventories regenerated byte for byte and passed the cached CycloneDX 1.6 schema.

- The exact core app passed the nine original Match Look exports, both single-case pairs and their four native starter projects. Both photo starters reopened to the byte-identical PNG16. Both selected VFR starters retained the exact grade, source and reference, frame index, output codec and audio sample count, and reproduced the selected decoded frame. The follow-up tools keep starters outside the first-pass review folder and check the participant's response and candidate before issuing a receipt. The first-pass pack contained two cases and zero judgments, with four editable projects held privately. The issuer refused a blank first pass and refused to place a starter in the review folder. See `exact-match-media-core/independent.json` and `exact-editable-review-core/private-audit.json`. [Editable follow-up procedure](match-look-stage-plans.md#prepare-an-editable-follow-up)
- The post-staple verifier allows exactly the outer ticket as an addition to the signed catalogue and records its hash in the detached evidence. Focused tests refused unrelated additions, a changed ticket after validation and an ad hoc package presented as a release. No Apple ticket validation was run. Actual notarized ThemeGrade evidence remains pending. See `.build/evidence/post-staple-check/`. [Stapled package procedure](../tg-069-distribution-preparation.md#verify-the-stapled-candidate)
- The exact tracking package repeated the bundled VFR track, cancellation recovery, exact continuation and five-frame portable ProRes export. Its automated diagnostics export retained the current build ID and 13 allowlisted capability statuses while excluding synthetic private fields, paths and identifiers. See `exact-vfr-tracking.log`, `diagnostics.json` and `diagnostics.log`.

Automated checks passed 154 XCTest, 58 Swift Testing, 56 worker, 15 package provenance and 18 evaluation tests, plus the C++ core and eight contract schemas. No manual testing was performed.

### Architecture review on 12 December 2026

The [architecture plan](../../themegrade-spec/27_STAGE_PLANS.md#architecture-upgrades) starts from these observations on `p0-p4` at `f66f16a`. The four independent probes used temporary libraries and generated media or the bundled portrait VFR fixture. The local review bundle is in `.build/evidence/architecture-review-f66f16a/`. From the integration checkout, `bash .build/evidence/architecture-review-f66f16a/run.sh` repeats the probes. Compare the output with `observations.log`. A zero exit means the measurement ran. All five findings remain open.

| Probe | Observed behaviour |
|---|---|
| `publication.swift` | After hashing a staged ProRes MOV, the probe truncated it from 104,912 to 52,456 bytes before calling the publication interface. Publication succeeded with the old digest. The same fault on PNG was refused. This fault was injected after encoding. |
| `concurrent.swift` | A second process opened the same temporary library while the first held the staged file open. Both export and shot analysis changed from running to interrupted. The staging path disappeared. |
| `workflows.swift` · still | A PNG export completed while the original clip remained selected. Immediately switching clips cancelled the second export and produced no file. |
| `workflows.swift` · video | A +1 EV draft on frame 0 disappeared after stepping to frame 1 and back. Exposure returned to 0 EV and the saved grade ID stayed unchanged. This case concerns adjustment controls. The earlier mask drawing check still stands. |
| `stillTiming.swift` | On the main thread in Release, reading, decoding and resizing a generated 3840 × 2160 PNG16 to 1280 × 720 took 550, 563, 556, 549 and 561 ms after one warm-up. Median 556 ms. Rendering and display presentation were outside the measurement. |

The default native suite skipped 16 XCTest and four Swift Testing cases. An initial run using packaged XPC resources for direct subprocess tests recorded 15 failures. With the development worker resources and reviewed Apple DTD, 154 XCTest and 58 Swift Testing cases passed. The 56 Python tests and C++ core passed. The `d4a358f` tracking package separately passed XPC recovery and rotated VFR tracking through ProRes export. See `test-summary.log`, `ipc.log` and `tracking.log` in the local review bundle. These checks predate any fixes.

### Native reference workspace

12 December 2026, Apple Silicon Mac, modified `p0-p4` tree based on `f66f16a`. The tracking-enabled development app is in `dist/ThemeGrade.app` relative to the integration checkout. Logs and isolated test libraries are under `.build/evidence/studio-redesign/`. See the [workspace plan](../../themegrade-spec/27_STAGE_PLANS.md#reference-workspace) and [Match Look acceptance sequence](match-look-stage-plans.md#reference-first-acceptance-sequence).

**Desktop walkthrough.** The first desktop walkthrough build (`2935e380a6d104c511ea4b01763152b75f0f5c2ec160f37e4315bb82b26f2fd9` catalogue) used a copy of a test library. Settings confirmed the temporary Application Support path. Relinking the archived Apollo still restored its image, but the saved MODIS reference appeared only after reselecting the project. The regression reproduced the missing reference before and after relinking. The final code restores it independently of the unavailable clip. The test retains the selected reference ID, strength and facets.

In Pair, a box from 25% to 45% on both axes read `#999697`. An illustrative `#475467` target yielded +82 red, +66 green and +48 blue. The Brand colour lock survived a 70% Colour match and Apply. History showed the working grade. Only palette and saturation were selected. This used a patch of an Earth photograph as a control, with no claim about a particular brand or a human subject. The portrait VFR test clip recovered through Locate Original. A +1 EV draft disabled stepping and playback. Discard restored 0 EV and navigation. Protect opened the drawing controls. The test session closed after inspection.

**Automated checks.** The final native suite passed 154 XCTest and 64 Swift Testing cases with the development worker resources and reviewed DTD. The analysis suite passed 56 tests. Six new cases in `ColourWorkspaceTests.swift` cover opaque sRGB sampling, top-left bounds, hex input and signed offsets, saved locks and decoded PNG output, missing-source reference recovery, export lifetime and video drafts. The original workflow probe now completes PNG export across a clip switch. The automated test also switches projects, compares bytes and retains explicit cancellation. A draft blocks frame navigation until the user decides. A2 still needs independent job ownership, scope restoration and retry coverage.

Native SwiftUI captures covered startup, settings, the still editor and portrait video. The initial minimum-width clipping and low-contrast Export label were corrected. The final still captures at 1024 × 700, 1380 × 850 and 1440 × 900 used the reopened example with one saved lock. The scopes report approximate sRGB preview samples, including reduced comparison proxies.

**Final package.** The pre-signing executable has build ID `bf52f013d97166bab105d6c38f9a2fdcc0d9cebd3b3b63d5507e6b29406e7346`. The detached catalogue SHA-256 is `fd6dae8ea8a072162eee40118a6d38c8a10dbfbe7e6a63ed2261d76353adc97e`. The signed executable SHA-256 is `2096a22085d31fdca8904ea0678b6836042045faa2682b77756ef9838c136d08` and matches that catalogue. Package inventory, catalogue and ad hoc signature verification passed. In a fresh relocated library the final app showed the saved photo reference at 70% while the original was unavailable. Locate Original restored the 1280 × 1280 preview and both sRGB readouts without reselecting the project.

| Packaged check | Observed result |
|---|---|
| Still and offline replay | Import, +1 EV, comparison, explicit theme evidence, PNG16, JPEG and 65³ LUT passed. A separate process reproduced the saved result. |
| Protected regions | The synthetic case retained 48,300 protected pixels, left 284,756 excluded pixels unchanged and brightened 77,100 pixels. Peak normalized PNG16 error was 0.00000763. Offline replay reproduced the same PNG16. Overlap and stale selection were rejected. |
| Reference combinations | The baseline and enhanced fitters both completed photo/photo, photo/video, video/photo and video/video. Enhanced selected-shot matching also passed. The inputs were the archived MODIS and Apollo photos, CFR H.264 and rotated VFR clips. |
| Video, tracking and worker | H.264, ProRes HQ and portrait VFR passed. The bundled tracker passed cancellation, review, continuation, portable reopen and five-frame ProRes export. The isolated worker recovered after a forced crash. |

**Limits at that build.** Manual regions hold the saved appearance. The optional hex target is a temporary readout. Full-clip visual review, customer preference, physical presentation, VoiceOver, system Reduce Motion, signed distribution and editor acceptance remain open. The next checkpoint covers the two A1 faults reproduced in the original review.

### Export recovery and preview checkpoint

On 12 December 2026 the modified `p0-p4` integration tree at `f66f16a` was tested with disposable libraries. The evidence directory for this pass is `.build/evidence/architecture-a1-a2-20261212/`. The earlier [architecture review](#architecture-review-on-12-december-2026) records the starting failures.

| Gate | What failed before the change | Local verification |
|---|---|---|
| A1 · T-MEDIA-05/06 | The original digest could accompany a truncated or same-length modified ProRes or H.264 file. Generic completion could also report a reserved export as successful. | The normal still and video paths hash the staged file off the main thread, retain its descriptor and check identity around exclusive rename. The tests reject corruption, replacement, links, collisions, a mismatched receipt and generic completion of reserved native and Final Cut exports. They include cancellation, injected disk-full errors, interrupted publication, independent output hashes, PNG, JPEG and LUT replay. See `.build/evidence/a1-integrity/`. |
| A1 · T-DATA-05/07 | A second opener disrupted a live export and analysis job. | `LibraryOwnershipTests` held the writer in another process. It continued writing through its original open handle after the second opener. Killing the test writer produced one interruption per abandoned job on recovery. Retry retained the frozen snapshot and got a new attempt ID. A foreign completion must fail before installing any blob. |
| A2 · T-IPC-04/05 | Starting analysis could cancel a PNG export. A cancelled retry could clear the next verification task. | `analysis-before.log` and `retry-before.log` record these failures. Tests cancel analysis during PNG publication, cancel LUT export during analysis, switch clips and projects, and immediately retry a cancelled video verification. The resulting movie must match its receipt, original frame times and durations. |
| A3 · T-UI-04 | Original reads, decode and resize blocked the main thread on selection. | The serial preview actor cancels obsolete loads. Rapid A → B → C selection shows only C, and an obsolete missing source cannot report an error. The current missing source still requests relinking. Changing an original after preview prevents export. Comparison requires a matching source preview. Approval and theme evidence require the saved working grade's completed preview. |

**Release timing.** Run `THEMEGRADE_TEST_LARGE_STILL=1 xcrun swift test -c release --filter previewKeepsFullResolutionAndAllowsMainActorWork`. The first timing pass in `large.log` used a generated 3840 × 2160 PNG16, a 1280 × 720 preview and the CPU renderer. After warm-up, selection returned in 2 ms in all five trials. Median time to the decoded and resized buffer was 571 ms and to the assigned result image was 654 ms. The longest interval in a 5 ms main actor sampling loop was 6 ms. The previous synchronous 556 ms figure measured the source read, decode and resize alone. The improvement is the time the user interface is free to respond. A separate export check compared every decoded full-size pixel with the original. This test excludes initial admission and physical screen presentation.

**Integration checks.** The final run in `integrated.log` passed 163 XCTest cases and 68 Swift Testing tests. The analysis suite passed 56 tests. All 29 evaluation tests passed, including the 11 lighting cases, using the local portable renderer and host CPU identification. To repeat the suites after bootstrap, use the reviewed Apple DTD, pinned development worker resources and the integration checkout.

```sh
export THEMEGRADE_TEST_TRACKING_RESOURCES="$PWD/.build/integration-ranker-test-resources"
export THEMEGRADE_TEST_RANKER_RESOURCES="$THEMEGRADE_TEST_TRACKING_RESOURCES"
export THEMEGRADE_TEST_FCPXML_DTD="/Applications/Final Cut Pro Creator Studio.app/Contents/Frameworks/Interchange.framework/Versions/A/Resources/FCPXMLv1_10.dtd"
xcrun swift test --scratch-path .build/workspace-swift --jobs 4
tools/themegrade test-worker
THEMEGRADE_EVAL_RENDERER="$PWD/.build/evaluation-portable-core/tg-render" PYTHONPATH=services/analysis .build/venv/bin/python -m unittest discover -s tools/evaluation -v
```

**Package.** The tracking-enabled ad hoc build in `dist/ThemeGrade.app` passed the inventory and signature checks. Signed executable SHA-256 `c870a2ee65e39609df30094b31683317b4c8052855dcb7329839dc8d173fbf2a`. Detached catalogue SHA-256 `5f9d5e8eaf7f056497b70f77f6f6a73a41dde92d3d91cee9b3f1dc1fd1f929ea`. The first safety rehearsal still expected the old generic cancellation text. The final check requires the specific export message, cancelled state, absent file and absent receipt. All eight checks in `smoke.CyUfwd/` passed on the rebuilt package. These cover still safety, still workflow and reopen, protected regions, video, both reference fitters, tracking and XPC recovery. `smoke.sh` and `final-package.log` are in the checkpoint directory.

**Visual review.** The integration reviewer inspected native SwiftUI snapshots in `ui.2iA1fn/` and `ui.ATWP9E/`. The isolated harness loaded the two archived Earth photographs, committed an exposure adjustment, and displayed a pending redraw. It then held job states open for layout inspection. At 1024 × 700 the two cancel actions were visible together for both still and video export with analysis. The still case also fit at 1440 × 900. Actual task cancellation was tested separately. These were offscreen captures.

**Limits.** Use cooperating updated builds. Advisory locks cannot coordinate older clients or external replacement of lock files. Post-rename fault recovery can still hash a published file under the maintenance lock. Real disk exhaustion, release qualification, automatic draft restoration, concurrent editing throughout a frozen video export, initial import latency and the 100-change warm preview test remain open.

### Controlled exposure experiment

This is the [Stage 7a](match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes) research comparator. It runs outside the Mac app. A reviewer supplies a neutral patch and a starting frame. The proposal uses measured display-linear luminance, a centred time window of 125 ms on either side, a 1.25 EV limit and a 1 EV/s rate limit. Gaps and cuts require a new anchor. A marked exclusion or unreliable sample keeps the original grade. The preceding correction tapers towards zero when the frames are contiguous.

The 20-second test changes the light by −1 EV and +1 EV around a 0.18 neutral patch. Both regular and irregular synthetic frame timings met the proposed exposure gates. The separate FFmpeg round trip encoded and decoded 480 silent 64 × 64 Rec.709 ProRes 422 HQ pictures at 24 fps and verified the presentation times and durations. The worst ramp's 95th percentile absolute error fell from 0.9513 EV with a fixed grade to 0.00327 EV with the measured correction. The largest absolute plateau mean was below 0.00344 EV and the highest plateau standard deviation below 0.00117 EV. Unchanged and constant-light pan controls received zero correction.

An independent fault test found a 1 EV jump just before an exclusion or a clipped patch sample. The revised correction limits that step to 1/24 EV at 24 fps. When an object covered two thirds of the neutral patch, the previous measurement incorrectly proposed 1 EV. A new 0.25 EV interquartile spread limit rejects that mixed patch. This provisional limit was chosen using development examples. A uniform replacement can still fool the measurement.

Run from the integration checkout with the bootstrapped environment and FFmpeg available. Use fresh output directories.

```sh
trial="$(mktemp -d "$PWD/.build/evidence/lighting.XXXXXX")"
.build/venv/bin/python tools/evaluation/test_adaptive_exposure.py -v
.build/venv/bin/python tools/evaluation/adaptive_exposure.py --compare --out "$trial/curves"
.build/venv/bin/python tools/evaluation/adaptive_exposure_prores.py --controls --out "$trial/prores"
```

All 11 lighting tests passed. Two final runs produced identical reports. In the checkpoint directory, `curves/report.json` hashes to `c96ac0974ea8765898bdacb5d6586346272366b864a25b9ae4adcadf937a2471` and `prores/report.json` to `9c3f5e9268feb989e1e13fbe2fbaeabbe6ab96a6e2521fda0db7cab6c360ab63` using SHA-256. The comparison files are `prores/fixed.mov` and `prores/adapt.mov`. This is an exposure-only chart test. Real faces, varied lighting, white balance, protected regions, native playback and export with audio still need independent verification.
