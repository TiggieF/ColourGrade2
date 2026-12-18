# ThemeGrade — UX, Interaction Contracts and End-to-End Workflows

Version: 1.0.0-spec. Checked: 2026-11-25. This document specifies intended behaviour; it is not a description of an existing application. The canonical decisions in `02_SCOPE_AND_DECISIONS.md` take precedence. Data, learning and job semantics are owned by documents 07, 09 and 13.

## 1. Experience and success criteria

ThemeGrade helps a filmmaker turn an intention or reference into a controllable grade, refine particular parts of a shot, and reuse a personal aesthetic in a chosen theme. The primary workflow is a short cinematic reel, with still images supported by the same comparison and grading concepts. It is a standalone application; an editor is optional.

The user must always be able to answer: Which source am I viewing? Which grade is applied? What will this instruction affect? Will the application remember this preference? What can I undo? A visually attractive result does not compensate for an ambiguous answer to these questions.

Five UX invariants are release gates:

1. Source media is never overwritten by grading, approval or export.
2. Applying, saving and exporting do not mean that the user approved a look or taught a theme.
3. A correction defaults to the selected region when present, otherwise the current shot. Persistent learning requires an explicit theme-scoped user action.
4. Accepted projects retain their grade and theme versions until the user deliberately changes them.
5. An old asynchronous result cannot replace a newer edit or a different shot's preview.

## 2. Navigation and screen composition

### 2.1 Home

The home screen has Projects and Themes tabs, search, a New Project button, and an Import button. Each project card shows a thumbnail, title, last-opened date, active theme name/version and missing-media indicator. An empty account displays: **“Start with a clip, an image, or an editor timeline.”** Buttons are **“Import media”** and **“Open project”**. No account, API key or model download is needed to reach manual grading.

Theme cards show name, version, a representative approved example, number of confirmed examples/rules and last update. Counts are literal records, not claims of training quality. “New theme” creates an isolated namespace; it does not copy preferences from the last theme. Card actions include Rename, Archive and **“Duplicate rules into new theme”**. V1 duplication uses `DuplicateTheme(mode=rules_only)`: the review lists the confirmed rules to copy, and the explicit action creates new theme-scoped rule-confirmation events with source provenance. Examples, feedback history and a ranker are not copied. Future changes remain independent.

Rename and Archive use the theme's metadata-revision guard, separate from its active ThemeVersion. A concurrent metadata change refreshes the card and requires the action to be retried against the current revision; it never overwrites the other change. Archived themes are hidden from normal new-project selection and available through the Archived filter. Existing projects pinned to an archived theme continue grading, replaying and exporting with their recorded versions.

### 2.2 Grading workspace

At a reference window size of 1440 × 900 points, use a 56-point top toolbar, approximately 240-point left browser, flexible central viewer, approximately 340-point right panel and resizable bottom timeline. These are layout targets, not fixed dimensions. At narrower sizes the browser and right panel collapse into drawers; the viewer remains usable. Minimum supported window size is 1024 × 700 points, with scrollable inspectors.

The macOS app uses one workspace window. Selecting a still or video switches the viewer and controls beside the same project browser. Settings open in the workspace and return to the selected clip. File prompts and focused dialogs attach to the workspace as sheets.

| Area | Components and behaviour |
|---|---|
| Toolbar | Project title; theme selector with version; undo/redo; Compare; Export; local job indicator. Theme changes are explicit operations, not transient dropdown hover effects. |
| Left browser | Clips, References, Approved and Versions tabs. Selecting a source does not automatically apply its saved look. Clip badges distinguish ungraded, draft, approved, missing source and review required. |
| Viewer | Actual source aspect ratio; fit/100% zoom; before/after divider; original/result/reference selectors; safe-area overlay; region overlay; source time readout. Vertical footage is not stretched. |
| Right panel | Direction, Adjustments and History tabs. Direction contains contextual conversation, reference facets and scope. Adjustments exposes actual recipe controls. History lists immutable grade versions and their provenance. |
| Timeline | Clip occurrences, cuts, time selection, mask-review markers and playhead. Repeated uses of one source remain separate selectable occurrences. |
| Candidate tray | Up to three proposals, each labelled with a short differentiating description, preview state and actions. Choosing a candidate is separate from approving it. |

