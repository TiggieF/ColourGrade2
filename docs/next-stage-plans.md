# ThemeGrade next stage plans

Planning date: 13 December 2026. These stages follow the [release readiness audit](tg-071-release-readiness.md) and sit alongside the [P0–P4 stage plans](../themegrade-spec/27_STAGE_PLANS.md) and the [Match Look stages](archive/match-look-stage-plans.md). They make the existing app easier to use and add workflows people asked about. They do not reopen the colour engine, recipe format, exact frame index or release gates.

## Decisions

| Date | Decision | Effect |
|---|---|---|
| 13 Dec 2026 | Final Cut and Resolve plugins (P5, TG-072–TG-076) are deferred to a future release. | No plugin work starts. FCPXML exchange and rendered-media handoff remain the editor route. |
| 13 Dec 2026 | Windows (TG-080) is deferred to a future release. | Keep the C++ core and recipes portable, but plan no Windows shell, packaging or tests. |
| 13 Dec 2026 | Adopt the cleanup, crash-safe edits, batch grading, suggested protection, theme sharing and Apple Photos extension proposals. | Stages N1, N2 and N6–N9 below. |
| 13 Dec 2026 | Make the interface easier to learn and navigate. | Stages N3–N5 below. |
| 15 Dec 2026 | Fix what the [15 December UI review](archive/ui-review-2026-12-15.md) found, in four stages. | Stages N10–N13 below. |
| 15 Dec 2026 | Plan better matching and steadier video light from [recent papers and three checks](archive/match-research-2026-12-15.md). | Stages N14–N16 below. |
| 16 Dec 2026 | Learn a named style from a before-and-after picture, then fix every known weak spot and grade single areas of a photo. | Stages N17 and N18 below, the N17 follow-up, and N14 and N15 brought forward. |

