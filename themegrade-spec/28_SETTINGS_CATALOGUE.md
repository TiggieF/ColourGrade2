# ThemeGrade — Settings and Capability Catalogue

Planning revision 1.1.0, 25 November 2026. This is the implementation inventory for options in the v1 plan, the P5 host paths and the currently specified extensions. Domain documents own wire names, bounds and numerical behaviour. The labels in this catalogue describe product controls. Use existing domain fields and commands when implementing them.

## 1. Ownership and behaviour

| Owner | When a setting takes effect | Reset, reopen and portability |
|---|---|---|
| View/session | On the current view. A preview cache entry includes any display, purpose or resolution input that affects its pixels. | Reset the view without making a grade or evidence event. Reopen an existing project using valid view settings or the documented view default. |
| App/local preference | On subsequent local work or UI actions. The app can keep preferences per installation. | Restore local defaults without changing project files, theme evidence, grade hashes or an existing export snapshot. Keychain credentials have their own explicit removal action. |
| Asset/project | Source interpretation is recorded against an immutable source binding. An active project mapping, selected reference, instruction or theme-pin change uses its guarded command and invalidates affected context. | Reopen the saved binding and version. Portability follows 09. Bookmarks stay native; relink uses a full byte hash. |
| Theme/version | Theme metadata uses the metadata guard. Eligible rules, examples, revisions and rankers change through immutable theme versions. | Show active theme default and each project's pin separately. Rollback selects a prior version through the appropriate guarded command. |
| Recipe/version | Commit exact values after validating the whole recipe, including referenced artifacts, profiles and source time. | Resetting controls commits a new recipe when applied. Old values remain replayable. A temporary comparison/bypass view does not edit the saved recipe. |
| Job/snapshot | Resolve and freeze exact settings when planning or enqueueing; validate against the capabilities and guards that govern execution/apply. | Retry uses the recorded context when the job contract permits it. Rerunning with new settings is a new request/snapshot. Persist reproducible options without secret values or live system objects. |
| Capability/build | Fixed or derived by the validated engine, platform, dependency lock or policy. Display in diagnostics/preflight as relevant. | Unknown version or unsupported mode gives a specific reason. Capability probes and versioned changes govern enablement. |

Defaults marked **Proposed** fill product or presentation gaps for implementation review. **Explicit** means the user must make the indicated choice. **Derived** means resolve and display the actual value where useful. **Gated** means expose an enabled control only under its tested capability. Other defaults and bounds are sourced from the indicated contracts. Applicable controls reject invalid numeric or enum input through the domain validator. Preflight shows a disabled option's reason and an available supported route when useful.

The Settings view groups app preferences and policy in the main workspace. The viewer and inspector hold editing controls. Import, Export and Editor Exchange own decisions made for a particular asset or job. Theme management holds theme actions. Settings and About expose the build and capability summary. This routing keeps canonical recipe, feedback and export state in their existing owners.

## 2. Viewer, accessibility and local workflow

Owners and acceptance are in [03_UX_AND_WORKFLOWS.md](03_UX_AND_WORKFLOWS.md), [05_COLOR_ENGINE.md](05_COLOR_ENGINE.md), [12_PERFORMANCE_AND_RENDERING.md](12_PERFORMANCE_AND_RENDERING.md) and [14_QUALITY_AND_TEST_PLAN.md](14_QUALITY_AND_TEST_PLAN.md).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Workspace arrangement | **Proposed** use the layout and collapse order in 03; retain user-sized panels locally if implemented. | App/view, P0 shell and P1 full layout. Minimum supported window 1024 × 700 points. |
| Viewer source | **Proposed** current working grade; Original, Result or selected Reference. | View, P1. Original uses the declared display pipeline. Reference retains its own interpretation. |
| Zoom and aspect | **Proposed** Fit; 100% source inspection; mobile framing/safe area where applicable. | View, P1. Preserve source aspect and match comparison panes. Inspect full source pixels at 100%. |
| Before/after position | **Proposed** 50% divider; continuous keyboard/pointer adjustment within the view. | View, P1. Expose the percentage accessibly. Hold source sample, profile and display transform constant. |
| Proxy / source inspection | Default proxy long edge 1280; source inspection on explicit 100% request. | View/capability, P1/P2. Label proxy and stale previews. Under pressure reduce preview resolution under 12. |
| Preview view profile | `srgb_display_v1` when requested for preview; OS-managed display conversion. | View/build, P1. Preview cache identity includes view profile and display configuration. Export uses its frozen pipeline. |
| Mask overlay and safe-area guides | **Proposed** hide overlays outside their workflow; show named mask/review states and a user-controlled safe-area guide. | View, P1 guides/P3 masks. Overlays apply to the viewer. |
| Visual motion and text scaling | Follow system Reduce Motion and system text scaling. | App/view, P1. Verify fit, controls and focus with representative settings. |
| Shortcuts and remapping | Defaults in 03. Remap where conflicts arise. | App, P1, with playback/time navigation added in P2. Space/arrow shortcuts respect text focus. Candidate shortcuts preview only. |
| Playback and ranges | Play/pause, step one presentation frame, set in/out and inspect source time. | View/project, P2. Use the exact sample and half-open ranges. Persist only committed mapping/grade choices. |
| Diagnostics display | **Proposed** detailed measurements collapsed until requested. | View, P2. Distinguish grade clipping from source interpretation and expose source-aligned temporal diagnostics. |
| Language, accessibility appearance and theme | **Proposed** follow system appearance and accessibility settings; v1 starts with the supplied English product copy. | App, P1. Custom UI themes and additional localizations are unassigned extensions. |