For [experimental camera development](../docs/archive/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs), show the profile and SDR preview for approval before adding the rendition. The editor’s Original view then refers to that rendition. The technical conversion is separate from the creative grade. A video reference uses the selected frame. Saving a set of up to six references keeps their individual options, with one selected item driving the match.

The Original view means the source under its declared input/display interpretation, without creative adjustments. It is not an untagged screenshot or a deliberately flattened Log preview. The Reference view preserves that asset's own declared colour interpretation. Comparisons use the same display pipeline and zoom wherever meaningful.

#### Current native controls

The December development workspace opens on Match. Toggle the library and inspector with Option–Command–1 and Option–Command–2. Small windows can replace the still comparison strip with a menu. The viewer has a neutral surround. The app uses the lime accent for selected tools and actions. Opening Settings returns to the current clip when dismissed.

- **Match** selects a reference, the requested controls and strength. Full look selects the six baseline facets. Colour and Tone select complementary subsets. Pair fits both images on screen, side by side or stacked according to available space. Split retains the original and result at the same zoom.
- **Adjust** edits the saved treatment. On video the transport asks for a decision about an outstanding grade before leaving the frame. **Shots** groups cuts, ranges and output settings. Still **History** keeps version preview separate from Apply.
- **Protect** works on saved appearance. Skin tones, Brand colour and Custom region label manually drawn areas. A still box freezes every covered colour, including background. Video masks need review. The optional hex field compares an sRGB target to the preview mean and does not change the grade. Up to four locks can be active.
- The histogram samples the resulting preview in sRGB at up to 224 pixels on the longest edge. The three traces use 128 bins and square-root heights. The six swatches group the same opaque samples by weighted brightness. Empty bands show a dot. A crop indicator marks a selected region. Signed channel differences use result minus reference or target. These are preview aids. Independent decoded output checks and visual review remain necessary.

#### Overview

**View → Overview** (⇧⌘G, or G when no text field has focus) replaces the viewer with every photo and video of the open project as tiles, each showing its working grade. The library and inspector stay where they are. G again, Close, or double-clicking a tile returns to the viewer, with the double-clicked item open.