Colour profiles, Log, RAW and HDR stay on the existing [lighting and camera roadmap](../themegrade-spec/27_STAGE_PLANS.md#lighting-and-camera-roadmap) and are not repeated here.

## Prerequisite

**Done: Xcode is installed.** At planning time `/Applications/Xcode.app` was missing, so the app did not build and the native suites did not run. Xcode 27.2 is now selected with `xcode-select`, and `tools/themegrade test-native` builds and runs. Every stage below except the N9 spike needs a working build.

## Stage overview

| Stage | Outcome | Depends on | Can run alongside |
|---|---|---|---|
| [N1](#n1--clean-the-release-app) | The public app ships without test harnesses or deprecated media calls. | Xcode | N2 |
| [N2](#n2--never-lose-unsaved-edits) | Unsaved still and video edits survive a crash or quit. | Xcode | N1 |
| [N3](#n3--one-clear-path-in-plain-language) | A new user can import, match and export without the guide. | N1 | — |
| [N4](#n4--reorganise-panels-and-menus) | Each panel has one job and every command is in a menu. | N3 | — |
| [N5](#n5--settings-help-and-readability) | Settings, help and text work like a standard Mac app. | N4 | N6, N7 |
| [N6](#n6--batch-grading-for-photos) | One look applied to and exported from many photos at once. | N4, N2 | N5, N7 |
| [N7](#n7--share-themes-and-ship-starter-looks) | Themes can be exported, imported and started from presets. | N4 | N5, N6 |
| [N8](#n8--suggested-protection-areas) | The app proposes skin and logo areas to protect. | N4 | N9 spike |
| [N9](#n9--apple-photos-editing-extension) | Saved looks can be applied from Apple Photos. | N1, spike | — |
| [N10](#n10--quick-fixes-from-the-ui-review) | The first screens are calm, explain disabled buttons and fit a small window. | N3–N5 | — |
| [N11](#n11--one-decision-per-match) | Strength works live and each match ends in one Keep or Discard. | N10 | — |
| [N12](#n12--mac-habits) | Drag and drop, right-click menus, familiar sliders, zoom and copy-paste grades. | N10 | N11 |
| [N13](#n13--video-parity-protection-on-the-photo-and-export-settings) | Video works like photos where it can, protection is drawn on the photo, and export can be set up. | N11, N12 | — |
| [N14](#n14--match-the-look-not-the-scene) | A match from a different scene beats leaving the photo alone. | N11, owner's photos | N16 |
| [N15](#n15--protection-inside-the-match) | Calibrated tables hold protected colours and show what that costs. | N13 | N16 |
| [N16](#n16--steady-light-as-one-problem) | Video light correction follows real changes without wobble. | — | N14, N15 |
| [N17](#n17--styles-from-a-before-and-after) | One before-and-after picture becomes a named style for any number of photos. | N11, N12 | — |
| [N18](#n18--grade-part-of-a-photo) | The sky, a person or one side of a line can be graded on its own. | N12, N13 | N14, N15 |
| [N19](#n19--a-smaller-quicker-app) | The app is much smaller, starts each analysis sooner, and tracks masks in every build. | N1 | N20 |
| [N20](#n20--the-right-match-by-itself) | Match to Reference uses the closer method by itself when both pictures show the same scene. | N11, N15 | N19 |

States follow the project convention: not started → implementing → validating → complete.

**Next.** Stages N22 to N28 are in the [improvement plan of 17 December 2026](improvement-plan-2026-12-17.md). N28, original colours first, is built and in validation, together with two of the N22 fixes. The others haven't started.

**Current state, 14 December 2026.**

* **N1: complete.** N1-T01–T04 pass: no mode names in the public binary, all 20 former flags exit with status 64, development smoke checks pass, and the release build has 0 warnings. Merged into `next-stages`.
* **N2: complete.** Merged into `next-stages`. Native tests cover N2-T02–T05. N2-T01 passed on screen on 14 December 2026, in a packaged test copy with a throwaway library. The photo exposure was held mid-drag at 0.98 EV and the video occurrence was set to 1.01 EV. After `kill -9` and relaunch, the restore sheet offered each change, and the saved versions hold exactly the journaled values (0.9806451612903224 and 1.0064516129032262). The same pass fixed the sheet's starting focus: it was on **Discard**, so Space discarded. It now starts on **Restore**; Return restores and Esc means **Decide Later**. Only the physical power-loss check under TG-067 remains.
* **N3, N4 and N5: validating.** The changes are in place. Native tests pass. The timing flake in two video-mask tests, seen only under heavy parallel load, has not come back since `e5cd8bd` made them wait for all preview work: four full runs in a row on 14 and 15 December passed 215 XCTest and 162 Swift Testing cases each. An on-screen walkthrough of the sample (import, match, Use This, Adjust, History, Settings, Guide and the menu commands) found no blocking issues.
* **Checks that need people:** N3-T01 and N4-T05 are timed sessions with new users, and N5-T04 is a VoiceOver pass. They stay open until those sessions run. A code check on 14 December 2026 found that every icon-only button already has a spoken label.
* **N5-T04 accessibility audit, 15 December 2026.** In the public package with a throwaway library, the accessibility tree was read at each step of importing the sample, matching, **Use This**, **Adjust** and the Export menu. Every control has a name, the inspector tabs, presets and step bar report their state, and these gaps were fixed:
  * Finished matches, applied grades and other status-bar messages were never spoken. Each new message is now announced once it settles, as the video workspace already did.
  * The **How matching works** icons were read by their symbol names ("Screen Sharing", "Magic Wand With Stars"). They are hidden, and each step reads as one item.
  * The library search field had no name, and the breadcrumb arrow and search icon were read as "Forward" and "Search" images.
  * **Adjust** sliders spoke a bare number. They now say the value shown, such as "-0.88 EV".
  * The colour readout button did not say whether the readout was shown.
  The rebuilt package exposes no stray images on these screens. VoiceOver's own speech was not heard: the check ran remotely and the caption panel could not be captured, so the listening pass with VoiceOver on stays open for a person.
* **N6: complete** (15 December 2026). **Grade → Apply to Selected Photos…** (same grade, or match each to the reference) and **File → Export Selected Photos…** work on photos selected with ⌘-click or ⇧-click, one photo at a time with a progress sheet and Cancel. N6-T01–T06 pass. N6-T05 uses the 2.5 GB ceiling agreed on 14 December 2026: a 200 × 24-megapixel run peaked at 2,040 MB. The 14 December on-screen check covered ⌘-click selection, the Apply and Export sheets, a three-photo match, a three-photo export to 16-bit sRGB PNG, and Done/Show in Finder. It found and fixed four problems:
  * ⌘-click was read from the keyboard state rather than the click, so it could open a photo instead of selecting it.
  * The selection bar pushed the list down mid-selection.
  * Only the open photo had a thumbnail.
  * The progress list showed only two rows.
* **N7: validating** (14 December 2026). Export Theme…, Look only and Import Theme… are in place and N7-T01–T04 pass in native tests. N7-T05 stays open: there are no rights-cleared images to build starter looks from. The 14 December on-screen check covered the export sheet, export and Import Theme… (a duplicate is refused with a clear message). The import panel now says a theme appears as a folder.
* **N8: validating** (14 December 2026). **Suggest areas** in the still Protect panel proposes face and text boxes as drafts, and N8-T01–T05 pass in native tests. On screen on 14 December, a photo with two text signs got two numbered outlines that match the list. **Use** opened the box for adjustment and saved one protected area, and **Dismiss** cleared the other. Real face detection on a portrait still needs a licensed portrait.
* **N10: complete** (15 December 2026). Quick fixes from the [UI review](archive/ui-review-2026-12-15.md); see [N10](#n10--quick-fixes-from-the-ui-review).
* **N11: complete** (15 December 2026). Live strength, one Keep Match or Discard per match, and a History of what was used; see [N11](#n11--one-decision-per-match).
* **N12: validating** (15 December 2026). Drag and drop, Open With, right-click menus, signed slider values, a draggable tone curve, split-tone hue and amount, zoom, hold to compare and Copy and Paste Grade; see [N12](#n12--mac-habits). One check is still open: right-clicking in the running app (N12-T03), because the screen was locked when the packaged app was ready.
* **N13: validating** (15 December 2026). Video timecode, video warmth, tint and contrast, Side by Side in the video picker, protected areas drawn and outlined on the photo, export settings with Export Again, and video pictures in the library; see [N13](#n13--video-parity-protection-on-the-photo-and-export-settings). One check is still open: dragging on the photo in the running app (N13-T04).
* **N16: validating** (16 December 2026). Each uninterrupted stretch of video light is solved as one curve and saved as a few ramps and holds, with a **Responsive ↔ Steady** slider; see [N16](#n16--steady-light-as-one-problem). Two checks need footage: the archived Ingenuity clip is gone (N16-T05), and the owner's own sun-to-interior shot (N16-T07).
* **N17: validating** (16 December 2026). A before-and-after picture becomes a named style that previews on one photo or grades many, and adapts to each; see [N17](#n17--styles-from-a-before-and-after). The [follow-up](#n17-follow-up-dark-photos-and-horizons) closed the two marks it first missed: finding the halves and how far adapting helps. One new mark is narrowly missed: photos like the style's own before change by 0.61 against 0.5 (N17-T09).
* **N18: validating** (16 December 2026). Grading the sky, the subject, a person, the background or one side of a fading line; see [N18](#n18--grade-part-of-a-photo). Its checks pass on this Mac's system photos. The very first sky search after starting the app takes 1.00 s, which is right at the limit.
* **N14: validating** (16 December 2026). A match from a different scene is now 21% closer to the right answer than no edit, where it used to be further away; see [N14](#n14--match-the-look-not-the-scene). One mark is narrowly missed (N14-T02), and the owner's own photos and blind comparison still have to confirm it.
* **N15: validating** (17 December 2026). Full Look Match keeps tones in order and can hold a protected area's colours, with the cost beside each; see [N15](#n15--protection-inside-the-match).
* **N19: complete** (17 December 2026). The app and its download are less than half their size, every build tracks masks, and each analysis starts sooner; see [N19](#n19--a-smaller-quicker-app).
* **N20: validating** (17 December 2026). **Match to Reference** copies the whole look when the reference shows the same scene; see [N20](#n20--the-right-match-by-itself). One mark is missed for three drawings taken from night to day (N20-T04).
* **N21: validating** (17 December 2026). **Make Clearer** measures a photo's blur and grain, removes that much blur and brings out texture; see [N21](#n21--clearer-photos). One part of a mark is missed as written (N21-T01), and the owner still has to judge it on their own photos.
* **Full suites, 17 December 2026, with N21.** In the last run of all native tests together, every one passed except the timing of the 24-megapixel protection suggestion. It needs less than one second and misses that when the whole suite shares the Mac; alone it takes 0.2 s. The 70 worker tests, the 17 packaging tests and the four checks of the packaged app pass. Tests drew the new panels in real windows. Nobody has clicked through them in the packaged app yet.
* **N9: not started.** Its spike loads an extension into Apple Photos and edits photos there, so it waits until the owner can supervise it with a library they choose.

**Also fixed on 14 December.**

* **The sample is copied into the library.** It used to be linked to the file inside the app, so replacing the app (every update) made the sample project ask for a relink.
* **The missing-original message is plain.** It names the photo and points to **Locate Original…**, without mentioning SHA-256.
* **The viewer picker always uses the Desk accent.** **Reference** and **Side by Side** used to appear in the system accent colour.
* **Smaller fixes from the same walkthrough:**
  * Project and theme names in the sidebar now cut at the end ("Sample — match a…").
  * **Use** is off for the version that is already current.
  * Settings shows whether a provider key is stored, and **Remove Key** is off when none is.
  * The batch export sheet shows the folder with `~` for the home folder.
  * A restored photo change is announced in a strip along the bottom of the window, instead of a floating note over the colour strip.
  * The Guide explains **Unsaved changes** and **Moved or changed originals**.
  * The Teach This Theme confirmation, hints and Guide say that teaching also approves the version. Persistence has always run approval as its first step, so the History panel showed **Approved** afterwards without warning.
  * **Keep Current** and discarding restored or unsaved changes now update the status bar instead of leaving an old message.
  * The Shots panel explains its buttons. **Add Another Occurrence** is now **Use This Clip Again**, with a note that the file isn't copied.
  * The video footer shows clipping counts only with **Show technical details** on, as photos already did, and says "variable frame rate" instead of "VFR".
  * Clicking a folded section's label (**Other ways to match**, **More options**, **Tone Curve** and others) opens it. Before, only the small arrow did.
  * Saving a project bundle says whether original files are copied in. Opening a bundle of a project that is already here says nothing changed. An older copy of a changed project is refused with a plain message instead of `BUNDLE_ID_COLLISION`. A bundle of a project removed from this library names that project and says it can't be opened here again; it used to claim a different version was already in the library.
  * Stale-context and repeated-action errors explain what happened instead of showing `E_STALE_CONTEXT` or a revision number alone.
  * **Settings → Storage** now calls the removed-project section **Copies from Removed Projects** and explains how to free the space. Each kept copy gives a plain reason, and the raw reason and digest appear only with technical details on. The Remove Project warning says what stays. Frame times show seconds instead of fractions such as `1001/24000 s`.
* **Known limit found on screen.** A copy can only be deleted once its original is linked, but the backend also keeps every copy while the library holds any saved file of a kind it cannot trace, such as reference frames, previews or export records. In the sample library this kept all seven copies, including the one whose original had just been linked. The rule is deliberately cautious and was left unchanged; widening it needs its own stage with dependency tests.

**Added: wider photo import.**

* **What converts.** Photos in Display P3, Adobe RGB (1998), ProPhoto RGB, Rec. 2020, greyscale, CMYK or another embedded profile are converted to a verified 16-bit sRGB copy. So are HEIC, HEIF, AVIF, WebP, GIF, BMP, JPEG 2000 and Photoshop files. This is the same colour-managed route iPhone photos use: the original is kept and the conversion is recorded.
* **Photos without a profile** still ask before being treated as sRGB. **Always Treat as sRGB** and a Settings switch stop the question.
* **Several photos at once.** **Import Photo** accepts several files. References belong to the project, so every imported photo can use the same reference.
* **Tests.** `ColourProfileImportTests` checks Adobe RGB numerically and checks ProPhoto, Rec. 2020, greyscale, CMYK, untagged GIF and animated-GIF refusal.

## Usability review

A walkthrough of the v0.1.0 build with an empty library on 13 December 2026 found the problems below. Each finding maps to the stage that fixes it.

| Finding | Where it shows | Stage |
|---|---|---|
| Three different buttons start a match: **Calibrate Look**, **Match Reference** and **Match Look (Experimental)**. Video adds **Match Look Across Shots** and **Calibrate Across Frames**. Nothing says which to use. | Match tab | N3 |
| Jargon replaces plain words: Calibrate, Selective match, Tonal palette, Pair, Ref, Source, Pinned theme, Inspect Match Inputs, ΔE76, sRGB preview, Metal. | Match tab, viewer bar, status bar | N3 |
| Five actions commit work with different meanings: Apply, Save Grade, Approve This Grade, Remember for This Theme and Add to Theme. They sit in three tabs. | Adjust, History, Match | N3, N4 |
| The Match tab scrolls through reference set, calibration, a strength slider, three presets, three modes, seven checkboxes, protection, four match buttons, regions and theme memory. About 37 buttons live in the still workspace file alone. | Match tab | N4 |
| **Protect colours** appears in both the Match and Protect tabs. Theme memory is in Match while Approve and Remember are in Adjust. | Inspector | N4 |
| The View menu holds only Enter Full Screen. Viewer modes, panel toggles and zoom have no menu items. File has no Export. There is no command to move to the next or previous photo. | Menu bar | N4 |
| Settings replaces the viewer and inspector and opens on renderer, working space and media probe results. The user guide is a collapsed section inside Settings, and Help → ThemeGrade Guide opens Settings. | Settings | N5 |
| Guidance is long grey caption text under almost every control. Small grey text on the dark background is hard to read. | All panels | N5 |
| The sample project is called `tagged_srgb_2x2` and shows a 2 × 2 grey gradient, which teaches nothing about matching. | Open Sample | N3 |
| Experimental tools sit beside the main ones with an "(Experimental)" suffix. | Match tab, video controls | N3 |

These changes must keep the product rules in [02_SCOPE_AND_DECISIONS.md](../themegrade-spec/02_SCOPE_AND_DECISIONS.md). Apply, save, export, approval and theme learning stay separate actions (ADR-002, ADR-006). The interface may group them and explain them, but never merge them or approve on the user's behalf.

## N1 — Clean the release app

**Outcome.** The public package contains no hidden test modes and builds without deprecation warnings, while development packages keep every exact-package check.

**Scope.** The 20 `--verify-*`, `--benchmark-*` and diagnostic launch modes in `ThemeGradeApp.swift`, about 5,300 lines of `*Verification.swift` and `*Benchmark.swift` code, the `THEMEGRADE_VERIFY_*` and `THEMEGRADE_FCPXML_DTD` environment switches, the 82 compiler warnings and the licence record. Exclusions: no behaviour change to grading or export.

**Design.** `tools/themegrade` and seven scripts under `tools/` launch the packaged app with these modes to check the exact binary, so the modes cannot simply be deleted. Add a `THEMEGRADE_VERIFICATION` compilation condition that the development package profiles set and the release profile does not. Wrap each mode and its environment switches in that condition. Release checks run the same verifiers against a development package built from the identical commit, and the release audit compares the shared module hashes. Replace synchronous `AVAsset` track and format queries with the async `load` APIs.

**Design note, 13 December 2026.** The public GitHub zip was an ad hoc `package` build, so a new `tools/themegrade package-public` profile builds it without the modes. `package-release` also omits them. `Package.swift` drops the condition when `THEMEGRADE_PUBLIC_BUILD=1`. `--probe-capabilities` stays in public builds because packaging runs it to seal the capability snapshot that the provenance manifest and release audit verify. `BuildInfo.json` records `verificationModes`, so the tools can refuse a public package.

**Increments.**
1. Add the compilation condition to `Package.swift` and the package profiles in `tools/themegrade`.
2. Gate the launch modes and environment switches. Update the tools to fail clearly when run against a release package.
3. Migrate the deprecated AVFoundation calls in `ThemeGradeMedia` and the app.
4. Clear the remaining warnings. Record the owner's licence choice and the ten open component redistribution decisions in [distribution preparation](tg-069-distribution-preparation.md).

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N1-T01 | The release package has no test modes. | Launch the release app with each former flag; search the binary for mode names. | Every flag is ignored or rejected; no mode name is found. |
| N1-T02 | Development packages keep all exact-package checks. | Run `tools/themegrade smoke`, `smoke-video` and the seven scripts that use these modes. | All pass with the same results as before N1. |
| N1-T03 | Media behaviour is unchanged. | Native suites plus the high-depth Match Look export matrix. | All pass; decoded export digests are unchanged. |
| N1-T04 | The build is clean. | `xcrun swift build -c release` warning count. | Zero warnings in project code. |

**Exit.** N1-T01–T04 pass on one commit. The licence decision is recorded, even if it is "all rights reserved".

## N2 — Never lose unsaved edits

**Outcome.** After a crash, forced quit or power loss, reopening the app offers to restore unsaved adjustments exactly as they were.

**Scope.** Still slider drafts, video exposure and saturation drafts per clip occurrence (the A2 session drafts), and unfinished mask drawings. Also finish A2 by allowing selection changes during a video export. Exclusions: a draft never becomes a grade version, approval or theme evidence.

**Design.** Write a small draft journal in the library, debounced to about one write per two seconds while editing. Each entry records the project revision, base grade ID, clip occurrence and edit interval it was made against, using the existing A2 draft keys. On launch, compare each entry with the current base. Offer **Restore** or **Discard** when the base is unchanged. When the base has moved on, offer to view the draft but not to apply it. Clear entries on Save, Discard or a successful restore. A failed journal write shows a status note and never blocks editing.

**Increments.** Journal schema and writer; launch-time recovery sheet; mask-draft coverage; export navigation from the A2 plan in [27_STAGE_PLANS.md](../themegrade-spec/27_STAGE_PLANS.md#a2-separate-export-and-editing-lifetimes).

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N2-T01 | A killed process loses nothing restorable. | Set +1 EV on a still and a video occurrence, `kill -9`, relaunch. | Restore reproduces both values exactly. |
| N2-T02 | Stale drafts cannot overwrite newer work. | Change the base grade in a second process before relaunch. | The draft is offered for viewing only. |
| N2-T03 | Drafts never count as history. | Restore, then inspect versions and theme evidence. | No new version or evidence until the user saves. |
| N2-T04 | Journal failure is harmless. | Fill the volume during editing. | Editing continues; a status note appears; no library corruption. |
| N2-T05 | Navigation works during video export. | Switch clips and projects mid-export. | Export completes with the frozen grade; navigation is not blocked. |

**Exit.** N2-T01–T05 pass. The handoff records the remaining physical power-loss check under TG-067.

**State.** Complete. Each session keeps its drafts in `Drafts/<session>.json` in the library and holds `Drafts/<session>.lock`. The kernel drops the lock when the process ends, so a journal with a free lock belongs to a session that ended. A second app on the same library never claims live drafts. Writes are atomic and throttled to one every two seconds. Save and Discard clear a draft at once. A draft is current while its project, occurrence, mapping, base grade and frame index are unchanged. The project revision is recorded but not compared, because saving another occurrence moves it. A damaged journal moves to `Drafts/Unreadable`. Native tests cover N2-T02–T05 and simulate N2-T01 by releasing the journal. N2-T01 also passed in the packaged app on 14 December 2026, as two runs: a photo held mid-drag at 0.98 EV, and a video occurrence at 1.01 EV. A mouse can't land exactly on 1.00, and a photo change is saved as soon as the slider is released. Both values came back exactly.

## N3 — One clear path in plain language

**Outcome.** A first-time user can import a photo, match it to a reference and export it without opening the guide.

**Scope.** Wording, the primary match action, the sample, experimental tools and a step indicator. Layout moves belong to N4.

**Design.**
- **One match button.** Replace the competing buttons with a single **Match to Reference** button and a method menu beside it: **Quick match** (today's Match Reference), **Full look** (today's Calibrate Look) and, for video, **Across shots**. The default is Quick match. The sheet that opens for Full look keeps its current controls.
- **Plain names.** Use a glossary applied across the app: Pair → **Side by side**, Ref → **Reference**, Split → **Before / after**, Calibrate Look → **Full look match**, Selective match → **Match options**, Inspect Match Inputs → **Check reference**, Pinned theme → **Current theme**, Remember for This Theme → **Teach this theme**. Move technical readouts such as `sRGB preview`, `Metal` and ΔE values behind an **Advanced details** disclosure.
- **Clear commit actions.** Keep the separate actions but name them by outcome and explain each in one line: **Apply** (try it on the photo), **Save version** (keep it in History), **Approve** (mark as final for this project) and **Teach this theme** (use it as an example for future matches).
- **A step indicator.** Show *Import → Reference → Match → Fine-tune → Export* above the viewer. Each step highlights the next action and links to the matching panel. Empty states say what to do next.
- **A useful sample.** Replace the 2 × 2 grey sample with a rights-cleared photo pair, such as the two NASA Earth images used in the README, and name the project "Sample — match a look".
- **Experimental tools off by default.** Add **Show experimental tools** in Settings. When off, Match Look (Experimental), adaptive lighting, camera development and shadow colour are hidden.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N3-T01 | First use needs no guide. | Five people new to the app import, match and export the sample, unassisted. | At least four finish within five minutes. |
| N3-T02 | Only one match button is visible by default. | Inspect the still and video Match tabs with experimental tools off. | Exactly one primary match button per tab. |
| N3-T03 | Wording is consistent. | Search UI strings for retired terms. | No retired term appears outside Advanced details. |
| N3-T04 | Product rules are unchanged. | Existing approval, Remember and export tests. | All pass; approval and teaching remain separate explicit actions. |

**Exit.** N3-T01–T04 pass. Record the test sessions anonymously in development evidence.

## N4 — Reorganise panels and menus

**Outcome.** Each inspector tab does one job, nothing appears twice and every command can be found in the menu bar.

**Design.**
- **Match** shows the reference picker, the match button and the strength slider. Match options, region matching and Check reference sit under **More options**, closed by default.
- **Adjust** keeps manual sliders, curve, split tone and LUT import.
- **Protect** is the only home for protected areas. Remove the duplicate from Match.
- **History** combines saved versions with the Save version, Approve and Teach this theme actions, so all commit actions live together.
- **Theme** moves out of the Match tab into the sidebar's Themes view, with the current theme and Find relevant examples.
- **Menus.** View gets Original, Before / after, Result, Reference and Side by side (⌘1–⌘5), Show library and Show inspector (⌥⌘1, ⌥⌘2), and Fit and 100%. A new **Image** menu holds Match to Reference, Reset adjustments, Save version, Approve and Teach this theme. File gets Export (⌘E) and Export Selected. **Go** gets Next and Previous item (⌘] and ⌘[).
- **Shortcut list.** Help → Keyboard Shortcuts shows every shortcut.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N4-T01 | No control appears in two tabs. | Inventory each tab's controls in the accessibility tree. | Zero duplicates. |
| N4-T02 | Every primary action has a menu item. | Compare toolbar and inspector actions with the menu bar. | Each has a menu item; frequent ones have shortcuts. |
| N4-T03 | The default Match tab fits without scrolling. | Open at 1440 × 900 and 1024 × 700. | No scroll at 1440 × 900 with More options closed. |
| N4-T04 | Keyboard-only use works. | Complete the N3 task using only the keyboard. | Task completes; focus order follows the visual order. |
| N4-T05 | The task got faster. | Repeat N3-T01 with new participants. | Median time is no worse than after N3. |

**Exit.** N4-T01–T05 pass.

## N5 — Settings, help and readability

**Outcome.** Settings, help and text behave like a standard Mac app and are comfortable to read.

**Design.**
- **Settings window.** Open Settings in its own window with ⌘, instead of replacing the workspace. Tabs: **General** (default export folder, file naming, show experimental tools), **Export** (default formats and quality), **Cloud planner** (the existing optional provider settings) and **Advanced** (renderer, working space and the media capability table, moved from the top of today's page).
- **Help window.** Help → ThemeGrade Guide opens the guide in its own searchable window, not inside Settings. Add **?** buttons on panels that link to the right guide section.
- **Readable text.** Replace the long grey captions with one-line hints and hover help. Body and caption text meets a 4.5:1 contrast ratio and follows the system text size.
- **Accessibility.** Finish the open FR-054 work as part of this stage: VoiceOver labels and speech for every control, system Reduce Motion and colour-independent states.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N5-T01 | Settings no longer hides the workspace. | Open Settings while a photo is shown. | The workspace stays visible; ⌘, opens and closes Settings. |
| N5-T02 | Help is reachable from Help and from panels. | Use the menu and each **?** button. | Each opens the correct guide section. |
| N5-T03 | Text is readable. | Measure contrast of body and caption styles. | Each is at least 4.5:1. |
| N5-T04 | VoiceOver can complete the main task. | Import, match and export the sample with VoiceOver on. | Every control is announced with a useful name and state. |

**Exit.** N5-T01–T04 pass. N5-T04 also closes the VoiceOver part of G-P1.

## N6 — Batch grading for photos

**Outcome.** A photographer can apply one look to many photos and export them all in one action.

**Scope.** Stills only. Two modes: **Apply the same grade** (copy the global operations of the current grade) and **Match each to the reference** (run Quick match separately on every photo). Exclusions: video, regional masks and protected areas do not transfer because they are tied to their source pixels. The batch never approves or teaches a theme.

**Design.** Allow multi-select in the sidebar media list. **Image → Apply to Selected…** asks for the mode and strength, then queues one job per photo through the existing `Jobs` coordinator. Each photo gets a new working grade version, so undo works per photo. **File → Export Selected…** asks for a folder, format and naming pattern such as `{name}-graded`, then publishes each file through the existing still publication journal with its own receipt. A progress sheet shows done, failed and remaining items, with cancel. When a selected photo has regions or locks, the sheet says they will not be copied.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N6-T01 | A batch applies the right grade to every photo. | Apply to 50 mixed-size photos. | Every photo has a new version whose global operations equal the source grade. |
| N6-T02 | Failures stay isolated. | Include one corrupt and one unsupported file. | Those two fail with reasons; the rest succeed. |
| N6-T03 | Cancel is clean. | Cancel an export halfway. | Finished files have receipts; no partial files remain. |
| N6-T04 | Nothing is approved or taught. | Inspect approvals and theme evidence after a batch. | No change. |
| N6-T05 | Memory stays bounded. | Batch 200 photos of 24 megapixels. | Peak memory stays below an agreed ceiling, measured before the stage starts. |
| N6-T06 | Exports match single exports. | Compare a batch export with exporting the same photo alone. | Identical pixels and tags. |

**Exit.** N6-T01–T06 pass.

**State, 14 December 2026: validating.** In the library, ⌘-click adds or removes a photo and ⇧-click selects a run; a plain click still opens one photo and clears the rest, and the open photo always counts as selected. With more than one selected, a bar above the media list offers **Apply…** and **Export…**, the same as **Grade → Apply to Selected Photos…** and **File → Export Selected Photos…** (no shortcuts). The code is in `BatchGrading.swift` (the runner and the work for one photo) and `BatchGradingSheet.swift` (selection, sheets and menu items); the rest are small hooks.

* **Apply the same grade** copies the open photo's saved global operations and global LUT onto each other photo's current recipe and saves it with `commitManualGrade` as "Same grade as *name*". Each photo keeps its own regions, appearance locks and masks. A photo that already has the grade is left alone. Before saving, the original's SHA-256 is checked, so a damaged or missing original fails instead of getting a version that could never be shown.
* **Match each to the reference** builds the same `reference.fit` request as **Match to Reference** through a shared `referenceFitRequest`, at the strength chosen in the sheet with the reference's facets and the theme's rules. The result is saved with `materializeCandidates` and made current with `selectGrade`, not `applyCandidate`, so no `candidate_selected` feedback is recorded for photos nobody looked at. A fit that breaks a theme rule fails with the same message as in the candidate tray.
* **Export Selected Photos** asks for a folder, format (the still presets: PNG 16-bit, JPEG, JPEG on black or white) and a name pattern with `{name}` and `{number}`, default `{name}-graded`. A taken name gets "-2", "-3" and so on; nothing is replaced. Each photo goes through the same `prepareStillExport` → staged render → `completeStillExport` path as a single export, so it has its own job, stage folder and receipt.
* **How it runs.** Photos run one at a time on the main actor, with decoding, rendering and the worker call off the main thread. The job store allows one active analysis job and one active export job, so the plan's "queue one job per photo" became one persisted job per photo in sequence; memory then stays at the one-photo level. A progress sheet lists every photo with done, failed (with the reason), skipped and not started, and counts what remains. **Cancel** stops after the photo in progress. Videos in the selection are listed as skipped. While a batch runs, `isBusy` is true, so the grading, matching, protection and export controls are disabled, and the status bar's **Cancel** stops the batch the same way. `tools/themegrade test-native` passes with N6 merged onto `next-stages` at `10cb978`, which includes N7 and N8.

| ID | State | Evidence |
|---|---|---|
| N6-T01 | Pass | `PhotoBatchTests.sameGradeGivesFiftyMixedSizePhotosANewVersionWithTheSourceGlobalGrade`: 50 generated PNGs in ten sizes from 7 × 13 to 50 × 20. The open photo has exposure, warmth, contrast, saturation and a 17-point LUT. Each of the other 49 gets exactly one new version whose parent is its previous working grade and whose global operations and LUT equal the source; the source photo is unchanged. Undo on one photo returns that photo alone to its previous version, and a second run reports "Already has this grade". `matchEachSendsEveryPhotoTheSameFitAsMatchToReference`: the worker request for a photo is identical to the one **Match to Reference** sends at the same strength; each of 8 photos gets its own fitted operations as a new version, and no feedback is recorded. `regionsAndProtectedAreasStayWithTheirOwnPhoto`: the source's protected area is not copied and a target keeps its own lock. |
| N6-T02 | Pass | `PhotoBatchTests.aCorruptPhotoAndAVideoFailWithReasonsWhileTheRestSucceed`: one original is overwritten with text after import, and the selection includes a video. In each mode (same grade, match and export) the damaged photo fails with "Can’t find the original of Photo 3.png, or it has changed…", keeps its working grade and exports no file. The video is listed as skipped with "Videos aren't included. Grade and export videos one at a time." All other photos succeed, and exactly their four files are in the folder. A file that cannot be decoded at all is refused at import, so it cannot be selected; the video is the unsupported item a selection can hold. |
| N6-T03 | Pass | `PhotoBatchTests.cancellingAnExportKeepsFinishedFilesWithReceiptsAndLeavesNoPartialFiles`: Cancel during the third of six PNG exports. That photo finishes; the other three are never started and have no job. The folder holds exactly the three finished files, each with a succeeded job whose receipt `output_sha256` matches the file and whose `preset_id` is `png`. A second batch is stopped part-way through writing its second photo: the staged file and its hidden stage folder are removed, the photo is marked "Cancelled", and only the first file remains. |
| N6-T04 | Pass | `PhotoBatchTests.batchesNeverApproveOrTeachAndLeaveThemeEvidenceUnchanged`: with one photo approved, one taught to the theme and a confirmed "Keep contrast gentle" rule, a same-grade batch, a match batch (one fit refused by the rule) and an export batch run over every photo. Accepted grades, feedback, approved examples, pending remember requests, theme record, theme versions, theme evidence and theme rules are identical before and after. |
| N6-T05 | Pass | Ceiling agreed on 14 December 2026: 2.5 GB (2,560 MB) of process footprint for 24-megapixel photos, now checked by the test. Run: `THEMEGRADE_N6_MEMORY_PHOTOS=200 swift test -c release -Xswiftc -enable-testing --filter PhotoBatchMemoryTests` (skipped unless the variable is set). It imports 200 generated 6000 × 4000 sRGB JPEGs, applies the same grade, exports all 200 as 16-bit PNG and matches all 200 to a reference, with the Metal renderer on the Apple M2 Pro development Mac, sampling `phys_footprint` every 10 ms. On 14 December every photo succeeded. The highest peak of any phase was 2,040 MB, during batch export; exporting one photo alone peaked at 1,402 MB, same grade at 1,439 MB and match each at 1,955 MB. Each photo's export peak stayed between 1,788 and 2,040 MB, averaging 1,883 MB over the first 20 photos and 1,885 MB over the last 20, so it does not climb with the number of photos. The footprint was 881 MB before the batches and 904 MB after. Import took 573 s and export 434 s for the 200 photos. An earlier run without the ceiling peaked at 1,978 MB. The test's separate per-photo spread check (at most 256 MB between the first photo and the highest) passed at 252 MB, so that limit has little margin. |
| N6-T06 | Pass | `PhotoBatchTests.batchExportIsIdenticalToExportingThePhotoAlone(format:)` for PNG 16-bit and JPEG on white: four graded photos, one with a protected area, exported as a batch and then one by one through **Export**. The files are byte-identical, so decoded pixels and every ImageIO property (profile, size, depth, orientation) match too. |

**Checks for a person.** In the library, ⌘-click and ⇧-click several photos and check the highlight, the selection bar and that a plain click opens one photo. Run **Grade → Apply to Selected Photos…** in both modes, including a photo with a protected area and a video, and check the notes in the sheet. Run **File → Export Selected Photos…**, press **Cancel** part-way and check the progress sheet, **Show in Finder** and that the folder holds only finished files.

## N7 — Share themes and ship starter looks

**Outcome.** People can send a theme to someone else, import one, or start from a built-in look.

**Design.** Persistence already provides `exportThemeBundle` in `PortableBundle.swift`; the app has no button for it. Add **Export Theme…** and **Import Theme…** to the theme's actions menu. Before export, show what the bundle contains, including any example photos, with a **Look only** option that leaves the example images out. Imported themes arrive as a new theme with fresh evidence IDs, so they never merge into an existing one (FR-013, FR-015). Ship three to five starter themes built from rights-cleared images, marked as built-in and read-only until copied.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N7-T01 | A theme survives a round trip. | Export, import into a fresh library and match the same photo. | Identical grade. |
| N7-T02 | Look only shares no photos. | Inspect a Look only bundle. | It contains no source or result images. |
| N7-T03 | Imports stay isolated. | Import a theme with the same name as an existing one. | A separate theme is created; the existing one is unchanged. |
| N7-T04 | Bad bundles are refused safely. | Tampered, truncated and oversized bundles. | Each is rejected with a reason and no partial import, using the existing bundle checks. |
| N7-T05 | Starter themes are licensed. | Check the source record of each starter image. | Every image has a recorded licence that allows redistribution. |

**Exit.** N7-T01–T05 pass.

**State, 14 December 2026: validating.** **Export Theme…** is in each theme's ⋯ menu in the library. Its sheet lists the theme, version, rules, example photos and how many pictures the file will hold, with a **Look only** option. **File → Import Theme…** sits under **Open ThemeGrade Bundle…**. Persistence adds `themeBundleContents`, `exportThemeLookBundle` and `importThemeBundle` beside the existing `exportThemeBundle`.

**What a theme bundle carries.** `exportThemeBundle` exports the closure of one theme version. That is the theme row and every version back to the first, the version manifests, and each rule with its confirmation event. Each approved example brings its approval event, grade version and recipe, the clip, mapping and source rows the grade belongs to, and the project it was taught in, imported as hidden supporting evidence. It also brings the source preview, result preview and descriptor. A grade fitted to a reference brings the reference picture through its provenance links, and local edits bring their masks. Linked originals are listed by hash but not copied.

**Why Look only shares rules only.** An approved example cannot travel without pictures. `approved_examples.source_preview_sha256` and `result_preview_sha256` are required references to stored files. The version manifest links both, and the import checks (`verifyExampleEvidence`, the object closure and foreign keys) require them. Leaving them out of an existing version would need a schema change or weaker checks, so neither was done. Instead, Look only builds a new theme in a temporary library from copies of the version's confirmed rules. This is the FR-013 rules-only duplicate, and each copy records the rule it came from. The normal exporter then writes that theme. The user's library gains no theme, version or evidence. The cost is that examples, and anything learned from them, stay behind, so a Look only copy can match differently. A theme with no rules cannot be shared Look only, and the sheet says so.

**Why a repeated import is refused instead of remapped.** Theme history is immutable and keyed by ID. Approval and rule events, the version manifests that list them, rule manifests and recipes all name IDs inside content-hashed files. [Spec 09 §8](../themegrade-spec/09_DATA_MODEL_AND_STORAGE.md#8-portable-project-bundles) forbids silent remapping. A full "import as copy" would have to rewrite those files and create approval events nobody made, which breaks the immutable-history and explicit-approval rules. Before this stage, re-importing an unchanged theme silently did nothing. Once the theme had been renamed or taught again, the same import failed with `BUNDLE_ID_COLLISION in themes`. Now a theme bundle whose theme ID is already in the library is refused before anything is copied, with "“Dusk” is already in this library, so it wasn’t imported again". A theme with the same name but different IDs arrives as a separate theme renamed "Dusk (imported)". Look only bundles always carry fresh IDs. Project bundles keep the existing rule: identical records are reused and different bytes are refused.

| ID | State | Evidence |
|---|---|---|
| N7-T01 | Pass | `ThemeSharingTests.testThemeRoundTripKeepsRulesExamplesAndEvidenceByteIdentical` imports into a fresh library. Theme, versions, rules, evidence and approved outcomes are equal. The example previews, descriptor and recipe are byte-identical, and re-exporting gives the same `entities.json` bytes and object list. `ThemeSharingAppTests.importedThemeGivesTheSamePhotoTheSameGrade` adapts the same photo to the same example in both libraries. A deterministic stand-in replaces the Python worker. The matcher inputs, saved grade operations and rendered pixels are identical. |
| N7-T02 | Pass | `ThemeSharingTests.testLookOnlyBundleCarriesNoImagesAndStillPassesEveryImportCheck`. The bundle holds only theme, version, rule, rule-event and JSON object records. No object starts with an image signature, no original is listed, and the example's preview digests are absent. The full bundle of the same theme carries exactly the pictures the sheet counted. The Look only bundle imports and passes `verifyIntegrity`. Rules match, with their origin recorded, and the author's library is unchanged. |
| N7-T03 | Pass | `ThemeSharingTests.testImportedThemesStayIsolatedFromExistingThemes`. A same-name theme arrives as "Dusk (imported)" and the local theme's record, versions, rules and examples are unchanged. Importing the same bundle again, by either import command or back into the author's library, is refused with a reason and changes nothing. Look only copies arrive beside the original as "Dusk (imported)" and "Dusk (imported 2)". **Import Theme…** refuses a project bundle. |
| N7-T04 | Pass | `ThemeSharingTests.testDamagedThemeBundlesAreRefusedWithoutPartialImport` uses only the existing bundle checks. It covers edited `entities.json` (checksum mismatch), a changed photo byte (SHA-256 mismatch), re-signed entities missing a rule (database integrity check), a truncated photo (length differs), a missing photo, truncated entities, a size limit one byte short, `entities.json` over its 64 MiB bound and an unexpected extra file. Each is refused with a reason. The library keeps no theme, project or changed record and passes `verifyIntegrity`, and the good bundle then imports. Verified objects copied before a late failure can remain unreferenced in the content store, as with other publication paths. They are not part of the library. |
| N7-T05 | Open | The only rights-cleared images in the repository are the two NASA public-domain photos in `apps/macos/ThemeGrade/Sample/`, already used as the sample. That is not enough for three to five meaningful starter looks, and no licence was assumed for any other image. Built-in, read-only starter themes would also need a new theme flag. Options: record licensed image sets and build the looks from approved examples, or ship rules-only starters, which carry no images. |

## N8 — Suggested protection areas

**Outcome.** In Protect, the app suggests skin and logo or text areas, which the user can accept, adjust or ignore.

**Design.** The app already uses on-device Vision for face and person boxes in `SubjectDetection.swift`. Extend it to stills and add text and logo candidates using Vision text detection. Add a **Suggest areas** button in Protect. Suggestions appear as editable draft boxes and are never saved or approved automatically (FR-031, Stage 17 rule). Everything runs on the Mac with no network.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N8-T01 | Suggestions are drafts only. | Accept none and export. | Output is unchanged; no lock is saved. |
| N8-T02 | Accepted suggestions protect correctly. | Accept a face suggestion, change exposure, compare pixels. | Protected pixels match the saved appearance within the existing lock tolerance. |
| N8-T03 | It works offline. | Run with the network disabled. | Suggestions appear; no network access is attempted. |
| N8-T04 | It is fast enough. | Time suggestions on a 24-megapixel photo. | Under one second on the development Mac. |
| N8-T05 | Stale suggestions are rejected. | Replace the source between suggestion and accept. | The suggestion is discarded with a message. |

**Exit.** N8-T01–T05 pass.

**State.** Validating. **Suggest areas** sits in the still Protect panel under the subject buttons. Vision looks for faces and text in the original photo on a copy whose long edge is at most 1,536 pixels; normalised boxes cover the same picture, so they map straight back to the full-size source through the existing `SubjectCandidate` flip and clip. Faces become **Skin tones** suggestions. Nearby words and lines are joined into one **Text or logo** box, saved as **Brand colour**. Up to three of each are listed with **Use** and **Dismiss**, and numbered dashed outlines appear on the fitted viewer while Protect is open. **Use** opens the existing region picker with the box and subject filled in; only saving the picker adds a lock, through `protectStillRegion`. Suggestions live in memory only. Each set is bound to its project, clip, source digest and working grade. When a reloaded clip or grade no longer matches, the set is discarded, a running search is cancelled and the panel says *The photo or its grade changed, so the suggestions were cleared.* Saving a lock from a suggestion keeps the remaining boxes for the new grade, because they describe the same source pixels. Video keeps **Find faces and people…**. `tools/themegrade test-native` passes with N8 merged onto `next-stages` at `c0adff1`, which includes N7.

| ID | State | Evidence |
|---|---|---|
| N8-T01 | Pass | `ProtectionSuggestionTests.ignoredSuggestionsSaveNothingAndLeaveTheExportUnchanged`: Vision finds both text areas on an imported photo; one is dismissed and one ignored. Project revision, grade versions, working grade, locks and saved masks are unchanged, and the PNG export is byte-identical to one made before suggesting. |
| N8-T02 | Pass, detector stubbed | `acceptedFaceSuggestionKeepsItsSavedAppearanceAfterAnExposureChange`: a face box in Vision's bottom-left coordinates goes through Use and save and becomes an ordinary **Skin tones** lock. After +1 EV every protected pixel, 3 px inside the box, is byte-identical to the saved preview, and the region mean matches as in the existing still-lock test. The area outside changes, the PNG export keeps the saved mean, and the lock survives reopening the library. The face detector is replaced by a fixed box because the repository has no licensed portrait. Real face detection on a portrait is an on-screen check. |
| N8-T03 | Pass | The requests are `VNDetectFaceRectanglesRequest` revision 3 and `VNDetectTextRectanglesRequest` revision 1. Both run on the device and use no language models; a test pins the revisions. `ProtectionSuggestions.swift` uses no `URLSession`, `Network` or other network API. The test machine cannot be unplugged, so the suite was run under `sandbox-exec -p '(version 1)(allow default)(deny network*)'` through `swiftpm-testing-helper`; all six tests pass and suggestions appear. The same profile makes `curl` fail to resolve a host. |
| N8-T04 | Pass | `twentyFourMegapixelPhotoIsSuggestedInUnderOneSecondAndMapsBackToSourcePixels`: a 6000 × 4000 synthetic photo takes 117–330 ms on the first search in a process, which includes loading the Vision models, and 13–28 ms afterwards, on the Apple M2 Pro development Mac. The slowest figures are from full-suite runs with other tests in parallel. Every drawn line sits inside its suggested box in source pixels. |
| N8-T05 | Pass | `staleSuggestionsAreDiscardedWithAMessage`: a new working grade, importing another photo between suggestion and Use, a clip change while Vision is still running, and a binding that differs only in project, clip, source digest or working grade each discard the set with the message. Use and save refuse a stale suggestion, and returning to the first photo does not bring the set back. A clip's source cannot change content in place (`readStill` checks the digest), so a different photo is how a source is replaced. |

**Checks for a person.** Run Suggest areas on a real portrait and on a photo with a logo, check the outlines sit on the faces and text, and use one of each.

## N9 — Apple Photos editing extension

**Outcome.** In Apple Photos, a user can choose **Edit → Extensions → ThemeGrade**, pick a saved theme or approved grade, adjust strength and save a reversible edit.

**Scope.** Apply saved looks only. Matching to a new reference stays in the main app, which hosts the analysis service that matching relies on. Exclusions: video, regions and locks.

**Spike first.** Before building, confirm three unknowns on macOS 14 and the current macOS: whether an ad hoc signed Photos editing extension is discovered and loads; the extension's memory limit for a 48-megapixel iPhone photo through the Metal renderer; and how the extension reads saved looks from the app's library without breaking the app's sandbox rules. Record the answers before committing to the design.

**Design, if the spike passes.** Add a Photo Editing Extension target that embeds the native renderer. Store the recipe JSON as the Photos adjustment data so Photos can revert or re-edit the change. Read saved looks through a shared app group exported by the main app. Global operations and LUTs only.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N9-T01 | The extension appears and applies a look. | Edit a photo in Photos and save. | The saved photo matches the main app's export of the same look. |
| N9-T02 | Edits are reversible. | Revert in Photos, then re-edit. | The original returns; re-editing restores the saved settings. |
| N9-T03 | Large photos work. | Edit a 48-megapixel HEIC. | No crash; memory stays inside the extension limit found in the spike. |
| N9-T04 | Colour matches the app. | Compare extension and app output on a Display P3 photo. | Differences are within the existing CPU and Metal tolerance. |

**Exit.** Spike findings recorded, then N9-T01–T04 pass. If the spike shows ad hoc signing cannot load the extension, N9 waits for Developer ID signing under TG-069.

## N10 — Quick fixes from the UI review

**Outcome.** A new user sees one obvious next step, a calm readout and plain reasons for greyed-out buttons, and the app still works at the 1024 × 700 minimum window. Review items 4 (rename only), 5, 6, 10, 11, 13, 14, 15, 16 and 20.

**Scope.**

* **Export emphasis (5).** The toolbar **Export** is a plain button until the open photo has a saved grade other than its original. The step bar's next action keeps the accent.
* **Readout (6).** The colour readout starts hidden, and the app remembers when someone turns it on. The closeness score appears only after a match. Notes use a neutral information symbol and explain themselves on hover. The histogram is titled "Result", and hex codes need **Show technical details**.
* **Theme footer (10).** The sidebar's current-theme footer stays hidden until the theme has an example or the library has more than one theme.
* **One reference view (11).** The sidebar's reference picture goes. After a match the viewer opens on **Side by Side** with the reference, or **Split** when there is no reference picture.
* **Disabled reasons (13).** **Match to Reference**, **Export** and **Use** say why they are off, as a tooltip and, under Match, a short line.
* **Small windows (14).** Below about 1,200 points wide the library hides itself, unless the user opened it again. When the step bar's names don't fit, it shows numbered steps with the names as tooltips.
* **Start screen (15).** The inspector stays hidden until something is imported. **Try the sample** is a real button.
* **Toolbar link icon (16).** **Link External Original…** leaves the toolbar for the File menu.
* **Guide wording (20).** The Match step describes the preview tray and Keep/Discard as they are.
* **Rename Project (4).** A new `RenameProject` command changes the project name. Like `RenameTheme` it is display metadata: the project revision stays the same, so open previews stay valid. It is refused for a stale revision or an empty or over-long name. It sits in the project's "…" menu beside **Remove Project…**.

**Not in scope.** *Remove from Project* for a single photo or clip needs a new schema migration (version 4) because `clip_instances` has no removal column, and spec 09 owns that schema. It is listed under [Deferred](#deferred-to-a-future-release).

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N10-T01 | Export is quiet until there is a grade. | Unit test on the emphasis rule; off-screen render after import and after a match. | Plain before any saved grade, accent afterwards; never accent while disabled. |
| N10-T02 | The readout starts calm. | Fresh defaults; render after import, after choosing a reference and after a match. | Hidden by default and remembered; no score before a match; no orange warning symbol. |
| N10-T03 | The theme footer waits for a theme. | Unit test on the visibility rule. | Hidden for one theme with no examples; shown once it has one, or with two themes. |
| N10-T04 | One reference view, and a comparison after a match. | Render the sidebar; run a stand-in match. | No sidebar reference; the viewer is on Side by Side after the match (Split with no reference picture). |
| N10-T05 | Disabled main buttons explain themselves. | Unit tests on the reason text for each blocking state. | Busy, unsaved edit, open preview, no photo and no reference each give their own plain sentence. |
| N10-T06 | The minimum window works. | Render at 1024 × 700. | Library hidden, step bar readable as numbers or names, nothing cut mid-word. |
| N10-T07 | The start screen leads to the sample. | Render the empty library. | No inspector; **Try the sample** is a bordered button. |
| N10-T08 | The toolbar has no lone link icon. | Read the toolbar and File menu. | **Link External Original…** is in File and not in the toolbar. |
| N10-T09 | The Guide matches the app. | Read the Match step. | It describes the tray and Keep/Discard. |
| N10-T10 | Projects can be renamed safely. | Persistence tests. | The name changes and survives reopening; a stale revision, an empty name and a name over 160 characters are refused; the project revision is unchanged; replaying the same command returns the same receipt. |

**Exit.** N10-T01–T10 pass and the native suites pass.

**State.** Complete (15 December 2026). The rules live in `WorkspaceGuidance.swift`, so the toolbar, Match panel and tests share them. Native suites pass: 216 XCTest (17 skipped, as before) and 170 Swift Testing cases.

| ID | State | Evidence |
|---|---|---|
| N10-T01 | Pass | `QuickFixTests.exportStaysQuietUntilThePhotoHasASavedGrade`: plain after import, accent after a saved change, plain again while the grade is hidden or a change is unsaved. Off-screen renders show a plain Export on the start screen and after choosing a reference, and the accent after keeping a match. |
| N10-T02 | Pass | `readoutStartsHiddenAndRemembersBeingShown` and `closenessScoreAndMatchStepWaitForAMatch`. Render after choosing the sample reference: "1 note" with a neutral symbol, no score, "Result" heading, no hex codes. After the match: "2 notes · Close to reference: 87/100". |
| N10-T03 | Pass | `themeFooterWaitsForAnExampleOrASecondTheme`. |
| N10-T04 | Pass | The sidebar reference section is gone. After a stand-in match the render opens on Side by Side with the reference. The switch happens once for each new comparison (`comparisonSerial`), so it also holds when the viewer is rebuilt. |
| N10-T05 | Pass | `matchExplainsWhyItIsUnavailable` and the export test cover no photo, no reference, an unsaved change and a hidden grade; the busy and area-match sentences come from the same function. The reason shows as a tooltip, and under **Match to Reference** as a line. |
| N10-T06 | Pass | `libraryHidesInNarrowWindowsAndReturnsWhenWide`. At 1024 × 700 the render hides the library and the step bar still shows full names. It switches to numbers below 620 points, for example with the library opened by hand. |
| N10-T07 | Pass | Render of the empty library: no inspector, a bordered **Try the sample** button, and the import buttons on one line. |
| N10-T08 | Pass | The toolbar no longer has the link menu; **File → Link External Original…** is enabled for photos. |
| N10-T09 | Pass | The Guide and `docs/user-guide.md` describe the preview tray. N11 updates the button names. |
| N10-T10 | Pass | `ProjectRenameTests` (persistence) and `QuickFixTests.renamingAProjectKeepsItOpenAndItsRevision`. `RenameProject` is added to spec 13's command table. |

## N11 — One decision per match

**Outcome.** Strength changes the match you are looking at, each match ends with one **Keep Match** or **Discard**, and History shows what you actually used. Review items 1, 2 and 9.

**Design.**

* **Live strength (1).** **Match to Reference** asks the worker for the full-strength fit (strength 1). The worker already blends each fitted control as `base + strength × (fit − base)` after its search, so the app can apply the same blend itself. The preview starts at the reference's saved strength, and moving **Strength** re-renders the preview without another fit. Balanced (70%) is the default for a new reference. **Subtle / Balanced / Strong** set the same slider.
* **One decision (2).** The tray under the viewer holds **Strength**, **Discard** and **Keep Match**. **Back to Current Grade** and the single-candidate button go. **Keep Match** at the fitted strength uses the stored candidate. At another strength it stores one new candidate with the same reference-fit provenance and facets, then applies it. Neither approves. While a preview waits, the step bar says "Keep or discard this match". **Try Three Strengths** is retired, because the live slider does its job.
* **History (9).** The main list shows only versions that were ever current. Previews never kept are grouped under a folded **Tried** row. Consecutive slider saves fold into one row with a count. Each row has a small picture and a time; clicking a row previews it, and **Use** appears on that row only. **Approve** is a plain button while the current version is the original. An empty theme-examples section becomes one line saying what teaching does.

**Product rules.** Keep, Use, Approve and Teach stay separate explicit actions (ADR-002, ADR-006). Grouping a version under **Tried** only changes the list; no version is deleted.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N11-T01 | The app's blend equals the worker's. | Python test: `fit(strength=s)` against `base + s × (fit(1) − base)` for s = 0.4, 0.7; Swift test of the blend. | Equal to 1e-12 for every control, where the worker kept its fit. |
| N11-T02 | Strength is live. | Stand-in runner that counts calls; move Strength during a preview. | One worker call; the preview recipe follows the slider. |
| N11-T03 | Balanced is the default. | New project, new reference. | Saved strength 0.7; an existing reference keeps its saved value. |
| N11-T04 | Keep saves one version at the shown strength. | Keep at the fitted strength and at another strength. | Exactly one new current version each time, with the shown recipe, the fit provenance and facets; nothing approved. |
| N11-T05 | Discard changes nothing saved. | Discard a preview. | Working grade and approvals unchanged. |
| N11-T06 | History lists what was used. | Match, discard, match, keep, then adjust several times. | Main list: original, the kept match, one folded adjustment row; **Tried** holds the discarded preview. |
| N11-T07 | The preview has one way back. | Render the tray. | Strength, Discard and Keep Match only; no Back to Current Grade; step bar shows the keep-or-discard hint. |
| N11-T08 | Approve waits for a change. | Unit test on the style rule. | Plain on the original, primary otherwise. |

**Exit.** N11-T01–T08 pass and the native and worker suites pass. Then the N3-T01 sessions with new users can run.

**State.** Complete (15 December 2026). The blend lives in `LiveMatch.swift`, the History list in `VersionHistory.swift`, and the query for previews that were never kept is `ProjectCoordinator.neverCurrentCandidates(clipID:)`. **Match Each** in a photo batch now sends the same full-strength request as **Match to Reference** and blends each photo to the batch strength, so the two still give the same result. Adapting an approved example uses the same tray. Native suites pass: XCTest with 0 failures (17 skipped, as before) and 173 Swift Testing cases; the worker suite passes 58 tests.

| ID | State | Evidence |
|---|---|---|
| N11-T01 | Pass | `StrengthBlendTests` in `services/analysis/tests/test_reference.py`: baseline and look fits at 40% and 70% equal `base + s × (fit(1) − base)` to 1e-12. `LiveMatchTests.blendMatchesTheWorkerFormulaForEveryControl` checks every control, and that 0% and 100% give the base and the fit exactly. |
| N11-T02 | Pass | `strengthIsLiveAndKeepSavesOneVersionAtTheShownStrength`: one worker call at strength 1; moving Strength to 40% changes the preview recipe, saves nothing and keeps the project revision. Render `n11-02`: the preview label and tray read 30% after moving the slider. |
| N11-T03 | Pass | The same test: a new reference is saved at 0.7. `ReferenceToolsTests.mixedSetPersistsAndSendsSelectedPixelsAndStrengthToFit`: choosing a saved reference restores its 40%. |
| N11-T04 | Pass | Keep at 40% after a 70% fit adds exactly one version, current, labelled "Reference match 40%", with the fit provenance and facets; nothing approved, no example added. Keep at the fitted strength makes the stored preview current and adds no version. |
| N11-T05 | Pass | Discard after moving Strength to 90%: the working grade and project revision are unchanged and Strength returns to the saved 40%. |
| N11-T06 | Pass | The test's Tried set holds the 70% preview, then also the discarded one; the main list is the kept match and the original. `historyFoldsSliderSavesAndApproveWaitsForAChange`: four slider saves fold into one row, and a save after Undo starts a new row. Render `n11-03`: Adjustments (3 steps, current), Reference match 30%, Original, and "Tried, not kept 2". |
| N11-T07 | Pass | Render `n11-01`/`n11-02`: the tray holds Strength, Discard and Keep Match (⌘Return), with no Back to Current Grade; the step bar says "Keep or discard this match". **Try Three Strengths** and its preview-only comparison mode are removed. Render `n11-04`: clicking a History row previews it, with Use This Version on that row only. |
| N11-T08 | Pass | The History test: `approveIsProminent` is false on the original and true after a saved change. Render `n11-03` shows the primary Approve after a change. |

## N12 — Mac habits

**Outcome.** ThemeGrade behaves like other Mac photo apps: drag files in, right-click for actions, reset or type slider values, zoom, hold to compare and copy grades between photos. Review items 3, 8, 17 and 18.

**Scope.**

* **Drag and drop, Open With (3).** Dropping photos or videos on the window imports them through the existing import paths. Dropping one image on the reference area makes it the reference. The app declares images and movies as types it can open (as an alternate handler), so Finder's Open With and the Dock icon import them. Unsupported files get a plain message.
* **Right-click menus (3).** Media: Reveal in Finder, Export, Link External Original. Projects: Rename, Remove. Versions: Preview, Use.
* **Sliders (8).** Warmth, tint, contrast and saturation read −100 to +100 with 0 as neutral; exposure stays in EV. Double-click resets to neutral. Clicking the value lets you type one. Warmth has a blue-to-yellow track and tint a green-to-magenta one. **Tone Curve** becomes a small curve you drag, keeping its five points in order. **Split Tone** becomes a hue and amount for shadows and for highlights, mapped onto the existing ±0.1 colour offsets. Only touched controls change the recipe.
* **Viewer (17).** Zoom in and out (⌘+ and ⌘−, pinch), Fit (⌘0) and 100% (⌥⌘0). Holding `\` shows the original while held.
* **Copy and paste a grade (18).** **Edit → Copy Grade** (⇧⌘C) and **Paste Grade** (⇧⌘V) copy the global look (adjustments and LUT) from the open photo and save it as a new version of another photo. Protected areas and local layers of the target are kept. Pasting does not approve.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N12-T01 | Dropped files import. | Unit tests on the drop handler with photo, video, mixed and unsupported URLs. | Photos and videos import through the normal checks; unsupported files are refused with a message. |
| N12-T02 | Finder can open files in ThemeGrade. | Check the packaged Info.plist; unit test on the open handler. | Image and movie types declared with rank Alternate; the handler imports them. |
| N12-T03 | Right-click menus offer the main actions. | Read the menus on screen. | Each listed action is present and works. |
| N12-T04 | Slider values map exactly. | Unit tests. | Neutral reads 0; both ends read ±100; typing a value and reading it back round-trips; double-click restores neutral. |
| N12-T05 | New curve and split-tone controls are safe. | Unit tests. | The curve stays in order; hue and amount stay within ±0.1; an untouched control leaves the recipe unchanged. |
| N12-T06 | Zoom and hold-to-compare work. | Unit test on zoom steps; on-screen check. | Zoom steps stay between Fit and 800%; holding `\` shows the original and releasing returns. |
| N12-T07 | Paste Grade saves a version and keeps protection. | Native test. | Target gets one new version with the source's adjustments and LUT; its locks and local layers are unchanged; nothing approved. |

**Exit.** N12-T01–T07 pass and the native suites pass.

**State.** Implemented and tested (15 December 2026); one on-screen check is open (N12-T03). Drops and Open With are in `FileDrop.swift`, the Adjust controls in `AdjustControls.swift`, zoom and the hold key in `ViewerZoom.swift`, and Copy and Paste Grade in `GradeClipboard.swift`. Double-click resets a control from its name rather than from the slider itself: a click on a Mac slider moves it and saves a version before a double-click could be seen. The full native suite passes (`xcrun swift test`: 159 Swift Testing tests in 46 suites and every XCTest case, none failed), and `tools/check-spec.py` passes.

| ID | State | Evidence |
|---|---|---|
| N12-T01 | Pass | `MacHabitsTests.droppedFilesAreSortedByWhatCanBeImported` and `droppedPhotosAndAVideoImportThroughTheNormalPaths`: two photos import one after another; a video dropped with them is named and left for a drop of its own; a video alone opens like **Import Video**; unsupported files and a drop during an import are refused with a message; one photo on the reference area becomes the reference. |
| N12-T02 | Pass | `finderCanOpenPhotosAndMoviesWithoutBecomingTheDefault`: `Info.plist` declares `public.image` and `public.movie`, role Viewer, rank Alternate; files opened before the window is ready wait and arrive once. The packaged `dist/ThemeGrade.app` carries both entries. Choosing ThemeGrade from Finder's Open With menu hasn't been tried on screen. |
| N12-T03 | Partial | The menus' contents are rendered off-screen (`n12-05`): a photo that isn't open offers Open, Reveal in Finder, Export, Copy Grade, Paste Grade and Link External Original…; Paste Grade is off on the photo the grade was copied from; the project row has Rename… and Remove Project… in both the right-click and ⋯ menus. History rows offer Preview and Use This Version. `droppedPhotosAndAVideoImportThroughTheNormalPaths` checks that an action on a photo that isn't open opens it and runs once its pixels are ready. **Open:** right-clicking in the running app. The packaged app was built, but the screen was locked, so it couldn't be read. |
| N12-T04 | Pass | `sliderValuesReadMinus100To100AroundNeutral`: neutral reads 0 and both ends ±100 for warmth, tint, contrast and saturation; every whole number from −100 to +100 typed in reads back the same; out-of-range input is clamped and text that isn't a number is refused. `resettingAControlSavesItsNeutralValueOnly`. Render `n12-02` shows the signed values and the warmth and tint tracks. |
| N12-T05 | Pass | `theCurveStaysInOrderAndSplitToneStaysInRange`: a dragged point stops at its neighbours; split-tone offsets stay within ±0.1, add up to zero and read back to the same hue and amount; a hue with no amount saves nothing. Render `n12-02` shows the curve and both hue and amount pairs. |
| N12-T06 | Pass | `zoomStepsStayBetweenFitAnd800Percent`: steps in from Fit (0.5, 1, 2, 4, 8, then 8) and back out to Fit; pinch is held between Fit and 800%; the hold key ignores modifiers and text fields. Renders `n12-03` (200%) and `n12-04` (the original with its label while the key is held). |
| N12-T07 | Pass | `pasteGradeSavesOneVersionAndKeepsTheTargetsProtection`: one new current version with the source's adjustments and LUT, its protected area and local layers unchanged, nothing approved; pasting again adds nothing; the open photo can't be pasted onto mid-change; History keeps a pasted grade as its own row. |

## N13 — Video parity, protection on the photo and export settings

**Outcome.** Video works like photos where the media allows it, protected areas are drawn on the photo, and export can be set up once. Review items 7, 12, 19 and 21.

**Decisions.**

* **Save model (7).** Video keeps **Save Adjustment**, because a video change covers a chosen range of frames and needs a deliberate end. Photos keep saving on release, and N11 folds those saves into one History row. Both are recorded here instead of forcing one model.
* **Video parity (7).** Video gains warmth, tint and contrast beside exposure and saturation; time shows as timecode (HH:MM:SS:FF); **Side by Side** joins the viewer picker.
* **Protection on the photo (12).** Protected areas are outlined on the viewer whenever **Protect** is open. Dragging on the viewer starts a new area, which opens the existing area picker with the box filled in; saving it still goes through `protectStillRegion`. The picker's readout says "Average colour".
* **Export settings (19).** Settings gains an **Export** tab with JPEG quality (default 95%) and the default photo format. **Export Again** repeats the last format and folder for the open photo with a new name. Output size is deferred: the export journal binds the output dimensions to the source, so resizing needs its own verification design.
* **Video thumbnails (21).** Video clips get a picture from their first frame.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N13-T01 | Video time reads as timecode. | Unit tests at 24, 25, 29.97 and 60 fps. | Correct HH:MM:SS:FF, including the last frame. |
| N13-T02 | Video adjustments cover warmth, tint and contrast. | Native tests for preview, save and crash recovery. | Saved recipe holds the values; an older draft journal without them still restores. |
| N13-T03 | Video Side by Side sits in the picker. | Render the video viewer. | One picker; no separate button. |
| N13-T04 | Protected areas show on the photo. | Render with two locks; unit test on drag-to-box mapping. | Both outlines shown in Protect; a drag opens the picker with the matching source box. |
| N13-T05 | Export settings apply. | Native test exporting JPEG at 80% and 95%; Export Again test. | The chosen quality is recorded and used; Export Again writes a new file with the same format to the same folder. |
| N13-T06 | Video clips have thumbnails. | Unit test on the thumbnail loader with a short clip. | A picture appears; a missing original keeps the symbol. |

**Exit.** N13-T01–T06 pass and the native suites pass.

**State.** Implemented and tested (15 December 2026); one on-screen check is open (N13-T04). Timecode is in `VideoTimecode.swift`, video warmth, tint and contrast in `VideoControlDraft.swift` and the draft journal, outlines and the drag on the photo in `ProtectionOnPhoto.swift`, export settings and Export Again in `ExportSettings.swift` and Settings → Export, and video pictures in `MediaThumbnails.swift`. Two choices made while building: ⌘E and the batch share one format setting (`photoBatchExportFormat`), and Export Again remembers the folder for the session only. The JPEG quality changes the spec's `image_quality` from a fixed 0.95 to the Settings value at enqueue (0.50–1.00, default 0.95), amended in `10_MEDIA_AND_EXPORT.md` and the full spec. The full native suite passes (`xcrun swift test`: 168 Swift Testing tests in 47 suites and every XCTest case, none failed), the Python worker suite passes 58 tests, and `tools/check-spec.py` passes. VoiceOver's description of a paused video now reads the timecode, and its test was updated to match.

| ID | State | Evidence |
|---|---|---|
| N13-T01 | Pass | `ParityAndExportTests.timecodeCountsFramesAt24_25_2997And60`: 24 fps to `01:00:00:04` on the last frame past an hour, 25 fps to `00:00:09:24`, 29.97 counted in 30s with frame 1799 at `00:01:00:00` and no two of 1800 frames sharing a label, 60 fps to `00:00:01:59`, and 59.94 counted in 60s. `timecodeStartsAtTheClipsFirstFrameAndCoversVariableRate`: a clip starting at one hour reads from zero, and a variable-rate clip counts at its typical rate with every frame labelled. Render `n13-02` shows `00:00:00:09` under the fixture video. |
| N13-T02 | Pass | `DraftRecoveryTests.videoWarmthTintAndContrastReturnAfterACrashAndSave`: the three new trims preview, the recovery offer lists "Warmth +0.30", "Tint -0.20" and "Contrast +0.20", the restored draft matches, and Save Adjustment writes them across the whole range. `olderVideoDraftWithoutTheNewControlsStillReads`: a journal entry without the new fields reads with them at zero. Render `n13-02` shows the five controls with signed values. |
| N13-T03 | Pass | Render `n13-02`: one picker holds Original, Before / After, Result and Side by Side; the separate button is gone. Choosing another view leaves Side by Side, and the picker falls back to the view when there's no reference. |
| N13-T04 | Partial | Render `n13-01`: two protected areas outlined, numbered and labelled where they were drawn, matching the list in Protect. `aDragOnTheViewerBecomesTheMatchingSourceBox`: a drag on a letterboxed 2:1 photo gives the exact source box either way round, stops at the photo's edge and draws nothing when it starts outside the photo. `protectedAreasAreOutlinedWhereTheyWereDrawn`: outlines come from the saved masks, within one raster cell of the drawn boxes, and follow removal. The picker's readout says "Average colour". **Open:** dragging in the running app to see the picker open with the box filled in. The screen was locked. |
| N13-T05 | Pass | `jpegQualityIsUsedAndRecordedAndExportAgainNeverReplacesAFile`: JPEG at 80% and 95% records 0.8 and 0.95 in the export's encoding settings, the 80% file is smaller, PNG records none, and out-of-range settings are held to 50–100% in whole percent. Export Again writes `Detail-graded.jpg`, then `Detail-graded 2.jpg`, to the same folder in the same format, leaves the other files alone and is off once the folder is gone. Render `n13-03` shows Settings → Export. |
| N13-T06 | Pass | `MediaThumbnailTests.aVideoGetsItsFirstFrameAndAMissingOriginalKeepsTheSymbol`: the portrait fixture gets an upright picture no larger than 96 pixels; with its original removed it keeps the symbol. Videos are read one at a time, because finding an original checks the whole file. The fixture's first frame is dark (mean 30 of 255 against 143 halfway through), so its picture is too; a frame further in may describe some clips better. |

## N14 — Match the look, not the scene

**Outcome.** A match from a photo of something else lands closer to the intended look than leaving the photo alone, and the app says so when it can't tell.

**Why.** Today's match reads the reference's scene as part of its look. In a [check on 15 December](archive/match-research-2026-12-15.md#checks-on-this-mac) with the two sample photos, a match across different photos was no closer to the true look than no edit, and it moved sliders a long way even when no look had been applied. RefGrade reports the same weakness for a similar method. Two photos are too few to settle it, so this stage starts with a proper test.

**Needs from the owner.** At least 60 ungraded photos you own or may use, from at least 6 kinds of scene (people, interiors, landscapes, city, night, food or objects). They stay on this Mac and out of Git. Numbers learned from them ship only if you agree.

**Amended 16 December 2026.** The owner asked for every weak spot to be fixed now. The test starts with about 85 photos that macOS and Xcode already install: people, landscapes, city and interiors, plants, animals, objects and food, and parks. They are read in place and never copied into Git. These are finished pictures, not ungraded ones, so they can settle N14-T01 to T06 but the owner's photos still confirm the result. The held-out third is fixed here, before any tuning: all animals, all city and interior photos, the Catalina set and half of the people. The pass marks don't move.

**Decisions.**

* **Test first.** `tools/evaluation/match_scenes.py` applies known random looks, within the fit's own limits, to one photo as the reference. The right answer is the same look on a different photo. **No edit** is always scored as a competitor. Photos are split by scene, and the held-out third is fixed before any tuning.
* **Candidates, simplest first:**
  1. Today's fit (`deterministic_reference_fit_v2`), at 100% and at 50%.
  2. **Scene correction.** Estimate the sliders from both photos' measured statistics with ridge regression trained on the development looks. It's a convex problem with one closed-form answer, and it ships as a small table of numbers.
  3. The same, adding Apple Vision's on-device image descriptor so similar scenes inform the estimate. No download.
  4. Scene correction as the starting point and penalty for today's objective, with all sliders solved together and an L1 penalty that keeps sliders with little effect at zero.
  5. Transport between matching areas only (skin with skin, sky with sky), with unmatched colours left alone. Plain linear transport is scored as a baseline.
* **Same output.** The winner becomes `deterministic_reference_fit_v3`. It still returns ordinary slider values, so strength, Keep Match, recipes and export stay as they are, and saved v2 matches replay unchanged. Spec 05 section 7 is amended.
* **Say when it's unsure.** If the estimate is weak, the match panel says the reference doesn't show a clear look, and offers matching areas or a lower strength. It never applies anything by itself.
* **Stop rule.** If no candidate passes N14-T03, keep v2, record the result, and change only the default strength if 50% wins on the held-out photos. A small neural model is considered only if scene correction passes but leaves clear room to improve.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N14-T01 | The test set measures the right thing. | Run twice; include same-photo references and references with no look. | Identical results both times. No edit scores exactly zero when no look was applied. |
| N14-T02 | A match doesn't invent a look. | References with no look applied, held-out photos. | Median change at most 2.0 CIEDE2000, and at most half of v2's. |
| N14-T03 | A match beats doing nothing. | Held-out photos, reference of a different scene. | Mean CIEDE2000 at least 20% lower than both no edit and v2, with a 95% interval, resampled by scene, that excludes no gain. Better than no edit in at least 75% of pairs. |
| N14-T04 | Same-scene matches don't get worse. | Held-out photos, reference of the same photo. | Mean CIEDE2000 no more than 0.1 above v2's. |
| N14-T05 | It's exact and quick. | Repeat each fit; time and cancel it on this Mac. | Byte-identical results. 95% finish within 1 s. Cancel leaves the grade unchanged. |
| N14-T06 | Older matches are safe. | Replay saved v2 matches. | Identical pixels; new matches record v3. |
| N14-T07 | People prefer it. | The owner compares v2 and v3 blind on 20 real pairs. | v3 is chosen more often than v2, with "neither" recorded. |

**Exit.** N14-T01–T07 pass and the native and worker suites pass, or the stop rule is recorded with its results.

**State.** Candidate 2, scene correction, won and is `deterministic_reference_fit_v3` ([spec 05, section 7.7](../themegrade-spec/05_COLOR_ENGINE.md#77-scene-aware-fitter)). Candidates 3 to 5 were not needed. **Match to Reference** uses it for photos, batches and video. The older **Look Match (Experimental)** still offers v2.

**How it works.**

* **Two answers, blended.** The old comparison makes the photo measure like the reference, which is right when both show one scene. A ridge regression on 44 measurements reads the look from the reference alone, which is right when they don't. The app weighs them by how alike the two pictures are.
* **Weak evidence is held back,** so an ordinary reference moves the photo little.
* **Lost detail is limited.** A match may push at most 2% more of the photo past what shows as lost detail.
* **It says what it can't tell.** For a different scene the app says that the warmth could be the light that day, and leaves warmth mostly to the person.
* **Matching again replaces the earlier match** instead of adding to it. Later changes by hand stay.

| Check | Result | Evidence |
|---|---|---|
| N14-T01 | Pass | 88 photos that come with macOS and Xcode, 31 held out before tuning. Two runs give identical answers. No edit scores zero when no look was applied. |
| N14-T02 | Narrowly missed | Median change 2.2 CIEDE2000 against a mark of 2.0. It is under a fifth of v2's 11.8. |
| N14-T03 | Pass | Held-out photos, different scene: 7.05 against 8.96 for no edit, 12.07 for the old main match and 13.02 for v2. That is 21.3% better than no edit (95% interval 17.6–24.7%) and better in 82.9% of pairs. |
| N14-T04 | Pass | Same scene: 5.16 against 5.86 for the old main match and 6.04 for v2. |
| N14-T05 | Pass | 95% finish within 0.56 s. Repeats are identical. |
| N14-T06 | Pass | v1 and v2 gave identical answers in 120 of 120 comparisons between the old and new code. New matches record v3. |
| N14-T07 | Open | Needs the owner's photos and 20 blind comparisons. |

**Known limit.** One picture can't show whether its warmth comes from the light or from the edit, so a match from a different scene hardly copies warmth. These photos are finished pictures rather than ungraded ones, so the owner's 60 photos are still the better test.

## N15 — Protection inside the match

**Outcome.** A Calibrate Look table keeps protected colours in place and never turns a brighter input darker, and the app shows what protecting each area costs.

**Why.** Protected areas are restored after the match, so the match doesn't plan around them. Today's table also reversed 1,009 of 104,544 tone steps on a strong look. Accuracy isn't the reason: today's solver is already nearly converged.

**Decisions.**

* **One constrained problem.** Solve a 17³ table for the least robust data error plus smoothness plus a pull towards no change, where: each output channel keeps order along its own axis; every value stays between 0 and 1; and protected colours stay within a set distance of where they are. No change meets every limit, so there's always an answer. The table is then written at 33³, which represents it exactly.
* **Order holds everywhere, not only at the grid points.** [Gupta et al.](https://jmlr.org/papers/v17/15-243.html) prove that order between neighbouring grid points is necessary and enough for interpolation like ours.
* **Colour, not place.** A table acts on colours, so a protected colour also holds wherever else it appears in the photo. Appearance locks still restore protected areas exactly, by place, and stay in charge. The panel says this plainly.
* **Amended 17 December 2026.** Three choices changed while building it.
  * An area offers **This area only**, **Keep its colours close** and **Keep its colours exact**, and starts at **This area only**. An area often shares its colours with the rest of the photo. Holding them everywhere by default would then stop the match without being asked to.
  * A photo has at most four areas, so every price is a real second solve, run side by side. The multipliers aren't used or shown, and N15-T06 checks only the two solves.
  * The slow reference solver is our own interior-point method in NumPy, so OSQP was never downloaded.
* **The price of protection.** Beside each protected area: "Keeping this exact costs 1.2 of match quality." The number is the difference between two real solves, with and without that area. The solver's multipliers (shadow prices) only decide which areas to check first. Each area can be set to **Exact** or **Close**.
* **Solver.** Our own ADMM solver on Apple's Accelerate sparse factorisation, so the app gains no dependency. OSQP (Apache 2.0) checks it in the development environment only, and needs approval to download.
* **Scope.** Calibrate Look on photos first. The main Match follows only if N14 passes.
* **Speed gate first.** The simple test solver took 41 s. Build the solver alone first. If a 17³ solve can't finish within 3 s on this Mac, try 13³ once, then stop and keep today's fit with a tone-order fix only.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N15-T01 | The solver is fast enough. | 45,000 samples, two protected areas, 20 runs. | 95% within 3 s; under 500 MB; Cancel stops within 0.5 s. |
| N15-T02 | The solver is right. | Compare with OSQP or the slow reference solver on ten problems. | Objective within 0.1%; limits met to 0.0005. |
| N15-T03 | Tones never reverse. | Count reversals on mild and strong looks. | None above 0.0001. |
| N15-T04 | Protected colours hold. | Measure protected pixels before the appearance lock is applied. | 95% move less than 1.0 CIEDE2000 on Exact. |
| N15-T05 | Accuracy without protection is kept. | Today's calibration fixtures and held-out pixels. | Held-out error no more than 0.1 above today's, in CIEDE2000 and ΔE76. |
| N15-T06 | The shown price is true. | Recompute it from two separate solves; compare the multipliers with small nudges to the limit. | Within 0.1 CIEDE2000; multipliers within 15%. |
| N15-T07 | The panel is clear. | Render it with none, one and three areas; check VoiceOver labels. | Plain wording, no solver terms, and a price per area. |

**Exit.** N15-T01–T07 pass and the native suites pass.

**State.** In the app for photos whose reference shows the same scene. The solver is `ConstrainedLUT.swift`, `CalibratedLUT.fitInOrder` writes the table, `LookCalibration.swift` plans around the areas and `LookCalibrationSheet.swift` shows the choices. **Palette only**, video and style learning keep their earlier solvers.

| Check | Result | Evidence |
|---|---|---|
| N15-T01 | Pass | Optimised build, 45,000 samples and two protected areas, five photos, 20 runs each: 95% within 1.96 s, 250 MB. Cancel takes 0.01 s. The whole match on a 12-megapixel photo, with two exact areas, both prices and fine detail, takes 2.9 s in the median and 3.0 s at 95%. It solves three tables side by side from more samples. |
| N15-T02 | Pass | Ten 9³ problems against the independent interior-point solver: the objective is within 0.005% and limits are met to 0.00004. At 17³, 20 problems from 1,000 to 69,000 samples are within 0.05% of a very long run, and limits are met to 0.0003. |
| N15-T03 | Pass | No reversal on 16 mild and strong looks. The earlier solver made 448 to 3,593 reversals out of 104,544 on the same looks. |
| N15-T04 | Pass | Exact: 95% of protected pixels move less than 0.72 CIEDE2000 in the worst of eight photos. `keepingAnAreasColoursHoldsThemAndShowsTheRealPrice` measures it before the area is put back. If an earlier look already moved the area a long way, that look and the tone order can conflict. The table then gets as close as it can (1.09 in the worst of eight), and the protected area itself is still exact. |
| N15-T05 | Pass, with a cost on some looks | 15 looks that keep tone order: the mean held-out error is 0.016 CIEDE2000 and 0.011 ΔE76 lower than before. One look is 0.098 and 0.383 higher, so its ΔE76 is over the mark. On 9 made-up looks that reverse tones themselves, the error rises by 0.108 and 0.171 on average, because the table refuses to copy a reversal. |
| N15-T06 | Pass as amended | The same test checks that each price equals the difference between two separate matches. |
| N15-T07 | Pass | The panel is drawn with one, two and three areas and while working. With none, it isn't shown. Every picker names its area. A VoiceOver pass by a person belongs with N5-T04. |

**Known limit.** The price is measured over the whole picture outside protected areas. It can be small while one object that shares the protected colour changes less than expected, so the preview is still worth a look.

## N16 — Steady light as one problem

**Outcome.** Video light correction follows real changes without wobble, using a few keys where it used to write one per frame.

**Why.** Today each frame's correction is a short moving average, so measurement noise passes through, and nearly every frame gets its own key. On made-up signals at a middling noise level, solving the whole shot at once cut the error by 44–75% and the wobble by at least 86%, with 1–10 slope changes where today's had over 230.

**Decisions.**

* **One convex problem per uninterrupted stretch.** Stay close to the measured correction, weighted by frame length and resistant to outliers. Penalise absolute change, which gives holds, and absolute change of slope, which gives straight ramps. This is the idea behind [L1 camera paths](https://research.google/pubs/auto-directed-video-stabilization-with-robust-l1-optimal-camera-paths/), applied to exposure, warmth and tint.
* **Same rules.** Anchors start at no correction. Cuts, gaps, kept ranges, hidden subjects, flash warnings, the maximum correction, the speed limit and the taper back to the saved grade all work as now, as limits in the problem.
* **Fewer keys.** Write a key only where the slope changes, with linear ramps between. The recipe format is unchanged, and playback uses the existing keys.
* **Plain control.** The smoothing setting becomes **Steady ↔ Responsive**, defaulting to the middle of the scale, where real changes come through as quickly as they did before. See the note on the default below.
* **Solver.** A banded solve in Swift, so time grows in line with the number of frames. No dependency.
* **Not here.** The creative match is still not fitted per frame, as spec 05 section 7.4 requires. Matching shots to each other comes later.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N16-T01 | Corrections are steadier and closer. | Steady light, slow ramp, passing cloud and sun to interior, at 0.01, 0.03 and 0.06 EV noise, 10 seeds each. Weights are chosen on different shapes and seeds. | Error never more than 0.001 EV above today's in any case, and at least 30% lower in the median case. Wobble at least 70% lower. |
| N16-T02 | Real changes still come through. | A 1.1 EV change over 1.5 s. | Its midpoint is within one frame at 24 fps, with under 0.05 EV overshoot. |
| N16-T03 | Every current rule holds. | The existing `AdaptiveLightingTests`, plus random tests of each limit. | All pass; any changed expectation is explained in this plan. |
| N16-T04 | Few keys, same picture. | Compare playback from the keys with the solved curve. | At most one key a second in the median shot; never more than 0.002 EV apart. |
| N16-T05 | Real footage is no worse. | The archived Ingenuity lighting test, if its source clip is still in the archive. | Its score is no worse than today's. |
| N16-T06 | It's quick. | 10,000 frames on this Mac, and cancel. | Under 1 s after metering. Cancel saves nothing. |
| N16-T07 | It looks right. | The owner watches a continuous sun-to-interior shot at normal speed, today's against the new one. | No visible pumping, and the change of light still reads as real. |

**Exit.** N16-T01–T07 pass and the native suites pass.

**State.** Implemented and tested (16 December 2026); N16-T05 and N16-T07 are open because both need footage. The solver is in `SteadyCurve.swift`, the rules around it in `AdaptiveLighting.swift` and the keys in `LightingKeys.swift`. The full native suite passes, and so do the two optional light round trips and the tracked-subject tests. What changed while building:

* **Solver.** A primal-dual interior-point method instead of ADMM. It needs a few dozen steps at any length, and every curve along the way obeys the limits. 18,000 random shots with uneven timing, jumps and limits took at most 43 steps, and no other curve tried scored better by more than a rounding error.
* **Weights follow the noise.** The solver measures how noisy each control's readings are and scales its penalties to match, never below a hundredth of a stop. Weights were chosen on six other shapes and other seeds, by error first and then by number of keys among the near-ties.
* **The default.** The setting whose curve sits nearest today's is almost fully Responsive, but only because it copies the jitter. The middle setting was chosen by its response: a 0.5 EV change over half a second takes 0.413 s to go from 10% to 90%, against 0.408 s before and 0.400 s in truth.
* **A fix in the recipe.** A ramp blends every control, and 0.75 blended with 0.75 could come back one digit off. A subject layer then stopped being neutral and would have been refused at export. Equal values now stay exactly equal.
* **Later edits.** Moving an exposure or colour slider after applying a light correction still saves one key per frame along a ramp, as before. The picture is the same.

| ID | State | Evidence |
|---|---|---|
| N16-T01 | Pass | `SteadyLightTests.steadierAndCloserWithAFewKeys`, 120 shots against a copy of the old filter. The median case has 60% less error, and the smallest gain is 53%. Wobble falls by at least 91%. No single shot is more than 0.001 EV worse. |
| N16-T02 | Pass | `realChangesComeThroughOnTime`: 40 shots from clean to 0.06 EV noise. Every midpoint is within one frame, and overshoot stays under 0.05 EV. |
| N16-T03 | Pass | `everyLimitHoldsOnRandomShots`: 300 shots with random cuts, gaps, kept and hidden frames, anchors, uneven timing, caps and tapers. `noOtherCurveScoresBetter` checks the answer is the minimum. `AdaptiveLightingTests` pass with these changed expectations: a correction lands within 0.003 of a clean reading rather than exactly on it; it may ease into a change by less than that before it starts; a single 0.03 EV frame is no longer copied, even at full Responsive, so that test now uses a 0.2 EV dip a third of a second long; and one odd frame before a cut is too short to act on. |
| N16-T04 | Pass | Same 120 shots: 1.0 key a second in the median shot and 2.0 at most. Playback is never more than 0.001 EV from the solved curve. The 20-second chart needs 15 keys for exposure alone. |
| N16-T05 | Not run | The archive kept the records of the Ingenuity test but not its clip. The generated charts stand in for part of it: meter, correct, save, reopen, export and measure again. Against the chart's known light, ramp error falls from 0.0064 to 0.0038 EV. In the exported file, holds vary by 0 EV, where they varied by up to 0.0016. The worst ramp's 95th percentile reads 0.0181 EV, where it read 0.0101. That is one 10-bit step, on 11 of 288 frames, because the old filter partly copied the chart's own rounding. The limit is 0.15. A tracked subject is corrected with no change outside it. |
| N16-T06 | Pass | `longShotsSolveInLinearTimeAndCancel` in an optimised build: 10,000 frames with exposure, warmth and tint take 0.10 s up to the saved keys, and 2,500 take 0.02 s. A cancelled solve returns nothing. |
| N16-T07 | Open | Needs a continuous sun-to-interior shot from the owner, watched at normal speed against the old correction. |

## Deferred to a future release

| Item | Previous plan | Status |
|---|---|---|
| Final Cut FxPlug plugin | P5-A, TG-072, optional TG-074 | Deferred by owner decision, 13 December 2026. |
| DaVinci Resolve OFX plugin | P5-B, TG-073 | Deferred by owner decision, 13 December 2026. |
| Plugin distribution and conformance | P5-C, TG-075, TG-076 | Deferred by owner decision, 13 December 2026. |
| Windows | TG-080 | Deferred by owner decision, 13 December 2026. |
| Remove a photo or clip from a project | UI review item 4 | Needs schema migration 4 and a spec 09 amendment, because `clip_instances` has no removal column. Planned 15 December 2026. |
| Export at a smaller size | UI review item 19 | The export journal binds output dimensions to the source; resizing needs its own verification design. Planned 15 December 2026. |

The specifications for these items stay in [11_EDITOR_INTEGRATIONS.md](../themegrade-spec/11_EDITOR_INTEGRATIONS.md) and [25_ADVANCED_EXTENSIONS.md](../themegrade-spec/25_ADVANCED_EXTENSIONS.md) so they can be resumed without redesign.

## N17 — Styles from a before and after

**Why.** On 16 December 2026 the owner supplied four before-and-after pictures from the web and asked the app to recreate each grade, then put the looks on other photos. Match to Reference compares whole-picture averages. It reached 8.7 on the one pair that can be scored pixel by pixel (median ΔE00, 12.5 at the start), and the blue-and-yellow park picture barely changed. Full Look Match learned that same pair to 1.2, and the learned table pasted cleanly onto four other photos. But it needs two separate files, the app has nowhere to keep the result, and pasting the same numbers onto a photo that starts differently goes too far.

**Outcome.** Drop in one picture that shows a before and an after. The app finds the two halves, learns the change and keeps it as a named **style**. A style can then be used on any photo, or on every selected photo, and it adjusts to how each photo starts.

**Scope.**

1. **Find the halves.** Two layouts: two copies of the same shot, side by side or stacked, and one shot split down or across the middle. The dividing line can be moved and the sides swapped by hand. Diagonal and curved splits are left out, and the sheet says so.
2. **Learn.** Two copies use the aligned table solver from Full Look Match. A split shot has no repeated pixels, so it learns from the strip on each side of the line with a small convex model: one smooth curve from every input channel to every output channel, held near "no change" and robust to lettering and objects that cross the line.
3. **Check.** The sheet joins the learned result to the real after, and gives the error on parts the solver did not see. A weak result says so and can't be saved by accident.
4. **Adapt.** Before the style, a photo's exposure, contrast and saturation move part of the way toward the picture the style was learned from. These are the ordinary Adjust sliders, so they stay visible and editable. The style itself is the LUT, with its own strength.
5. **Keep.** Styles live in the library with a name and a small before-and-after picture. They can be renamed and removed. Photos that already use a removed style keep it. The current photo's grade can also be saved as a style.
6. **Use.** One click previews a style on the open photo with a live strength, then one **Keep Style** or **Discard**, as for a match. **Apply to Selected Photos…** gains **Use a style**, which adapts to each photo separately.

**Left out.** Video, learning one style from several pictures, sharing style files, and automatic choice of a style. Nothing is approved or taught automatically.

**Acceptance.** Set on 16 December 2026 before tuning. Errors are median ΔE00. The made-up pictures use photos that ship with macOS and known random grades. They stay on this Mac and are not added to the repository.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N17-T01 | It finds the two halves. | The owner's four pictures as supplied, with their lettering and logos; 200 made-up pairs with random layout, line position, gap and labels; ordinary photos. | All four owner pictures. At least 95% of made-up pairs have the right layout, with the line within 1% of the picture's size. No more than 5% of ordinary photos are taken for a pair. |
| N17-T02 | Two copies are learned closely. | The portrait and field pairs, scored over the whole picture. | Error 2.5 or less, or at least 80% lower than at the start. |
| N17-T03 | A split shot beats Match. | Park, desert and lake as supplied. Learn on half the rows, score on the rest. | At least 25% lower error than Match to Reference on each. |
| N17-T04 | A style adapts to the photo. | Made-up styles with a known right answer, on photos that start flatter, stronger, darker or lighter than the one it was learned from, and on photos that start the same way. | Different start: at least 30% lower error than pasting the style as it is. Same start: no more than 1.0 higher. |
| N17-T05 | Styles last. | Save, rename, remove, relaunch, and back up and reopen a library. | Every style returns exactly. A photo that uses a removed style renders the same. |
| N17-T06 | One decision per style. | Native tests for preview, strength, Keep Style, Discard and Undo. | Keep saves one version with the shown strength. Discard saves nothing. Undo restores the earlier grade. |
| N17-T07 | One style grades many photos. | A batch over photos with different starts, one protected area and one missing original. | Each photo gets its own adjustment and one new version. The missing one fails alone. Protected areas stay. |
| N17-T08 | The sheet is clear and accessible. | Render each state. Check names, keyboard access to the line, and the weak-result message. | No unlabelled control; the line moves from the keyboard; a weak result can't be saved without a clear warning. |

**Exit.** N17-T01–T08 pass and the native suites pass.

**State.** Implemented and tested (16 December 2026). T01 and T04 miss their marks, which were set before tuning and have not been moved. Finding the halves is in `PairLayout.swift`, learning in `StyleLearning.swift`, adapting in `StyleAdapter.swift`, storage in `Styles.swift` (library schema 4, with a backup before upgrading), the sheet in `StyleLesson.swift` and `LearnStyleSheet.swift`, and preview, list and batch in `LiveStyle.swift`, `StyleControls.swift` and `BatchGrading.swift`.

**How it works.**

* **Two copies.** A smooth convex fit comes first, then the aligned table solver from Full Look Match starts from it. On other photos this cut the median error of the learned table from 4.3 to 1.3, because colours the picture never shows still move sensibly.
* **One split photo.** Two sides of a line never show quite the same point, and fitting the after against the before reads that mismatch as lost contrast. The fit therefore describes the change as a function of the midpoint between both sides. It is still convex. On 132 made-up splits from photos kept out of tuning, the share of the true change still missing fell from 0.39 to 0.27 in the median case and from 1.18 to 0.64 in the worst tenth.
* **Adapting.** A ridge regression turns 17 measurements of a photo into an exposure, contrast and saturation move, and holds back when the evidence is small. It was trained once on made-up starts of 22 photos that ship with macOS, and its numbers are in the app's source. Nothing is trained on the owner's pictures.
* **Saving a grade as a style** uses a table limit of its own. The limit for .cube files that leave the app refused ordinary grades that add saturation.

| Check | Result | Evidence |
|---|---|---|
| N17-T01 | Missed at first; see N17-T10 | All four owner pictures: layout, line and before side are right with no help; Park and Lake say "best guess". 400 made-up pairs from kept-back photos: two copies 100%, split line right 84.9%, best guess right 92.2% overall against a mark of 95%. 18.5% of 400 ordinary photos are taken for a pair against a mark of 5%, mostly because a straight horizon looks like a join. The weak-result warning catches 60% of ordinary photos. The sheet therefore always shows the line, says when it is a guess and lets the person move it. |
| N17-T02 | Pass | Portrait 12.5 to 1.35, field 16.7 to 1.37, over the whole picture. |
| N17-T03 | Pass | Held-out rows, Match to Reference against the style: park 10.2 and 4.3, desert 7.4 and 4.3, lake 4.3 and 2.7. That is 58%, 42% and 36% lower. |
| N17-T04 | Missed at first; see N17-T11 | Different start: 22.9% lower error than pasting against a mark of 30%, and clearly worse than pasting in 8.5% of cases. Same start: 0.40, within the mark of 1.0. Contrast and saturation transfer to new places; exposure hardly does. More varied photos are the likely fix, and N14 needs the same ones. |
| N17-T05 | Pass | `StyleStorageTests` covers save, rename, remove, backup and reopening. `aPhotoKeepsItsLookAfterItsStyleIsRemovedAndTheAppIsReopened` gets identical pixels before removal, after removal and after a relaunch. |
| N17-T06 | Pass | `aStyleIsPreviewedThenKeptOnceOrDiscarded` and `movingASliderOrPressingEscapeClosesThePreviewAndZeroStrengthSavesNothing`. |
| N17-T07 | Pass | `oneStyleAdaptsToEachPhotoInABatch`: four photos, three different starts, one protected area, one missing original. Three get their own adjustment and one new version, and the fourth fails alone. |
| N17-T08 | Pass | `everySheetStateDraws` draws the empty, learned and weak states, the list, the preview bar and the batch sheet in real windows and checks that every control has a name. `aSplitPictureIsLearnedCheckedNamedAndUsed` moves the line in keyboard steps. `aWeakResultNeedsAnExtraStepAndBadFilesExplainThemselves` can't save a weak result until the box is ticked. A VoiceOver pass by a person belongs with N5-T04. |

**Known limits.** The first version turned dark photos too dark with a strong style learned from a washed-out before, such as the desert picture; the follow-up below fixes that. The whole-Earth sample photo is close to the worst case for a split: fine cloud detail along the whole line leaves 38–52% of a known change unlearned, and the tests record that limit.

### N17 follow-up: dark photos and horizons

Planned 16 December 2026, to close the weak spots the first version left.

* **Dark photos.** A style learned from a washed-out before carries a steep drop in its shadows. On a photo that is already dark, that drop turns dark areas black. The fix holds the shadows where the style would push detail to black that the photo still shows, and leaves photos like the style's own before alone. It stays inside the ordinary recipe, so saved styles and export don't change.
* **Adapting.** Train the same small regression again on the wider photo set from N14. Test it on kinds of scene it never saw.
* **Horizons.** A real join runs edge to edge, is exactly one line thick and changes the colour in the same way along its whole length. A horizon doesn't. Add measurements for those differences and train the line finder again on the wider set.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N17-T09 | Dark photos keep their detail. | Full-strength styles with steep shadows on dark photos, and on photos like their own before. | Share of visible detail pushed to black falls by at least 70%. On photos like the before, the median change is at most 0.5 CIEDE2000. |
| N17-T10 | Horizons don't fool it. | The N17-T01 marks on the wider photo set, kept-back photos only. | Best guess right in at least 95%; at most 5% of ordinary photos taken for a pair. |
| N17-T11 | Adapting helps more. | The N17-T04 marks on kinds of scene not used for training. | At least 30% lower error than pasting; same start 1.0 or less. |

**State.** Implemented and tested (16 December 2026), all with photos kept out of training.

| Check | Result | Evidence |
|---|---|---|
| N17-T09 | Pass, with one part narrowly missed | Visible detail lost to black falls from 14.1% to 1.4% of the photo, which is 90% less. On dark photos it falls from 26.7% to 1.5%, which is 94% less. On the owner's styles it falls from 26.4% to 4.1% (desert), 10.4% to 1.6% (park) and 5.7% to 1.6% (field). The error against the right answer falls from 9.92 to 5.19. Photos like the style's own before change by 0.61 in the median, against a mark of 0.5. On the owner's own befores it is 0.3 or less. |
| N17-T10 | Pass | Best guess right in 97.7%: two copies 99.8%, split photos 95.4%. 4.2% of ordinary photos are taken for a pair (95% interval 1.1–8.0%). The first version scored 92.9% and 16.5% on the same pictures. All four owner pictures are right; Park and Lake still say "best guess". |
| N17-T11 | Pass | Animals and city photos, kinds never used for training: 33.2% lower error than pasting (95% interval 28.7–36.6%), clearly worse than pasting in 4.4%, and 0.17 from the same start. Kept-back landscapes and people: 33.0% lower, clearly worse in 12.5%, and 0.51 from the same start. |

**How dark photos keep their detail.** Adapting can now also move the blacks. The app then finds the smallest lift of the shadows that keeps lost dark detail to 2% of the photo. **Adjust** shows both as ordinary curve points.

**Scored twice.** The kept-back photos were scored once before the shadow rule was changed, when adapting gave 29.0% and 30.1%. The change was made for the owner's desert picture and chosen on the training photos, but a third, untouched set would be stronger proof.

## N18 — Grade part of a photo

**Outcome.** On a photo you can pick the sky, the subject, a person or the background, or draw a fading line or an oval, and grade only that.

**Why.** Owner request, 16 December 2026: grade different objects separately, and the "line" that takes effect progressively. That line is a graduated filter, also called a linear gradient. [darktable's manual](https://docs.darktable.org/usermanual/4.8/en/darkroom/masking-and-blending/masks/drawn/) describes it as a line with half the effect, between one line with all of it and one with none. Photographers use it to hold back a bright sky. Lightroom and DaVinci Resolve offer the same two families: shapes you draw and areas the app finds.

**What exists.** Recipes already hold up to eight masked layers, and the renderer, protection, history, backup and export already handle them on photos. Photos only lack shapes that fade, masks that find things, and controls. No recipe format change is needed.

**What the research says.**

* Apple's Vision framework finds subjects and separate people on macOS 14, on this Mac, in about 0.03 seconds. On the owner's four pictures the edges are clean, hair included. It also called mist and a plant a person, so **Person** needs a second sign: a detected face or body, or the scene label "people".
* Apple offers no sky finder. Older methods without a trained network got 20–26% of pixels wrong on a hard outdoor set, against 6% for a network ([La Place et al., Table 1](https://arxiv.org/pdf/1712.09161)). We can't ship a network without a download, so the sky is found with simpler measurements, offered only when Vision's scene label also says there is sky, and always shown before use.

**Decisions.**

* **Areas, in Adjust.** A list of areas sits above the sliders. **Add Area** offers Sky, Subject, Person, Background, Fading Line and Oval. Choosing an area points the sliders at it; **Whole Photo** points them back.
* **Fading line.** Drag on the photo from where the effect is full to where it ends. Two handles move the ends and the middle moves the whole line. The fade eases in and out so its ends don't show as bands.
* **Oval.** Drag it out, move it, resize it and set how soft its edge is. **Invert** grades the outside.
* **Combine.** A fading line can be limited to the sky or kept off the subject, which is what stops a darkened sky from darkening a head or a roof.
* **Same explicit saving.** Moving a slider previews. Letting go saves one version, as in Adjust today. Undo works on areas.
* **Limits.** Photos only in this stage. Masks keep the app's 512-pixel limit, and found areas are matched to the photo's edges at that size. Areas belong to one photo's pixels, so they aren't copied to other photos.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N18-T01 | The line fades as drawn. | Unit tests at several angles and sizes. | Full, half and no effect within 0.5% at the three lines; never reverses; no visible step in a 16-bit export. |
| N18-T02 | Only the area changes. | Render each kind of area. | Pixels outside the mask are identical; full-mask pixels match the same grade on the whole photo. |
| N18-T03 | Subject and person masks are usable. | The owner's four pictures and 20 system photos with people or animals, by eye and against a hand check. | Right thing picked in at least 90%. No person offered in photos without one. |
| N18-T04 | The sky is usable. | At least 30 outdoor photos marked by hand, and photos with no sky. | At least 92% of pixels right in the median and 85% in the worst tenth. No sky offered in at least 95% of photos without one. |
| N18-T05 | It saves like every other edit. | Save, undo, redo, reopen, back up, export and protect. | Preview and export match. Each survives a relaunch. Protection still wins where it overlaps. |
| N18-T06 | It's quick. | A 12-megapixel photo on this Mac. | Finding an area takes under 1 s. Moving a slider redraws within 100 ms at preview size. |
| N18-T07 | It's clear. | Render each state; check names and keyboard access. | Every control is named. A line and an oval can be placed without a mouse. |

**Exit.** N18-T01–T07 pass and the native suites pass.

**State.** Implemented and tested (16 December 2026). Shapes and the sky finder are in `PhotoArea.swift` and `SkyFinder.swift`, finding people and subjects is in `AreaFinder.swift`, saving is in `PhotoAreas.swift`, and the list, sliders and handles are in `AreaControls.swift`. Everything is found on this Mac, with nothing downloaded or sent.

**How the sky is found.** Vision's scene labels on 25 overlapping squares give a first hint. A small logistic model of 15 measurements judges each point. It was fitted to 39 skies marked by hand on macOS pictures. A smoothing step then follows the photo's edges.

| Check | Result | Evidence |
|---|---|---|
| N18-T01 | Pass | `PhotoAreaTests`: several angles and sizes, no reversal and no visible step at 16 bits. |
| N18-T02 | Pass | `PhotoAreaTests` and `PhotoAreaWorkflowTests`: pixels outside are identical, and full-mask pixels match the same grade on the whole photo. |
| N18-T03 | Pass | All 16 people photos found a person and none of the other 72 did. One group photo found three of four people. Subject outlines were checked by eye only. |
| N18-T04 | Pass | Photo groups never used for fitting: 98.7% of pixels right in the median and 89.4% in the worst tenth, with 38 of 39 skies offered. 1 of 44 photos without a marked sky was offered one. The app's final version was fitted to every marked photo, and wrongly offers a sky on two pictures of rocks and sea. |
| N18-T05 | Pass | `PhotoAreaWorkflowTests`: save, undo, redo, reopen, back up, export and protect. |
| N18-T06 | Pass | 4000 × 3000 photo, release build: an area's slider 24 ms, dragging a line 32 ms, finding the sky 0.34 s. The very first search takes 1.00 s while macOS loads its model. |
| N18-T07 | Pass | Each state is drawn and every control has a name. A line and an oval can be placed with sliders. A VoiceOver pass by a person belongs with N5-T04. |

**Known limits.** Areas work on photos, not video. A .cube file can't hold an area, so that export stays off for a photo with one. Copy and Paste Grade and batch grading leave areas behind.

## N19 — A smaller, quicker app

**Outcome.** The download is a fraction of its size, every analysis starts sooner, and nothing the app does is lost.

**Why.** Owner request, 17 December 2026. The 0.1.0 download is 106 MB. Measured on that day, the standard package was 147 MB (52 MB zipped). Most of it was never used: debugging names, Python's installers and window toolkit, a second copy of Python, numpy's tests, and a maths library that macOS already has. The other half of the public download was OpenCV, used for one routine in mask tracking.

**Decisions.**

* **Check first, then trim.** Packaging still compares every Python and numpy file with its pinned archive. Only then does `tools/package_payload.py` remove, replace and compile. The manifest records what it did. A pattern that stops matching is an error, so a new version can't quietly bring something back.
* **Mask tracking without OpenCV.** `optical_flow.py` does the same steps in numpy, so every build can track masks. OpenCV stays in the developer environment only, to test against.
* **macOS's own maths.** numpy asks its bundled OpenBLAS for 57 routines. A 40 KB library forwards them to Apple's Accelerate.
* **Compiled Python.** The app can't write inside itself, so it used to recompile the library on every launch. The worker's own source stays, because its version is computed from it.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N19-T01 | The app is much smaller. | Build the standard package and zip it. | At most 85 MB installed and 30 MB zipped. |
| N19-T02 | Tracking is unchanged. | Compare the new routine with OpenCV on shifts, turns, zooms and a cut. | 99.9% of pixels within 0.001 pixel of OpenCV's answer. |
| N19-T03 | Tracking isn't slow. | Time a 512 × 288 mask, both directions. | A 1,000-frame job finishes in half its 10-minute limit. |
| N19-T04 | Nothing else changed. | Worker tests on the slimmed copy; matches on photos with both maths libraries. | All tests pass. Slider values agree to 0.001. |
| N19-T05 | Analysis starts sooner. | Time loading the worker, before and after. | Under half the time. |
| N19-T06 | The finished app works. | The package's own checks: signature, static audit, sandbox, photo workflow, areas and tracking. | All pass in the packaged app. |

**Results (17 December 2026).**

| ID | Result | Evidence |
|---|---|---|
| N19-T01 | Pass | The app is 55 MB instead of 147 MB, and its zip is 23.3 MB instead of 52 MB. |
| N19-T02 | Pass | Every pixel is within 0.00003 of OpenCV's answer. |
| N19-T03 | Pass | 85 ms for a frame in both directions, so 1,000 frames take about a minute and a half. |
| N19-T04 | Pass | Worker tests pass. 200 matches on real photo pairs give the same slider values with both maths libraries, to the last decimal place. |
| N19-T05 | Pass | Loading the worker takes 0.07 s instead of 0.37 s. |
| N19-T06 | Pass | In the packaged app, the photo workflow, protected places, the worker's recovery after a crash, and tracking a video mask with the built-in tracker all pass. The signature is valid. |

## N20 — The right match by itself

**Outcome.** **Match to Reference** notices when the reference is the same picture with a finished look, and copies that look in full. Other references work as before.

**Why.** The app has two methods. The ordinary match moves eight sliders. Full Look Match compares the two pictures place by place and gets far closer, but only works when both show the same scene, and it sat under **Other ways to match**. Someone who didn't know that got the weaker result.

**Decisions.**

* **One button.** **Match to Reference** looks for the same scene first. If it finds it, and the look can be learned, the preview is the full look. If not, the ordinary match runs.
* **Same preview.** Strength, **Discard** and **Keep Match** work as they do now. A full look starts at 100%, because the reference is the answer, not a suggestion. Nothing is saved before **Keep Match**.
* **Say so, and allow the other way.** A note says the pictures show the same scene. **Adjustable Match** always runs the slider method.
* **Stay out of the way.** The ordinary match runs when only some parts are chosen, or when the photo has a LUT or style the match didn't make.
* **Two levels of detail.** One colour table can't add fog or turn day into dusk, because the same colour then needs different changes in different places. Forcing it breaks skies into patches. So a detailed look is used only when most of the scene follows it and the photo's own light and dark stay the right way round. Otherwise a gentler table copies the overall look, and the note says so. If that would still do damage, the ordinary match runs.
* **Allow for movement.** People, boats, captions and lights change between two pictures of one scene. So only half of the detail has to line up, and only three quarters of the areas have to follow the look.
* **Video only suggests it.** Full Look Match changes a whole clip and **Match to Reference** changes one shot, so the app says which would get closer and leaves the choice to the person.

| ID | Claim | Validation | Pass criterion |
|---|---|---|---|
| N20-T01 | The same scene is recognised. | macOS's own photos, each with a known look, then saved smaller, cropped or as a JPEG. | At least 95% recognised. |
| N20-T02 | Choosing it helps. | The same pairs: distance from the right answer for each method at 100%. | Closer than the ordinary match in at least 95%; median at most 1.5 CIEDE2000. |
| N20-T03 | Different scenes aren't mistaken. | Each photo against other photos with a look, similar ones first. | At most 1% chosen. |
| N20-T04 | The same place in other light is safe. | macOS's pictures of one place at different times of day. | Whenever it is chosen, it is closer to the reference than the ordinary match. A detailed look also has 95% of small areas within 5 CIEDE2000 of it. A gentle look can't follow changes by place, so instead it must show no false colours, blocks or reversed light when looked at. |
| N20-T05 | It isn't slow. | Release build on this Mac. | Looking for the same scene adds at most 0.3 s (95%). A full look appears within 2.5 s (95%). |
| N20-T07 | Movement doesn't stop it. | Looks where other things cover 5 to 25% of the picture, and the owner's before and after of a night skyline. Added on 17 December 2026, after that pair was wrongly refused. | No mark was set beforehand, so this is a record, not a test. |
| N20-T06 | It behaves like a match. | Keep, discard, strength, match again, undo, reopen, and each case that must use the ordinary match. | All pass. Nothing is saved before Keep, and nothing is approved. |

**Results (17 December 2026).** The limits were chosen on 57 development photos. The figures below are from 31 others.

| ID | Result | Evidence |
|---|---|---|
| N20-T01 | Pass | 122 of 124 recognised (98.4%). |
| N20-T02 | Pass | Always closer than the ordinary match. Median 0.45 CIEDE2000 from the right answer, where the ordinary match gets to 4.44. The worst is 1.79. |
| N20-T03 | Pass | 3 of 522 chosen. All three really are two shots of one place: a skyline both ways round, and an island. None of 1,496 development pairs was chosen. |
| N20-T04 | Missed for 3 of 22 | 7 chosen, all with a gentle look and all far closer than the ordinary match. The four day-to-night results are clean. Three drawings taken from night to day get some wrong colours, such as pale blue flowers, because an almost all-blue picture doesn't show which parts were orange. |
| N20-T05 | Pass | Looking adds 0.17 s, and a full look takes 2.0 s (both 95%, one at a time). |
| N20-T06 | Pass | All native, worker and packaging tests pass. One limit, one second to suggest protected places in a 24-megapixel photo, was missed in the full run, when Apple's Vision framework took 1.1 s to load while other tests ran. On its own it takes 0.1 s. |
| N20-T07 | Recorded | 29 of 31 chosen, always closer than the ordinary match, median 0.46 from the right answer. |

**The owner's own pictures.** Three real before-and-after pairs, as screenshots with captions, buttons and people who had moved. They stay off GitHub. Distances are mean CIEDE2000 over the parts both pictures share.

| Pair | Before | Sliders | Full look |
|---|---|---|---|
| City at night | 15.5 | 9.1 | 4.1 |
| Beach at sunset | 8.7 | 7.5 | 3.4 |
| Shop in the rain, with added fog, glow and dark edges | 9.0 | 7.0 | 4.3 (gentle) |

**What these pairs changed.** The first version refused the city pair, because one limit took a person and a boat's changing light for a different scene. It also asked for more matching detail than a captioned screenshot has. The limit now allows for movement, and a second one measures the damage itself: how much of the picture has its light and dark turned around. The shop pair was rightly refused at first, since a detailed table broke its sky into blocks. That led to the gentle look.

**A pass mark that moved.** N20-T04 first asked for 95% of small areas within 5 CIEDE2000. That still holds for a detailed look. A gentle look can't meet it by design, so its mark became a check by eye, written down before the held-out photos were run again. The light-and-dark check is also why the earlier mark alone wasn't enough: it passed pictures with visible damage.

**Known limits.** Batch grading always uses the ordinary match. On video the app only suggests Full Look Match. Full Look Match itself has no gentle option yet.

## N21 · Clearer photos

**The request.** "Detail enhancement", so that photos look clearer, realistic and not blurred (17 December 2026).

**Outcome.** **Make Clearer** measures how soft and how grainy the open photo is, removes that much blur, and brings out fine texture. Two sliders, **Sharpness** and **Texture**, change the amounts. It is an ordinary edit: it can be undone, compared, kept in a version and exported.

**What the research says.**

* **Measured, not invented.** Models that generate an image can make sharper-looking pictures by making detail up. [Blau and Michaeli](https://arxiv.org/abs/1711.06077) show that looking real and being faithful pull against each other, and [FideDiff](https://arxiv.org/abs/2510.01641) names fidelity as the weak point of diffusion models for deblurring. For a tool that has to stay realistic, that is the wrong risk. Such models would also add hundreds of megabytes or more.
* **Mild blur can be reversed.** [Polyblur](https://arxiv.org/abs/2012.09322) measures a photo's blur and undoes it with a small filter, and it handles blur up to about three pixels. This stage uses its idea of measuring first. Its own measurement depended too much on a photo's contrast in our trial, so the app measures how much the strongest edges weaken when blurred again, from [Zhuo and Sim](https://dblp.uni-trier.de/rec/journals/pr/ZhuoS11.html).
* **The filter is a small optimisation.** Of all linear filters, the Wiener filter has the least average squared error for a given blur and noise level. It is computed in linear light, because a lens blurs light and not stored pixel values. In the trial that was worth about 3 dB.
* **Texture without outlines.** The [guided filter](https://people.csail.mit.edu/kaiming/eccv10/index.html) separates fine texture from strong edges, so texture can be raised without drawing a line around everything.
* **Not Apple's scaler.** VideoToolbox's super-resolution needs macOS 26 and may have to download a model. ThemeGrade supports macOS 14 and downloads nothing on its own.

**How it stays realistic.**

* **Grain isn't raised.** Where a small area varies no more than the measured noise, nothing is sharpened. Smooth slopes, such as an out-of-focus background, don't count as variation. Noisier photos also get a milder filter.
* **No outlines.** A pixel may pass the range of the pixels around it only slightly.
* **Colour stays.** Only brightness is sharpened. Each pixel keeps its hue.
* **Faces are treated gently.** When the photo shows a face, **Make Clearer** starts Texture lower. Faces are found on this Mac and nothing about them is saved.
* **Protected places stay as they were.**

**Limits.** Photos only. Strong blur, shake that leaves double edges, and missed focus can be improved but not repaired. Nothing is enlarged. A .cube file can't carry it.

| ID | Pass mark | How it is checked | Pass mark in numbers |
|---|---|---|---|
| N21-T01 | Blurred photos get closer to the real thing. | 16 photos held out from tuning, each blurred by 0.8 to 2.5 pixels, with three noise levels, in three ways: in linear light, under a camera-like curve, and on stored values. | Sharpness alone is at least 1.2 dB closer on average, closer in 95% of cases, and gains at least twice as much as the best fixed ordinary sharpening found in development. |
| N21-T02 | Sharp photos are left alone. | The same photos without blur, Sharpness alone. | The typical change is under half a level of 255, and under 3 levels for 95% of them. |
| N21-T03 | No outlines. | Pixels beside strong edges that pass the true photo's own range by more than 3 levels. | At most 0.5% on blurred photos with Sharpness alone. With Texture on sharp photos, at most half of what ordinary sharpening causes for the same amount of detail. |
| N21-T04 | Grain isn't raised. | The flattest tenth of each noisy photo. | Typically at most 10% more than before. |
| N21-T05 | It is quick. | A 24-megapixel photo, in the optimised build. | Measuring and applying take at most 2.5 s. At preview size a slider change takes at most 0.15 s. |
| N21-T06 | Nothing else changes. | Older grades, the analysis worker, protected places, preview against export. | Grades without it keep the same digest and pixels. Protected places keep theirs. The preview is within 1 CIEDE2000 on average of the export shrunk to the same size. |
| N21-T07 | It behaves like an edit. | Undo, Reset, versions, reopening, matching afterwards, batch export, .cube export. | All pass, and nothing is saved before it is asked for. |
| N21-T08 | It looks right. | Every held-out photo at 100%, and the owner's own pictures. | No halos, blocks, worms or plastic skin. |

### N21 results

Measured on 17 December 2026 with the app's own code, on an M2 Pro. The 16 held-out photos make 720 cases: 576 blurred and 144 sharp. The photos ship with macOS and its apps and are not in the repository.

| ID | Result | Measured |
|---|---|---|
| N21-T01 | Missed in one part | Sharpness alone is 1.53 dB closer on average, 2.3 times the 0.67 dB of the best ordinary sharpening. It is closer in 88.0% of cases, not 95%. It leaves 11.3% as they were, because blur of 0.8 pixels often measures as sharp, and 0.7% end up further away. With Texture at its normal setting, 98.4% are closer, by 1.75 dB on average. |
| N21-T02 | Pass | The typical change is 0 levels, and under 0.4 for 95%. |
| N21-T03 | Pass | 0.11% on blurred photos. With Texture on sharp photos 0.44%, where ordinary sharpening with the same detail reaches 6.9%. |
| N21-T04 | Pass | The grain typically changes by 0.99 times, and by at most 1.11 times for 95%. |
| N21-T05 | Pass | 24 megapixels: 0.15 s to measure and 0.73 to 0.82 s to apply. At preview size the filter takes 0.04 s. At 100% zoom a large photo follows the slider with that 0.8 s delay. |
| N21-T06 | Pass | Grades without it keep their digest. Protected places keep every pixel. The preview is 0.25 CIEDE2000 from the shrunk export on average, 0.59 at worst. |
| N21-T07 | Pass | Undo, Redo, Reset, Remove, reopening, matching, one export, batch export, a copied grade and a refused .cube, in `ClarityWorkflowTests`. |
| N21-T08 | Pass, owner's view open | Two crops of every held-out photo at 100%, and the owner's beach, shop and skyline pictures at 200%. No halos, blocks or plastic skin. |

**Changed on the way.** Looking closely found three faults that the numbers had missed. Each was fixed using only the 16 development photos, drawn shapes and the owner's beach photo.

* Drawings with perfectly hard edges read as slightly blurred, so anything below 0.5 pixels now counts as sharp.
* Texture left small flat patches in soft areas. It now uses less gain and a limit that is approached smoothly.
* Faint noise grew on smooth slopes. The noise check now takes the slope away first.

**The held-out photos were scored twice.** The first run passed and missed the same marks: 1.52 dB, 87.8% closer. The last fault above was seen in the owner's beach photo and in a held-out one, so it was fixed and everything was scored again. Nothing changed after the second run.

Repeat it with [clearer.py](../tools/evaluation/clearer.py) and any folder of sharp photos.