## 3. Source, grading and reference controls

Owners are [05_COLOR_ENGINE.md](05_COLOR_ENGINE.md), [06_VIDEO_AND_MASKS.md](06_VIDEO_AND_MASKS.md), [08_AGENT_AND_MODEL_CONTRACTS.md](08_AGENT_AND_MODEL_CONTRACTS.md), [09_DATA_MODEL_AND_STORAGE.md](09_DATA_MODEL_AND_STORAGE.md) and [10_MEDIA_AND_EXPORT.md](10_MEDIA_AND_EXPORT.md).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Original storage | User-selected external reference; **explicit** managed copy. | Asset, P1. P2 bundles can include authorized source bytes. Cache cleanup preserves source data and required artifacts. |
| Input format | Probe file contents. Required still paths: PNG 8/16-bit, JPEG 8-bit RGB and supported TIFF 8/16-bit. Required video paths: SDR H.264 8-bit and ProRes 422/422 HQ. | Asset/build, P1/P2. SDR HEVC Main/Main10 **gated**. Profile, channels, scanning and resource constraints in 10 still apply. |
| Source colour interpretation | Use verified metadata when unambiguous. **Explicit** qualifying declaration if the media policy allows. | Asset, P0 contract/P1 still/P2 video. Allowed encoded profiles are declared sRGB and verified SDR Rec.709 under 05/10. Unknown/unsupported sources require a supported interpretation or a new converted source. |
| Working/input transform | `linear_rec709_d65`; derived range, matrix, clean aperture, pixel aspect, orientation, alpha and decode path. | Asset/build, P0–P2. Same bytes under a new interpretation invalidate dependent preview/analysis identities. Internal working profile is unavailable as an import choice. |
| Recipe output profile | **Proposed** use the supported source-appropriate profile for a new identity recipe, subject to format contracts. The recipe supports `srgb_display_v1` or `rec709_bt1886_zero_black_v1`. | Recipe, P0/P1. Exports needing another profile use the recorded conversion plan in 10. |
| Exposure | `0` EV; finite −4 to +4 stops. | Recipe, P0 exposure demo/P1 manual; P3 local where applicable. |
| Warmth | `0`; finite −1 to +1. | Recipe, P1. Normalized creative control. |
| Tint | `0`; finite −1 to +1. | Recipe, P1. Normalized creative control. |
| Contrast | `1`; finite 0.5 to 1.5. | Recipe, P1. Engine defines the pivot and mathematical meaning. |
| Tone curve | `[0, 0.25, 0.5, 0.75, 1]`; exactly five finite nondecreasing ordinates in [0,1]. | Recipe, P1. Fixed knot positions and endpoint behaviour under 05. |
| Split tone | Shadow and highlight vectors each `[0, 0, 0]`; finite components −0.1 to +0.1. | Recipe, P1. Engine owns weighting and range. |
| Saturation | `1`; finite 0 to 2. | Recipe, P1. Uses the declared luminance definition. |
| Adjustment draft, reset and bypass | Committed recipe until a gesture starts. Cancel draft, reset parameters to their identities, or compare in bypass. | View/recipe, P1. One commit per completed gesture. Applied reset creates a version. |
| Global LUT file/table | No LUT in the identity recipe. Accept one verified 3D `.cube` of size 17, 33 or 65, unit domain and declared sRGB-encoded input/output. | Recipe, P1. Pin canonical artifact digest. The engine uses trilinear, red-fastest data. Unsupported camera/shaper/1D LUTs fail admission. |
| Clarity | Off by default. **Make Clearer** measures blur and grain, then starts Sharpness at 100% and Texture at 50%, or 20% when the photo may show a face. | Recipe, still photos only. Optional `detail`; see [05 section 3.0](05_COLOR_ENGINE.md#30-photo-detail). Not in copied grades, styles or .cube files. |
| LUT strength | **Proposed** `1` when explicitly attached. Finite [0,1]; `0` bypasses the full LUT stage. | Recipe, P1. Separate from reference fit strength. |
| Reference source and frame | Initial selection null; explicitly saved empty selection valid. Attach a supported still or choose exact representative video frames. | Project, P1/P2. A selected reference records its own asset/interpretation; video binds index and source PTS. |
| Reference method | Baseline deterministic fit uses one selected reference against the resolved base; the P2 planner can use up to six selected reference frames. Replay of an approved result is a separate action. | Job/project, P1/P2. Keep the chosen frame and options in frozen context. |
| Calibrate Look | Automatic or Tonal palette. Strength, Colour and Tone start at 100%. Retain skin tones starts at zero. One protected sRGB swatch with adjustable tolerance and up to four paired colour guides. | Apply saves the resulting 33³ table and strength. The mix and guide pairs are session controls. Protection wins over guides and saved region locks apply last. |
| Local contrast | Off by default. Match estimates residual texture on aligned training blocks. Manual gains range from −65% to +85% across shadows, midtones and highlights. | Both calibration sheets. The optional LUT manifest 1.1.0 carries spatial detail and colour protection for whole-frame rendering. Remove local contrast leaves the colour fit intact and is undoable. |
| Calibrate Across Frames | Select two to five frames in one shot. Exposure starts on and white balance starts off. Measure a fixed patch or approved track. | The first selected frame anchors the interval. Review every selection after adjustments. Save one clip table with the lighting keys. |
| Find faces and people | On demand on a paused source frame. | The selected box becomes a draft. Check edges, save and approve before tracking. |
| Check colour drift | Choose the active reference, paused frame or a stable patch. Start with a colour distance of 4 in CIELAB a* and b* and an exposure tolerance of 0.25 stops. | Check up to 10,000 frames within a shot. Separate unverified matches from high drift and clipping. No grade changes. |
| Camera development | Highlight roll-off and shadow lift both start at 0% and go up to 100%. | Retain the chosen settings with an approved SDR rendition. Keep the original for redevelopment. |
| Reference facets | Default all six: `palette`, `exposure`, `contrast`, `shadow_depth`, `highlight_softness`, `saturation`. Any nonempty unique subset. | Project, P1. Palette → warmth/tint; shadow → curve y[1]; highlight → y[3]; remaining three → matching scalar. Automatic `skin_treatment` **gated**. |
| Reference strength | `1`; finite [0,1]. `0` reproduces the resolved base. | Project, P1. Unmapped parameters freeze. The global fitter rejects bases with local layers or locks. |
| Reference fitting policy | Derived 64×64 linear analysis, alpha threshold 0.99 and at least 1024 qualifying samples in each image. Search uses 5/9/17 probes per coordinate pass and at most 260 evaluations. | Build/job, P1. Only native-derived fit bounds may narrow the prescribed intervals while containing the base. Improvement below `1e-6` returns the base. |
| History and restore | Show working and accepted pointers. Preview, compare, apply, approve, undo and redo available for eligible versions. | Project, P0 save/reopen/P1 history. A historical edit creates a child. Apply uses the existing immutable version. |

## 3a. Storage and removal

Owners are [09_DATA_MODEL_AND_STORAGE.md](09_DATA_MODEL_AND_STORAGE.md) and [03_UX_AND_WORKFLOWS.md](03_UX_AND_WORKFLOWS.md).

| Control or value | Default and alternatives | Scope and constraints |
|---|---|---|
| Remove | One click for a photo or video, version, project, style, theme or taught example; ⌘⌫ removes the selected media. No confirmation. | Undo (⌘Z) and Recently Deleted put it back. Not for one clip of a project that follows a Final Cut timeline, and not for a theme a project uses. The current and original version always stay. |
| Recently Deleted | Kept 30 days, then deleted for good automatically (checked at most once a day). | **Empty Now** and deleting one item ask first, state the space freed and cannot be undone. Original files are never deleted. |
| Keep Only the Current Version | Keeps the current, original and approved versions. | Per photo, in the Versions menu. |
| Records of exports | Kept until cleared. | Settings → Storage → Clear. The exported files stay. |
| Copies of phone photos | Not made any more. | **Use My Originals…** replaces a 0.2 copy only when the original converts to the identical file. |
| Previews | Thumbnails at most 48 MB in memory, the least recently shown going first. | **Clear Previews** clears thumbnails, version pictures and video previews. |
| Weekly backup | On; keeps the last three, beside the library. | **Back Up Now**, **Restore…**, **Delete…**, and **File → Back Up Library…** for another disk. A restore takes effect at the next opening and keeps the replaced library. |
| Find Originals | On demand, one folder and its subfolders. | Matches by size, then whole-content SHA-256; skips packages, hidden files and the library. |
| Free space | Checked before importing several photos, exporting photos or exporting a video. | Refuses with the size needed and the space left. |

## 4. Scopes, themes and planning

Owners are [03_UX_AND_WORKFLOWS.md](03_UX_AND_WORKFLOWS.md), [07_THEME_MEMORY_AND_LEARNING.md](07_THEME_MEMORY_AND_LEARNING.md), [08_AGENT_AND_MODEL_CONTRACTS.md](08_AGENT_AND_MODEL_CONTRACTS.md), [13_API_AND_JOB_PROTOCOL.md](13_API_AND_JOB_PROTOCOL.md) and [22_SECURITY_PRIVACY_AND_PACKAGING.md](22_SECURITY_PRIVACY_AND_PACKAGING.md).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Theme selection and pin | One exact active theme/version per project. Choose or create an isolated theme. | Project, P1. A project pin change stales older context. Already accepted grades keep their own bound versions. |
| Theme management | Create, rename, archive/show archived and explicitly duplicate rules only. | Theme, P1. Archive changes visibility. Duplication creates independent theme and rule IDs with origin provenance. |
| Correction scope | `shot` when there is no region. Choose `region`, `shot`, `project` or `theme` when eligible. | Project/context, P1/P2; P3 region. Region requires a valid target/time; project shows affected shots; theme carries visible confirmation. |
| Candidate and comparison actions | Preview/apply; prefer A, prefer B, equal, neither or keep current. Optional reason for supported feedback. | Project/context, P1. Both versions already materialized. Keep current adds no pairwise judgment. |
| Recipe diff and explanations | On-demand show what changed, including measured differences and executed parameters. | View/context, P1/P2. Explanatory text has no effect on recipes, evidence or grading scope. |
| Grade approval and teaching | Ordinary approval is shot-scoped. **Explicit** theme Add action for an example or confirmed rule. | Project/theme, P1. Record actual events and preserve pending macro receipts across conflicts or restart. |
| Rule settings | Target, preference, applicability and allowed parameter constraint: equal/minimum/maximum. Conditions may include media kind, luminance class, profile and tags. | Theme, P1. Only confirmed rules enter an active version. Validate numeric bounds and surface contradictions by rule ID. |
| Evidence management | Inspect examples, rules, selection/history and provenance. Withdraw an example or rule from future versions (it can be put back from Recently Deleted), choose a prior pin or separately activate a valid theme version. | Theme/project, P1 views/P2 withdraw and rollback. Keep historical recipes and versions referentially intact. |
| Retrieval | Exact pinned-theme membership; at most three eligible examples. Explicit selected approved outcome gets priority. | Derived planner policy, P1. Descriptor, distance and tie-break rules are fixed in 07. Empty lookup permits manual reference or baseline. |
| Ranker | Initial state inactive. Activate for new proposals only through a validated successor version. | Theme/capability, P3 **gated**. Require the prescribed 8 source groups, 6 training/2 validation, 24 non-tie comparisons and held-out activation checks. Allow inactive retrieval fallback. |
| Ranker training policy | Fixed 32-feature float64 model with regularization 0.01, split seed 1729, up to 4096 eligible comparisons. Activation minimum accuracy 0.60 and required log-loss improvement of 0.02 over the constant predictor. | Build/job, P3. The full activation criteria, including incumbent comparison and regression checks, are in 07. These values are versioned policy. |
| Comparison prompting | User can decline. Default visible set is the best retrieved candidate and up to two alternatives; at most two comparison requests per editing turn. | Job policy, P3; candidate tray P1. Skip records no preference. Pool and thresholds in 07 are algorithm settings. |
| Model mode | Local/manual baseline. Recorded planner only in explicitly labelled development/test paths. Remote planning stays off until configured and enabled. | App/capability, P0 recorded/P2 cloud. Replay renders saved artifacts locally. |
| Global/provider/project policy | Global enable plus project permission plus explicit Generate/Revise action. **Proposed** new projects default to cloud disallowed until set for the project. Imported bundles cannot enable cloud. | App/project, P2. Offline switch prevents new requests and cancels queued cloud work under 22. |
| Provider and model configuration | First registered adapter `anthropic_messages_v1`; model ID explicitly configured. Registry pins adapter/API and records configured/resolved identity. | App/capability, P2 **gated**. Show disclosure and run valid vision/tool probe before live use. Provider endpoint is adapter-owned. |
| Credential | **Explicit** add/remove in the native provider setup. | Keychain, P2. Never bind a key to portable settings or worker inputs. |
| Request budget | Defaults: 3 candidates, 32 edits/candidate, 4096 output tokens, 60,000 ms wall time. Explicit user budget may lower them. | Settings/job, P2. Freeze limits per request. Adapter error handling/remaining deadline govern retries. |
| Request image budget and disclosure | At most 14 images, long edge ≤1024 pixels. Up to 8 source frames, 3 explicit references and 3 eligible example pairs subject to the shared slot cap. | Derived provider policy, P2. Include required source/reference inputs and only whole optional pairs. Show actual included derivatives and context categories. |

## 5. Video, local changes and tracking

Owners are [05_COLOR_ENGINE.md](05_COLOR_ENGINE.md), [06_VIDEO_AND_MASKS.md](06_VIDEO_AND_MASKS.md), [10_MEDIA_AND_EXPORT.md](10_MEDIA_AND_EXPORT.md) and [12_PERFORMANCE_AND_RENDERING.md](12_PERFORMANCE_AND_RENDERING.md).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Source occurrence and mapping | 1× baseline; select occurrence and exact trim. | Project, P2. Positive rate 1/4–4 and freeze are represented but **gated**. Reverse, variable rate and frame synthesis are deferred. |
| Shot map | Deterministic proposed cuts; manual insert, delete or merge. | Project/artifact, P2. Version marks; dependent analyses refresh. |
| Representative samples | Quantiles `{0, 0.25, 0.5, 0.75, 1}` with duplicate removal; 96-frame asset budget with batching. | Derived analysis policy, P2. User-selected reference frames and correction anchors bind to their own job. |
| Scene group | Manual approval, choose reference shot and a representative frame for each member. | Project, P2. Keep groups intentional and preserve independent occurrence bindings. |
| Group exposure matching | **Explicit** enable; derived correction clamped to ±0.75 EV and quantized to 1/24 EV. | Project/recipe, P2. Ineligible source measurements or out-of-range final exposure yield review/warnings per 06. |
| Keyframe interpolation | Per-shot compile uses `hold`. Valid authored transitions use `hold` or `linear`. | Recipe, P2 global/P3 local. Complete OpsV1, exact PTS and deterministic behaviour at boundaries; terminate interpolation at cuts under 06. |
| Region selection | Manual polygon/box/brush with additive/subtractive corrections. Optional model click/box suggestions **gated**. | Mask artifact, P3. Coordinates use the orientation-normalized source. |
| Mask feather | **Proposed** 0 px for new manual masks; valid radius [0,32] in mask pixels. | Mask revision, P3. Store the processed plane and parameters. Map the overlay through the recorded view-to-source transform. |
| Mask tracking and anchor | Manual anchor path. Every build includes the pinned `farneback_v1` worker. Optional `sam2_adapter` **gated**. | Analysis job/artifact, P3. Correct anchors, explicitly mark invisibility or restrict source range. Store immutable revision and provenance. |
| Tracking review | `proposed`, `needs_review`, `approved`, `rejected`; individual sample visibility `visible`, `invisible`, `unknown`. | Mask revision, P3. Review exact span; final export requires approved coverage. Confidence is a diagnostic. |
| Local layer enable/range | Select a validated mask revision and exact half-open range. A layer is inactive outside its range. | Recipe, P3. Range and keyframe edits create new versions; scope remains explicit. |
| Local layer opacity/order | **Proposed** initial 1; finite [0,1]. Apply in explicit array order. | Recipe, P3. Uses full OpsV1. LUT is global only. |
| Appearance lock | **Explicit** select mask, range and compatible baseline ancestor; `restore_baseline`. | Recipe, P3. Full RGB at full coverage, with feather blending. Resolve incompatible overlap through explicit revision/unlock; strength is fixed by coverage. |
| Tracking and shot thresholds | Detector threshold 0.50 and flash threshold 0.10 under 06; tracking review confidence 0.80, area change >2×, centroid >0.15 image diagonal, checkpoint every 150 frames. | Build/analysis policy, P2/P3. Record adapter/build and thresholds in reproducibility evidence. |

## 6. Export, bundles and editor exchange

Owners are [05_COLOR_ENGINE.md](05_COLOR_ENGINE.md), [09_DATA_MODEL_AND_STORAGE.md](09_DATA_MODEL_AND_STORAGE.md), [10_MEDIA_AND_EXPORT.md](10_MEDIA_AND_EXPORT.md) and [11_EDITOR_INTEGRATIONS.md](11_EDITOR_INTEGRATIONS.md). Show resolved format, profile, dimensions, timing, audio, handles, capabilities and destination in preflight as applicable.

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Still output preset | **Proposed** choose PNG16 initially. `still_png16_srgb` is 16-bit RGB/RGBA; `still_jpeg_srgb` is 8-bit JPEG quality 0.95. | Job, P1. Use embedded sRGB and correct alpha policy. |
| Video output preset | **Explicit** `master_prores422hq_709`, `review_h264_709` or `review_hevc_709`. | Job, P2. Master: MOV, 10-bit 4:2:2, PCM when used. Review: MP4, H.264 High 8-bit 4:2:0, AAC-LC when used. HEVC: MP4, Main 10 4:2:0 at about 0.07 bits per pixel per frame. Native capability self-test required, one file per preset. |
| Output dimensions and resize | Still/master retain size by default; review fits 1920×1080 landscape or 1080×1920 portrait box with no upscale. Permit supported declared downsize. | Job, P1/P2. Resolve `none` or `box_area_linear`, clean aperture and encoded size. Preserve aspect and use linear box-area sampling. |
| Photo size (N33) | **Settings → Export → Size**: full (default), web 2048 long edge, Instagram 1080 wide, YouTube thumbnail 1280 wide, 4K 3840 long edge. Never enlarges. | User preference `exportPhotoSize`, P1. Area-averaged, then a light unsharp mask; the receipt records the size and the encoded dimensions. |
| Photo details (N33) | Date, camera, lens, artist and copyright are kept. **Include Location** off by default. | User preference `exportIncludesLocation`, P1. GPS and IPTC place fields only when on; orientation written as 1; the receipt says which. |
| Padding | `none` unless explicitly selecting permitted `edge_to_even` padding. | Job, P2. Record unpadded clean aperture and final encoded dimensions. |
| Alpha and background | PNG preserves alpha when present. JPEG and video are opaque; **explicit** working-linear RGB background [0,1] per component when needed. | Job, P1/P2. Reject transparency without an eligible policy. |
| Output transform | Preset profile and frozen record; explicit 05/10 conversion plan when recipe encoding differs or mixed profiles need one timeline output. | Job, P1/P2. sRGB for stills; defined Rec.709 treatment/tags for video. Transform once from final working-linear and record provenance. |
| Timing mode and frame rate | **Proposed** family default `preserve_source_timing` where the selected preset/path supports it; `cfr_sample_hold` needs an explicit positive rational output rate. | Job, P2. Show whether samples can duplicate/drop. Respect host project constraints. |
| Audio | **Proposed** `preserve_programme` for supported available audio; explicit `omit` for video-only when an existing programme is present. | Job, P2. Preserve mono/stereo and 44.1/48 kHz. Master PCM 24-bit; review AAC-LC 96 kbit/s mono or 192 kbit/s stereo. Unsupported layout or mixed rates follow 10. |
| Encoder controls | Derived codec, depth, chroma, rate, GOP, tags and allowed platform encoder settings. | Job/build, P1/P2. Pin encoder record digest. H.264 bitrate/GOP and ProRes GOP derive from 10. Raw controls stay build-owned. |
| LUT export and size | `lut_cube_global`: the colours of a grade or style as one `.cube` file. The app says what it leaves out and how close it is. 33 points a side, or 65 when the grade needs them. | Job, P1. Rules in 05, section 8. |
| Destination, output selection and cancellation | **Explicit** native destination and bound grade/occurrence selection. Cancel before publication is available. | Job, P1–P4. Reserve unique output and refuse aliases. Validate reopened output before atomic completion. |
| Export source availability | Reverify original/dependency hashes. Relink a missing source or pick another eligible job. | Job, P1–P4. Cached preview can be browsed; any preview-only export would need a separately defined and expressly chosen capability. |
| Handles and timecode | Finished master defaults to zero handles. Editor handoff requests 1 s each side by default, clipped to media. | Job, P2 snapshot/P4 host exchange. Record requested and supplied ranges. Preserve supported timecode or disclose mapping/limitation. |
| Bundle media policy and size | Choose `linked` or `include_sources`. **Proposed** default linked with explicit include choice. Declared size limit defaults to 50 GiB. | Job, P2/P4. List media and size, verify all durable dependencies and relink originals by SHA-256. |
| Bundle conflicts and compatibility | Import validated entities; block differing bytes for existing immutable IDs. Separate import-as-copy remains optional under 09. | Project/job, P2/P4. Validate old engine requirements, bounds and object closure before publication. |
| Final Cut import and return | Explicit project selection and preflight; `fcpxml_1_10_cuts_v1` only. `editor_prores_replacements` returns a duplicate with per-occurrence media. | Job/capability, P4. Choose supported embedded audio preservation where applicable; connected audio and unsupported items follow 11. |
| Resolve interchange | Rendered media or manifest-bound compatible global LUT. | Job/capability, P4. Verify actual supported host settings and profile placement. |
| Editable effect and Workflow Extension | Separate per-host FxPlug/OFX effect capability. Optional FCP Workflow Extension convenience path. | Host/capability, P5. Bind profile, time, transforms and artifact dependencies from the shared contract. |

## 7. Privacy, resources and technical policy

Owners are [09_DATA_MODEL_AND_STORAGE.md](09_DATA_MODEL_AND_STORAGE.md), [10_MEDIA_AND_EXPORT.md](10_MEDIA_AND_EXPORT.md), [12_PERFORMANCE_AND_RENDERING.md](12_PERFORMANCE_AND_RENDERING.md), [13_API_AND_JOB_PROTOCOL.md](13_API_AND_JOB_PROTOCOL.md), [21_DEPENDENCIES_AND_LICENSES.md](21_DEPENDENCIES_AND_LICENSES.md), [22_SECURITY_PRIVACY_AND_PACKAGING.md](22_SECURITY_PRIVACY_AND_PACKAGING.md) and [23_RELEASE_GATES.md](23_RELEASE_GATES.md).

| Control or value | Default and alternatives | Scope, first stage and constraints |
|---|---|---|
| Backend | CPU reference at P0. **Proposed** prefer validated Metal at P1 when available with recorded CPU fallback. Force backend in test/diagnostic profiles for parity work. | Build/diagnostics. Record actual path and numerical mode. |
| Cache controls | Disk previews default capped at 10 GiB; explicit clear previews. | App, P1. Report preview usage separately from durable artifacts and active staging. Eviction must respect export reserves and dependency retention. |
| Hardware memory budget | Native min(4 GiB, 25% RAM); GPU min(2 GiB, 12.5%) within unified memory; worker min(2 GiB, 15%). | Build/scheduler, P0–P3. Soft budgets, measured in target profile. |
| Job staging/frame pool | Default 4 GiB staging per job, 512 MiB per derivative initially; at most 3 full working frames per active rendering pipeline. | Build/scheduler, P0–P2. Configure budgets before job creation, enforce global admission and validate disk before work. |
| Worker transport and scheduling | Private framed JSON-RPC, 8192-byte header, 8 MiB body, 5 s negotiation deadline. Default one heavy Python computation, one video export, up to two decode streams, newest preview per viewport. | Build/scheduler, P0–P2. Bounded queues, progress throttled at 10 Hz per job. Record configuration and effective concurrency in run evidence. |
| Recipe execution limits | 8 locals, 4 locks, 10,000 control keyframes, 128 distinct recipe dependencies; baseline depth 16. | Capability, P3. Count the closure under 08/12. Reject over-budget plans before expensive work. |
| Media resource limits | Stills ≤100 MP/32,768 pixels per dimension. Video ≤4096×2160 or 2160×4096, ≤60 nominal fps, ≤30 min/source, ≤60 min/assembled export. | Capability, P1/P2. Exact format/profile support is enumerated in 10. Probe-gated SDR HEVC; excluded paths remain explicit. |
| Tracker work limits | At most 120 source seconds and 7200 presentation samples per job. | Build/scheduler, P3. Longer ranges use bounded jobs with verified boundary anchors. |
| Deferred analysis and pressure | Prioritize interactive use and evict/pause/reduce optional preview work according to 12. | Build/scheduler, P1–P3. Export uses pinned precision and masks. |
| Local diagnostics | Redacted, local rotating logs; seven-day default and up to 20 MiB per worker stream. | Build/app, P0/P4. Explicit diagnostic export with preview; omit prompts, media, full paths and credentials by default. |
| Automatic upload/sharing | Off by product policy. Cloud planning follows its separately configured provider/project controls. | Build/app, P2/P4. Diagnostics, social publishing and whole-media transfer are excluded from automatic flows. |
| Deletion and retention | Explicit project delete with source retention by default; separately choose deletion of listed managed copies. | App/project, P4. External originals stay user-owned. Feedback revocation follows theme rules; privacy purge needs a distinct defined workflow. |
| Runtime/locks | Inspect app build, deployment target, schema/engine, ABI, helper, adapters, codecs, host probes, dependency locks and actual capability status. | Build/diagnostics, P0 records/P4 release. Component versions are pinned in the build/evidence, rather than settings editable by a provider or bundle. |
| Updates/migration | Manual app replacement acceptable for v1. Validated consistent backup and recovery for schema migrations. | Build/app, P4. Newer incompatible schemas use read-only access with an explanation under 09. |

## 8. Deferred settings by capability

The first three families have [opt-in development controls](../docs/archive/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs). Their defaults for release remain deferred until each capability has versioned settings, bounds, tests and replay semantics. See [25_ADVANCED_EXTENSIONS.md](25_ADVANCED_EXTENSIONS.md).

| Area | Settings to specify at its gate |
|---|---|
| Adaptive lighting | Off by default. Measure a stable patch or an approved track. Correct a subject separately before the creative grade and optionally adapt a disjoint background patch. One curve is solved for each uninterrupted stretch. Steadiness runs from 0, Responsive, to 1, Steady, with 0.5 as the default. Preserve anchors, intentional ranges and pins. Review uncertain frames. |
| Camera Log and wide gamut | Per-input camera, curve, gamut, range and conversion status. Verified transform/config digest, scene/display order and working space, precision, chart and export/reimport validation. |
| RAW photo and video development | Separate decoder capabilities. Pin per-input decoder build, sensor interpretation, white balance, exposure, highlight handling and rendering. Show the approved reference view, video metadata changes and proxy status. |
| HDR deliverables | PQ/HLG and supported metadata/profile variants; reference white and mastering peak; gamut/tone mapping; conversion and SDR preview behaviour; format-specific tags. |
| Texture, halation, glow and dither | Grain seed, source-pixel size, amount, colour/mono mode, response, temporal sampling and algorithm. Halation threshold domain, radius/kernel, RGB weighting, intensity/blend and tile halo. Dither needs its own deterministic contract. |
| Learned reference and segmentation | Checkpoint/build/license, supported prompts and profiles, resource cap, artifact outputs and fallback. A paired-mask reference adapter owns any automatic skin-treatment controls. |
| Local VLM or additional provider | Registry, model/checkpoint, compute and memory profile, context limits, permissions and capability proof. A possible network research worker needs a separate transport and trust design. |
| Wider retiming or editor interchange | Supported mapping/frame policy, audio conformance, editor/profile versions, transform/crop semantics, fallback and host proof. |
| Windows and additional editors | Platform media/GPU/backend capabilities, secret storage, native UI, portable bundle relinking, installer and actual host matrix. |
| Collaboration or SaaS | Account/team ownership, access roles, sharing/upload scope, budgets, retention/deletion, encryption and version conflict handling. |

## 9. Settings acceptance cases

| Case | Expected behaviour and phase evidence |
|---|---|
| New offline workspace | P0/P1. Generated/native still opens, default controls evaluate to the identity recipe, and manual work does not require Keychain or network access. |
| Preference reset during editing | P1. Changing layout, system accessibility and cache settings has no effect on saved recipe hashes, grade pointers or feedback eligibility. |
| Editing setting versus view setting | P1. A committed exposure change produces a child version. Cancelling a draft or moving the compare divider preserves the saved version. See T-REPRO-01 and T-UI-01. |
| Reference options versus a running proposal | P1/P2. Changing a selected frame, facet or strength creates an immutable selection and stales the old apply path. Strength zero reproduces the base; absent/unsupported facets use their documented validation. See T-LEARN-04 and T-IPC-04. |
| Project policy and disclosure | P2. Global enablement alone is insufficient; an out-of-policy request never leaves the app. Turning off cloud leaves offline grade/replay/export available. Imported bundles preserve local policy. See T-SEC-01. |
| Export settings frozen | P1/P2. Preflight resolves dimensions, profile, audio, rate, encoder and output purpose. Changing them after enqueue does not affect the original snapshot or output. See T-MEDIA-05/06. |
| Local mask and lock settings | P3. Feather or approved mask revision change produces a new artifact and grade binding. An unreviewed span cannot enter the final queue and a valid lock restores full-coverage pixels. See T-COLOR-08 and T-VIDEO-06. |
| Versioned capability changes | P4/P5. Changing OS/host/build triggers required revalidation. Unsupported options state their reason and an eligible fallback. Saved grades keep pinned semantics until the compatible runtime is available. See T-PACK-03 and T-INTEG-02/03/04. |