- **Tiles are rendered, not cached thumbnails of something else.** A photo's tile is its checked source, read at tile size, through the same `StillGradeFramePlan` as export, including areas and the LUT. A video's tile is four frames spread across the clip, each through the video preview path at its own time, so keyframed grades show their change. A tile is stored by source digest, colour format, working grade and size, so a changed grade makes only that tile again. Tiles live in memory only, up to 160 MB together with their originals, oldest-shown first out, and **Settings → Storage → Clear Previews** empties them.
- **Large JPEGs decode at a half, quarter or eighth of their size** when the tile is at least twice smaller. The result is within 1 CIEDE2000 of the export shrunk to the same size on average (`OverviewTests.tilesShowWhatExportWrites`).
- **Holding \\** or the **Originals** button shows every original, rendered with an empty recipe.
- **The colour strip** has one bar per item in its tile's average colour, averaged in linear light and shown in sRGB. Clicking a bar selects the item and scrolls to it.
- **Groups** follow media order: an item joins the group before it while its average colour is within 14 CIELAB units of the median of the group's last 15. One or two items that don't fit, followed by one that does, stay in the group. Neighbouring groups are then joined where a photo of one and a photo of the next, up to four places apart, share matched pixels (the pairing Even Out uses, run on the tiles in the background and kept by tile), so a photo whose light jumps stays with its scene. **Group by scene** turns this off.
- **Marks**: *Not graded* (the working version has no parent), *Unsaved changes* (a draft on the open item, or a video control draft), *Original not found*, and *Doesn't fit its group*. Where pairs of matched pixels reach a photo, its place from those pairs is more than 0.25 EV, 0.15 warmth or 0.15 tint from the median of its group, or from a Theil–Sen line through the group when it changes steadily (`EvenOut.outliers`); elsewhere, and for videos, its colour is farther than both 8 units and three times the group's median distance from the group's median colour. Either rule needs four or more items. The **Show** menu filters by one mark. The marks never change a grade.
- **Selection** is the library's: click, ⌘-click and ⇧-click. **Compare** shows two to four selected items at 1,400 pixels, side by side. **Export → Export Selected…** opens the batch export; **Export Sheet as Picture…** writes every tile, six to a row with names, as one JPEG.
- **Adjust Together** (enabled with two or more selected items) reads each selected photo's working recipe and shows relative sliders: exposure ±2 EV, warmth and tint ±1, contrast ±0.5 and saturation ±1. Each step adds the change to every photo's own controls, clamped to their ranges, and shows the results on the tiles as proposed grades; originals already read at tile size are kept (up to 48) so a step doesn't read the files again. **Keep** commits each photo from the version it was read from, labelled "Adjusted Together", and names photos changed meanwhile; videos are left out and named. Only one of Adjust Together and Even Out is shown at a time.
- **Even Out** (enabled with at least one selected item) fixes the selected photos and moves the other photos of their groups in exposure, warmth and tint only (`EvenOutMeasure`, `EvenOut`). Each photo is rendered with its grade at 192 pixels. Every pixel with all channels between 0.002 and 0.98 in linear light gets three coordinates: log₂ luminance, (log₂R − log₂B)/0.5 and (log₂G − (log₂R + log₂B)/2)/0.375. Because exposure, warmth and tint are channel gains in linear light, each control moves its coordinate by exactly its amount before the tone and colour steps that follow it; a per-photo response, measured by rendering +0.3 EV, +0.15 warmth and +0.15 tint, converts the rest. Photos up to four places apart in a group are lined up by zoom and shift (`PhotoAlign`): on log₂ brightness at an eighth of the size, every zoom from 0.55 to 1.8 in steps of 8.2% and every shift leaving enough overlap is scored by normalised correlation, which ignores exposure and contrast differences; the best three are refined at a quarter, half and full size with nearby zooms and shifts. The coordinates are averaged over 5 by 5 readable pixels, so a line-up a pixel or two off still agrees at edges. The placement whose matched pixels agree best on brightness is kept if their median absolute deviation is under 0.25 EV, and the pair's gap is the median coordinate difference over matched pixels. A pair needs matched pixels over 15% of the photo; otherwise there is no link and no other measurement is used. The fit is a robust least-squares placement of all photos from their pair gaps (Huber weights, 0.05); the pair furthest from the fit is left out while it misses by more than 0.25 on any line, and the rest are fitted again (`EvenOut.consistent`), then each axis targets either the median of the selected photos or, when the selected photos follow a clear slope (Theil–Sen line spread under half the level's spread and a change over the group of more than 0.2 EV, 0.15 warmth or 0.15 tint), that line. A photo moves only by its distance beyond 0.03, up to 2 EV and 1 warmth or tint. Photos no pair reaches stay and are named. The tiles show proposed grades, and holding \\ shows the saved grades instead of the originals, until **Keep**, which commits each changed photo from the version the proposal was made from with label "Even Out", and names photos changed meanwhile instead. **Discard** leaves nothing.
- Saving one item's grade reads that item again, not the project (`Studio.refreshGrade(of:)`), and a project's assets are read in one query with their probe manifests cached by digest.

**Photos and videos alike (N26).**

- **Same tools.** A video's **Adjust** has the photo controls. Exposure, warmth, tint, contrast and saturation change This Shot or This Clip (a Set In/Set Out range), and **letting go of a slider saves a version**, as on a photo; **Save Adjustment** remains only for a change recovered after a crash. **Tone Curve** and **Split Tone** set the curve and split tone on the clip's baseline and on every keyframe, so a shot or range change keeps its own light (`VideoStudio.ClipShape`). **Apply a LUT File…** reads the cube in the clip's own colours (Rec. 709, BT.1886 zero black), with **LUT Strength** and **Remove LUT**. **Styles** sit in a video's Match panel: a click previews the style on the whole clip, then **Keep Style** or **Discard**; a video uses the style's table as learned, without the photo's adaptation. While a curve, strength or style is previewed, playback and seeking render the previewed recipe (`VideoStudio.previewed`). One look renders within 1 level of 255 on a photo and a video frame with the same light (`MixedMediaTests.oneLookIsTheSameOnPhotoAndVideo`).
- **Copy and Paste Grade** work between photos and videos. A video gives the global adjustments at the frame shown, or its first keyframe when closed, and its LUT; pasting onto a video replaces its keyframes, so the look covers its whole length.
- **Mixed sets.** Dropping or choosing photos and videos together imports the photos, then each video, into one project (`Studio.importMixed`); a file that fails is named at the end and the rest arrive. **Apply to Selected…** puts the same grade or a style on videos too; matching and the mood skip them. **Export Selected…** writes the photos, then opens and exports each video with its chosen range, as H.264 (MP4) or ProRes 422 HQ (MOV).
- **Background work.** A batch keeps running while other photos are opened and graded; opening or editing one stops only a running analysis (`Studio.stopAnalysis`). **Keep Working** puts the progress sheet away, its progress and **Pause**/**Resume** move to the status bar, and **Show** brings the sheet back. Pause lets the item in progress finish.
- **References.** A project keeps up to six references (`ProjectCoordinator.referenceLimit`), three to a row; the selected one drives the match.

**Finishing (N33).**

- **Scopes.** The strip under the viewer offers Summary (histogram and bands), Waveform, Parade and Vectorscope, measured from the displayed sRGB picture with Rec. 709 luma and chroma on 256 levels and a 129 × 129 chroma grid (`ScopeReading`). The vectorscope marks 75% bar targets and a dashed skin line at 123°, labelled a rough guide. Display only: nothing is fitted to a scope.
- **Recipe extensions.** `finish` holds noise reduction, glow, soft highlights, grain and grain size, each 0–1; `frame` holds a shape (width:height, or 0:0 for the photo's own), an angle of ±45°, a centre and a scale of 0.1–1. Both are absent when off, so older recipes keep their digests, and the colour engine never sees them. Copy and Paste Grade, styles and batches leave them with their own photo.
- **Order.** Noise reduction runs before Clarity's sharpening and before the colours, as an edge-keeping average set from the measured noise (`PhotoFinish.reduceNoise`). Soft highlights, glow and grain run after the colours on the shown and exported picture, never in an analysis. Grain is seeded from the photo's checksum and scaled to the picture's size, so a preview shows the export's grain at that size. **Show What It Removes** shows four times the removed part around mid-grey.
- **Crop and size.** The viewer keeps the whole photo and draws the crop over it, dimming the rest. Export crops (bilinear, every corner inside the photo), then sizes for posting (`PhotoSize`: full, web 2048, Instagram 1080 wide, YouTube thumbnail 1280 wide, 4K 3840) by area averaging and a light unsharp mask, never enlarging. Overview tiles use the crop; Originals show the whole photo. The receipt records the size and the encoded dimensions.
- **Details.** Exports copy EXIF, TIFF, IPTC and ExifAux details without orientation, size, colour space or maker notes, and set orientation 1. GPS and IPTC place names are copied only with **Include Location** (off to start). The receipt records which.
- **HEVC.** `review_hevc_709`: 10-bit 4:2:0 HEVC Main 10 in MP4, Rec. 709 tagged, at about 0.07 bits per pixel per frame with a 2.5 Mbit/s floor, padded and frame-rate converted like H.264.

**Ideas tried small (N27).**

- **Try a Style** (Overview) sets the tiles' proposed recipes to each photo's saved recipe with the style's table at full strength, unadapted (`styleProposals`); videos keep their tiles. Nothing is stored. **Use on Selected…** opens Apply to Selected with the style chosen and adapting off.
- **Tidy Up** (Overview) reads each photo at 1,600 px, takes N21's blur measure scaled to 1,600 px (limit 1.6 px) and a 24 × 24 normalised brightness fingerprint of the whole picture and nine 95% windows (`TidyUp`); a later photo whose likeness to an earlier one is at least 0.95 is its near copy. Marks only.
- **Before and After Card** draws the original and the saved grade at viewer size, cropped alike, touching side by side at up to 1,200 px each, over a band with the photo's name. Written as JPEG at 92%, with no receipt, like the contact sheet.
- **See as Colour-Blind** applies Machado, Oliveira and Fernandes (2009) at full strength in linear sRGB to the viewer's pictures only (`ColourVision`); not saved, off at launch.
- **⌘K** searches `CommandCatalogue`, the one list the menus are built from: title words, then keywords, then any part of the title, with commands that can run first. Includes nudges (Warmer ±0.05 warmth, Brighter ±0.15 EV, contrast ±0.05, saturation ±0.1), each committed as a version.
- **Mix Styles** averages up to four tables with bilinear weights from a dot in a square (`StyleMix`); an empty corner is the identity table, and a corner returns its table exactly. Saved as an ordinary style with origin `mix`.
- **Four Choices** keeps 2,000 weighted guesses of exposure, warmth, contrast and saturation in units of about ΔE 10 on the open photo, shows the four weighted k-means centres, and reweights by a multinomial logit on squared distance after each pick, with systematic resampling and Metropolis moves (`FourChoices`). Keep commits the last pick.

See [stage evidence](27_STAGE_PLANS.md#reference-workspace) for release checks and the distinction between implemented controls and target behaviour.

### 2.3 Theme editor

The editor has Overview, Examples, Rules, Versions and Evaluation tabs. Examples show source/approved pairs and their theme-scoped approval provenance. Rules show plain-language meaning, applicability conditions, source correction and enabled state. A rule may be edited or revoked by a user; a planner may propose changes but cannot silently confirm them.

Versions display a diff: added/removed examples, changed rules, ranker artifact, parent version and creation reason. **“Use this version in project”** changes the selected project's pin through `PinProjectThemeVersion`. It does not re-render every approved clip. **“Make this the current theme version”** uses `ActivateThemeVersion` to change the theme's active version; other projects keep their existing pins. **“Preview theme update”** proposes new grades for selected clips while preserving their approved versions.

## 3. Intent, references and conversation

The composer placeholder is **“Describe the look or what you want to change.”** Above it are persistent context chips: selected clip occurrence, selected time range, selected region, active theme version and scope. Chips use readable names; internal UUIDs belong in diagnostics.

Every submitted utterance records its context snapshot. The visible transcript groups the request, resulting proposals, applied version and any later approval. Clicking an old turn opens its historical comparison; it does not mutate the current grade. The application must display **“Based on an earlier edit”** when that turn's base version differs from the current version.

A reference may supply the whole aesthetic or selected facets. The baseline matcher offers **Colour palette**, **Exposure**, **Contrast**, **Highlight softness**, **Shadow depth**, and **Saturation**, with all six selected by default and a strength control. It preserves the existing grade as its base and changes only the parameters mapped to the selected facets in document 05. Strength zero returns that exact base. Supporting copy says **“Unselected controls stay unchanged. A colour change can still affect the appearance of brightness or contrast.”** Facets do not promise independent perceptual properties or recovery of the reference's original camera settings.

**Skin treatment** is disabled for automatic reference matching until a validated local reference adapter supports it; the baseline global matcher must not pretend to isolate skin. P3 still supports reviewed manual local adjustments and full-appearance locks. If a grade already contains local layers or locks, the baseline statistical matcher explains that limitation and offers manual controls or an available bounded local-refinement workflow. Grain, lens effects, changed objects and relighting remain separately labelled capabilities, not hidden consequences of “Match reference”.

If a user says “like this but not the skin”, the interface displays the proposed interpretation before applying a candidate: **“Borrow the colour and contrast. Keep the selected person's skin treatment.”** If the person is ambiguous, the viewer asks **“Which person?”** and offers a click selection. The current grade remains available during clarification.

Explanations are optional. **“Show what changed”** reveals operations actually executed and their targets. It must derive from the recipe diff and measurements, not a model's unsupported claim that it recovered detail or understood a director's intent. Parameter units must match document 05. A correction that cannot restore clipped source detail is described as a tonal adjustment, not recovery.

## 4. Scope and learning controls

The scope selector has exactly four persistent values:

| Stored scope | UI label | Meaning |
|---|---|---|
| `region` | This region | Selected mask and source-time range in the current shot; requires a region. |
| `shot` | This shot | Current clip occurrence and applicable selected time range. |
| `project` | This project | Applicable shots in this project; explicit selection review precedes batch apply. |
| `theme` | Remember for this theme | Creates eligible preference evidence for this named theme, after the user confirms the proposed example/rule. |

Changing a context chip does not silently broaden scope. Changing shot clears incompatible region selections. A project-scope request presents affected shots and allows exclusions. The default scope resets to shot when there is no region. A user may keep a theme-scoped composer session active only while the persistent **“Remembering for [theme]”** indicator is visible.

**“Use for this shot”** applies a candidate. **“Approve this grade”** records that this outcome is accepted. **“Remember this result for [theme]”** is the explicit theme-scoped action. The confirmation panel states the source pair or confirmed rule, relevant facets and any applicability conditions. It says **“Add this example or rule to [theme] and use the updated theme for future proposals in this project. Your existing grades stay as they are.”** Its action is **“Add to theme”**; cancellation before submission leaves the current grade and theme unchanged. This is a product-learning confirmation, not a permission dialog for ordinary local editing.

Add to theme runs the disclosed sequence: append the explicit eligible evidence, `CreateThemeDraft`, validate the candidate version, `ActivateThemeVersion`, then `PinProjectThemeVersion` for this project. Each step uses the expected revisions/version IDs returned by the preceding committed receipts, with fresh guards before the next mutation. An example uses theme-scoped `ApproveGradeVersion`; a rule uses user `theme_rule_confirmed`. Success displays **“Theme updated for future proposals.”** It never regrades an accepted result or changes other projects' pins. Ranker training is a separate asynchronous operation whose result can enter a later validated version; Add to theme does not wait for or promise a newly trained model.

If a concurrency check or later step fails, keep committed evidence and receipts, stop the sequence, and display **“Your feedback is saved. Finish the theme update for this project.”** Show the completed step and current project pin, with Review update and Dismiss actions. Review reloads the current version/evidence and prepares a guarded continuation; it does not duplicate evidence, automatically merge conflicting rules or imply the whole sequence was rolled back. Future proposals keep using the project's actual pin until the pin step succeeds.

For pairwise feedback, show the same source and time in both variants. Controls are **“Prefer A”**, **“Prefer B”**, **“Equal preference”** (`choice=tie`), and **“Neither works”** (`choice=neither`). Equal preference expresses no ordering; it does not approve either result or infer that either is acceptable. **“Keep current grade”** is a separate selection action and records no pairwise judgment. A separate scope indicator determines whether the comparison is local feedback or theme evidence. “Neither” can collect a reason, but must not be converted into a fabricated A/B preference. V1 supports explicit rules-only theme duplication; it does not offer cross-theme example, comparison-history or ranker copying. A separately supplied manual reference remains available without treating another theme's history as eligible evidence.

## 5. Regions, time and appearance locks

Region mode supports a click/box proposal, additive/subtractive brush correction and a mask overlay. Until an automatic model is installed, manual masks remain available with accurate capability wording. A generated selection is labelled **“Review selection”** until inspected. A tracked region exposes a timeline coverage bar and low-confidence markers; those markers are review prompts, not calibrated probabilities unless the model has been calibrated. Final export of a local grade requires the referenced mask's approved review state under document 06. Confidence must not secretly reduce grade opacity; it controls review prompts and eligibility.

The user can set an in/out range with handles or keyboard. Display timecodes are converted to exact source-time ranges using document 06; the application never stores floating-point seconds as canonical time. A local instruction on a retimed host clip is disabled until the source-time mapping is valid.

V1 appearance locks preserve the selected region's complete RGB appearance from an identified baseline grade, as defined in document 06. The label is **“Keep this region unchanged”**, with the region and baseline shown. A request to preserve only hue or only brightness is not silently represented as an exact property-specific lock. The interface can offer the full-appearance lock or a supported grading constraint with an explicit distinction. Locks are visible in the inspector and included in proposals. A conflict produces **“This change conflicts with ‘Keep jacket unchanged’. Adjust the request or remove the lock.”** A lock is not secretly weakened to satisfy a more recent prompt.

## 6. Version history and asynchronous states

Drafts, applied versions and approved versions are distinct. Each version card can Preview, Compare, Apply or Approve. Applying a historical version uses its immutable recipe; editing it creates a new child. Undo/redo changes active pointers and creates appropriate history records; it does not rewrite an existing grade or preference event.

The UI maps the job protocol to understandable states: Queued, Analysing, Preparing preview, Ready, Cancelled, Failed and Outdated. Document 13 owns wire enum names. Each completion is bound to project revision, clip occurrence, base grade and theme version. On a stale completion, show **“A preview finished for an earlier edit.”** Actions are **“View separately”** and **“Dismiss”**; applying it requires a new validated command against the current state.

Cancellation stops future application of the job's output. A late worker response is not permission to restore it. A failed render retains the source and last good version. Jobs report phase/progress where known; an indeterminate spinner must not invent a percentage or completion time.

## 7. Error and capability copy

| Condition | Exact primary copy | Available recovery |
|---|---|---|
| No model configured | “Manual grading and saved themes are ready. Connect a model to use conversational grading.” | Manual controls; Settings. Development fake-planner mode visibly says “Recorded demo responses”. |
| Cloud unavailable | “The model is unavailable. Your edits are saved.” | Retry; continue manually; use cached recipes. No silent provider switch or extra upload. |
| Unknown colour interpretation | “Choose the source colour profile before grading.” | Inspect metadata; choose a supported verified profile; cancel. No automatic SDR assumption. |
| Unsupported Log/HDR/RAW | “This recording profile is not supported in this version.” | Explain supported input types; import an explicitly converted supported copy. |
| Missing media | “The source file is unavailable.” | Locate file; verify identity; browse existing previews. Do not export from a low-resolution preview without explicit preview-export choice. |
| Tracker uncertainty | “Review the selection at the marked times.” | Jump to markers; correct/retrack; narrow range; remove local adjustment. |
| Export failure | “Export did not finish. Your project is saved.” | Retry to new location; show error details. Incomplete files are not labelled completed. |
| Unsupported timeline element | “Some timeline elements need preparation before this round trip.” | Review each element; cancel; import a prepared supported duplicate. Never silently discard titles/retimes. |
| Theme mismatch | “This example belongs to a different theme.” | Keep separate; open the example's original theme. No cross-theme example-copy action is offered in v1. |

## 8. Keyboard and accessibility contract

Use native focus order and accessible names for all controls. Space toggles playback when focus is outside text inputs; left/right step presentation frames; I/O set range bounds; Escape exits selection or closes the topmost transient panel. Command-Z and Shift-Command-Z undo/redo. Command-Return submits a prompt. Keys 1–3 preview candidates only when the candidate tray owns focus; they do not approve or teach a theme. Keyboard actions are listed in menus and can be remapped where conflicts arise.

The comparison divider is keyboard adjustable and exposes its percentage. Masks have named targets, textual state and high-contrast outlines; red/green colour alone cannot convey acceptance or failure. VoiceOver announces the selected clip, source time, applied version and scope when context changes, with throttled progress updates. Respect Reduce Motion and system text scaling. A region can be selected from a named region list. The manual mask Box tool offers a percentage slider for each edge so a creator can set a rectangle without a pointer. Cancel returns to the earlier draft. The box is bound to the paused source frame and the current coverage operation. Destructive project deletion is separate from reversible grade changes.

## 9. Commands and evidence mapping

The native coordinator owns writes. UI actions use `CommitManualGrade`, `MaterializeProposalCandidates`, `ApplyGradeProposal`, `SelectGradeVersion`, `ApproveGradeVersion`, `RecordFeedback`, `RevokeFeedback`, `CreateThemeDraft`, `ActivateThemeVersion`, `PinProjectThemeVersion`, `RenameTheme`, `ArchiveTheme` and `DuplicateTheme` as appropriate; exact payloads are specified in documents 09 and 13. Feedback kinds are `user_utterance`, `candidate_selected`, `candidate_rejected`, `pairwise_judgment`, `grade_approved`, `theme_rule_confirmed` and `feedback_revoked`. The UI must not invent parallel event kinds. Use `RevokeFeedback` to append a revocation; an arbitrary `RecordFeedback` call is not a substitute for the revocation transaction.

Before presenting a comparison that can receive feedback, `MaterializeProposalCandidates` stores all validated candidates as immutable unapproved GradeVersions and returns the candidate-to-grade mapping. This internal step changes no working/accepted pointer, theme evidence or semantic project revision, and requires no user dialog. Pairwise feedback records the two resulting grade IDs, so an unselected candidate remains reproducible. Applying a candidate subsequently activates its materialized version through the current-context guards; materializing one sibling must not invalidate the others.

Every action carries actor, scope, theme context, project/clip context and an expected revision when mutating current state. A draft request may be planner-originated; an approval or confirmed theme rule must be user-originated. Candidate selection is audit context only. Only eligible explicit theme-scoped user evidence enters learning under document 07. Derived telemetry used for evaluation is local and separately versioned; it does not bypass learning eligibility.

## 10. End-to-end acceptance scenarios

**UX-01 — First still without credentials.** Given a supported tagged SDR image and no model, import and move exposure. The preview updates, Save creates a replayable version, and reopening reproduces the recipe. No network request occurs; no approval/preference event is fabricated.

**UX-02 — Reference-guided reel.** Import three supported clips, attach one reference, select palette and contrast, and request candidates. Each proposal identifies its base/theme version. Use for this shot invokes `ApplyGradeProposal`; it does not invoke theme learning. The other two clips remain unchanged until batch application is chosen.

**UX-03 — Conversational correction.** On an applied candidate say “Less orange, but keep the contrast.” Store `user_utterance` with shot scope and its context. The proposal changes only supported relevant operations, retains the prior version and shows the actual diff. An ambiguous target produces a clarification, not a guessed broader edit.

**UX-04 — Sky versus blue clothing.** Select the sky, review the mask and say “Darken this.” Apply region scope. A blue jacket outside the mask follows only the existing global grade. Acceptance requires mask coverage and leakage checks under documents 06/15, plus a correct source-time binding.

**UX-05 — Limited time range.** Select a face and a subrange. Apply an exposure adjustment. Frames outside the defined range retain the prior recipe result, subject to documented transition envelopes. Scrubbing backward and random-order rendering reproduce the same result.

**UX-06 — Approve without teaching.** Click Approve this grade on a shot. `ApproveGradeVersion` records user `grade_approved` with shot scope. It creates an approved version pointer but adds no theme example, preference pair or rule.

**UX-07 — Teach an approved example.** Click Remember this result for the active theme and review the source/result pair and future-proposals disclosure. Confirm Add to theme. Explicit theme-scoped `grade_approved` creates eligible evidence; the sequence constructs, validates and activates the candidate theme version, then updates this project's pin using committed receipts. A new proposal retrieves the added example when applicable, while accepted grades and other project pins remain unchanged. Inject a concurrent theme change between steps: the evidence survives, the pending-update banner identifies the actual pin, and retry cannot create a duplicate approval/example.

**UX-08 — Teach a comparative preference.** Compare two variants of the same frame with theme scope. Both candidates have already been materialized without applying or approving either. Choose Prefer B and optionally “A makes skin too orange”. Record `pairwise_judgment` with right preference and the exact left/right grade IDs. Any inferred rule remains proposed until `theme_rule_confirmed`; no rejection of all warm grades is inferred automatically.

**UX-09 — Reject both candidates.** Choose Neither works. Record the corresponding pairwise outcome, retain the prior applied grade and offer Refine direction. The ranker does not receive a made-up binary winner.

**UX-10 — Isolate themes.** Teach warmer highlights to “Summer” and switch a different project to “Noir”. Retrieval and ranking exclude Summer evidence before scoring. The user can verify provenance in the example list; no cross-theme changes appear.

**UX-11 — Roll back a theme.** Preview a newly learned version and prefer the older version. `PinProjectThemeVersion` changes this project's pin using the command's expected revision checks. A separate `ActivateThemeVersion` action can make the old version the theme's current default. Both immutable versions remain available, and old accepted grades render identically to their earlier pinned recipes.

**UX-12 — Overlapping jobs.** Submit A, then manually edit and submit B. Complete A after B. A is Outdated and cannot replace B. View separately remains possible; applying A requires an explicit fresh command and never erases the manual edit's history.

**UX-13 — Offline recovery.** Disconnect during optional cloud analysis. The job fails with the stated copy, edits remain durable, and manual grading/export continue. Reconnect and retry creates a new request linked to the original; duplicate late responses cannot double-apply.

**UX-14 — FCP round trip.** Import a supported FCPXML duplicate, review its preflight, grade and export rendered replacements plus a new timeline. The original timeline is retained. Unsupported elements block the affected round trip or require a documented prepared copy; they are not silently omitted. Return copy says “Graded media; underlying ThemeGrade controls remain in the project.”

**UX-15 — Source/profile repair.** Import unverified Log footage. No colour analysis or grading runs under an assumed SDR profile. After importing an explicitly converted supported source, the app creates a new asset identity and records provenance. Old cached proposals are invalidated rather than relabelled as correct.

**UX-16 — Revoke accidental learning.** Open theme evidence and revoke a mistaken confirmation. `RevokeFeedback` appends `feedback_revoked`; build a successor theme version from eligible evidence and activate/pin it explicitly as applicable. The historical theme remains replayable, while future learning excludes the revoked item. Other themes are unaffected.

## 11. Handoff and verification

UX automation must exercise the invariants above with deterministic workers before optional model tests. Screenshots validate composition, aspect ratios and readability; state assertions validate scope, immutable versions, stale jobs and keyboard accessibility. Acceptance evidence must include both the visible result and the coordinator's durable records. A successful-looking preview alone is insufficient for a learning or interoperability test.
