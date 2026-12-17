# ThemeGrade — Video Timing, Shot Consistency, Masks and Appearance Locks

Version: 1.0.0-spec. Normative for P2–P5; timing structures begin in P0.

The development app can compile reviewed lighting corrections into existing operations. [Adaptive lighting](../docs/archive/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes) explains which shot, mask and grade combinations can be represented. A pin retains that frame’s saved appearance, including any pre-existing lighting changes. Stabilising a subject against one anchor is a separate, explicit operation.

## 1. Required invariants

A source asset, a decoded presentation frame, a timeline occurrence and a grade version are different identities. A repeated source clip MUST be allowed to carry different grades in different timeline occurrences. Tracking follows source presentation time, not frame-request order or the position of a host playhead.

All analysis completes into immutable artifacts before those artifacts are used by a final render. A render callback MUST NOT advance an optical-flow tracker, call a VLM, revise a mask, access the canonical database for mutations, or depend on the frame rendered immediately before it.

A still uses one logical source sample at time {ticks:"0",timescale:1}, covering [0,1). This convention is for contract reuse and does not imply a one-second still export.

## 2. Exact time and frame selection

### 2.1 Wire representation

Time is {ticks:"<signed int64 decimal>",timescale:<positive int32>}. Timescales MUST be <=2147483647. Ticks MUST be within the signed 64-bit range. Decimal strings prohibit a leading plus, leading zeroes except "0", exponent notation and "-0". Time ranges contain start and end and are half-open [start,end), with end greater than start.

Durable frame rates contain numerator and denominator, both positive integers, stored in lowest terms. A nominal frame rate does not replace the actual presentation timestamps of variable-frame-rate media. Frame counts, sizes and sample indices are integers; no durable timestamp uses float seconds.

Each source video has a FrameIndex artifact containing, for every displayed video sample:

~~~
sample_index: zero-based increasing integer
pts: Time
duration: positive Time
decode_sample_reference: decoder-owned stable reference
is_sync_sample: boolean
~~~

Presentation order MUST have strictly increasing PTS. In the supported continuous-stream profile, adjacent presentation intervals must abut exactly; overlaps are invalid and discontinuities require an explicit gap representation or rejection. Duplicate or nonmonotone displayed timestamps require a validated normalization adapter or fail E_UNSUPPORTED_MEDIA. Decode order may differ from presentation order because of codec reordering. The final sample's end MUST be known from validated container/sample duration information; guessing it from average FPS is forbidden.

### 2.2 Arithmetic and canonicalization

Compare a/b and c/d using checked cross multiplication, never converted float seconds. Reduce fractions by their greatest common divisor before serialization when the resulting time remains representable. Internal arithmetic MUST use checked wide integers; any result that cannot be represented in the durable form fails E_RESOURCE_LIMIT with a time-overflow detail.

A presentation request at source time t selects the unique sample whose [pts,pts+duration) contains t. Exact sample boundaries select the later sample. After selection, evaluate colour keyframes and masks at that selected sample's PTS, not at an arbitrary time between samples. Thus a held source frame retains one source-time grade. A genuine media gap has no sample and is not filled by silently duplicating a previous frame. The requesting timeline must explicitly represent a gap or the render fails E_UNSUPPORTED_MEDIA.

### 2.3 Timeline mapping

A TimeMap contains ordered, nonoverlapping timeline segments. Each segment records timeline_range, source_start, rate_numerator and rate_denominator. Within a segment:

~~~
source_time = source_start
            + (timeline_time - timeline_range.start)
              * rate_numerator / rate_denominator
~~~

The baseline native player/exporter accepts rate=1. The contract also represents a positive constant rate in [1/4,4] or a zero-rate freeze, but these modes require their explicit capability flags and tests before exposure in the UI. Reverse, variable-speed curves and optical-flow frame synthesis are not v1.0 capabilities.

A zero-rate segment repeatedly selects the same source sample and the same source mask. A positive rate uses the containing-source-sample rule; frame blending and invented intermediate motion are forbidden unless a future named resampling mode is selected. Audio time-stretch is a separate unsupported baseline capability: a native retimed video export with audio is rejected unless the audio has been supplied already conformed.

FCPXML v1.0 supports only the tested 1x subset in 11_EDITOR_INTEGRATIONS.md. Unsupported retimes use a clearly declared pre-rendered handoff, not an approximate timestamp conversion.

## 3. Shot segmentation and representative frames

### 3.1 Baseline cut detector

P2 uses a reproducible inexpensive detector; a learned detector is optional.

1. For every presentation frame, form a 160 by 90 linear-light box-area proxy, preserving the full image with letterboxing only in the analysis raster. Exclude letterbox pixels from statistics.
2. Encode valid pixels as sRGB and build an 8 by 8 by 8 RGB histogram. Assign each channel to min(floor(8*value),7). Normalize by included pixel count.
3. Compute distance D(t)=0.5*sum(abs(H(t)-H(t-1))).
4. Mark a candidate cut at the later frame's PTS when D(t)>=0.50.
5. For a one-frame flash candidate, if both adjacent distances are >=0.50 but distance between H(t-1) and H(t+1) is <0.10, record a flash event and suppress those two automatic cuts.
6. Otherwise retain the cut. Do not smooth across it. The start of the asset and the final sample end bound the complete shot partition.

The app MUST allow manual cut insertion, deletion and merge. Dissolves, wipes, extreme camera moves and strobe footage can confuse histogram detection. Detector output is a proposal with reviewable boundaries, not an asserted ground truth. A detector version or user edit creates a new ShotMap artifact and invalidates dependent analysis.

Representative source samples are selected at indices floor(q*(n-1)) for q in {0,0.25,0.5,0.75,1} within each shot, with duplicates removed. A global analysis budget of 96 frames per asset is allocated by first taking one midpoint per shot; if shots exceed 96, process them in separate batches rather than dropping shots. Additional samples are added round-robin in the listed q order. Requested user regions and correction anchors are always included in their own analysis job.

### 3.2 Scene groups and matching

A scene group is an explicitly approved set of shots intended to share a look. The application MAY suggest groups but MUST preserve the distinction between a suggestion and an approved group. Separate day/night scenes are not automatically equalized.

All shots initially share the selected theme's creative recipe with no frame-dependent changes. When the user enables group exposure matching, select one approved reference shot and one approved representative frame per member. Compute median linear luminance from opaque samples after the source interpretation and before the creative grade:

~~~
delta_ev = clamp(log2(max(Y_reference,1e-4)
                     / max(Y_member,1e-4)), -0.75, 0.75)
delta_ev = round_half_away_from_zero(delta_ev * 24) / 24
~~~

Add delta_ev to the base exposure value and verify the final value remains within [-4,4]. If the bound would be exceeded, return a proposal warning and do not silently change the requested creative base. The resulting complete OpsV1 is stored per shot; the matching metadata records its derivation outside the pixel recipe.

A reference with median below 1e-4, more than 20% source-range clipping, or fewer than 1024 valid analysis samples is ineligible for automatic matching. This strategy compensates gross shot brightness; it does not infer lighting intent or promise camera matching. White balance and creative colour remain stable unless the user accepts a separate proposal.

Per-shot looks are persisted inside the occurrence's RecipeV1, not in an unrecorded renderer side table. Compile the complete shot partition into global_keyframes: one complete OpsV1 anchor at each covered shot's first source PTS, with outgoing interpolation hold. A shot-scoped edit changes only that shot's anchors. At its end, if another covered source sample follows, insert/retain a full baseline OpsV1 anchor to restore the next shot. At an occurrence-range boundary, add a baseline restoration anchor when handles or other covered ranges continue beyond the edited scope. Before the first anchor, global_ops remains the baseline; after the final anchor, the last full value holds.

If a scoped edit intersects an existing linear keyframe interval, preserve the pre-edit function on all unaffected source samples. Insert an anchor at the last sample before the new discontinuity, with the old function evaluated at that PTS and outgoing hold, then insert the changed anchor at the scope start. Restore the old function at the first sample outside the scope and retain subsequent original anchors. This construction is exact on the selected source-sample grid and avoids altering earlier samples by interpolating toward a changed endpoint. The compiler compares evaluated control states at every unaffected covered source sample before committing; identical states plus unchanged dependencies establish that outside-scope pixels remain unchanged without rerendering an entire long clip. Cuts always terminate interpolation. No additional shot-to-grade binding is required in ExportSnapshotV1.

Within a shot, automatic per-frame regrading is disabled in v1.0. User-approved parameter keyframes are permitted. A future exposure-adaptation algorithm must be separately versioned, precomputed and tested against deliberate lighting changes. [Match Look Stage 7](../docs/archive/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes) proposes separate exposure and white-balance controls with reviewed anchors and exclusions.

## 4. Masks and coordinate systems

### 4.1 Geometry

All stored masks use orientation-normalized source coordinates:

- Origin is the top-left.
- x and y increase rightward and downward.
- Source extent is [0,1] by [0,1].
- Source pixel (i,j) is sampled at ((i+0.5)/W,(j+0.5)/H).
- Rotation/mirroring metadata is resolved before these coordinates are defined.
- A mask never uses the dimensions of a letterboxed player window.

The project stores the exact affine transform from displayed preview to normalized source coordinates. Clicks outside the displayed source extent are rejected. Cropping or resizing in a host requires a declared transform. An unknown host transform fails closed for local edits rather than applying an offset mask.

Masks are scalar coverage, not alpha replacement or semantic truth. Zero means no local effect; one means full local effect. The source image's alpha remains unchanged.

### 4.2 Mask artifact

A MaskBundle manifest contains schema_version, source_asset_id, source_media_digest, source timing digest, orientation transform digest, track ID, revision ID, mask dimensions, creation method/version, review state and an ordered list of sample entries. For video, the source timing digest is the exact FrameIndex.

Each entry records sample_index, exact PTS, mask_blob_sha256, confidence_blob_sha256, frame_confidence, visibility_state and anchor provenance. Mask planes are tightly packed little-endian uint16, row-major, top-left. Coverage = integer/65535. Confidence planes use the same layout. A plane digest identifies its exact bytes. The bundle digest identifies canonical manifest bytes, which transitively bind every plane.

The exact manifest keys are schema_version, source_asset_id, source_media_digest, frame_index_digest, orientation_transform_digest, mask_track_id, revision_id, width, height, creation_method, creation_version, feather_radius_px, worker_build_digest, adapter_config_digest, model_weights_digest, review_state and samples. All are required; model_weights_digest is null for the non-model path. Creation method is manual, farneback_v1 or sam2_adapter; creation_version is a nonempty string of at most 128 characters. Digest fields are lowercase SHA-256. IDs are UUIDv7. Review states are defined in section 8.

Each samples entry has exactly sample_index, pts, mask_blob_sha256, confidence_blob_sha256, frame_confidence, visibility_state and anchor_provenance. Frame confidence is finite in [0,1]. Visibility is visible, invisible or unknown. Anchor provenance has kind (manual_anchor, propagated or explicit_invisible), anchor_sample_indices (an ascending array of nonnegative integers), direction (none, forward or backward) and review_event_id (UUIDv7 or null). A manual anchor lists its own index and direction none; a propagated frame lists its contributing approved anchor index; an invisible entry lists the user-approved interval anchors and direction none.

review_event_id references a native ProjectEvent with event_type MaskRevisionReviewed, not a preference FeedbackEvent. Its payload records the reviewed prior revision digest, resulting approved manifest digest, exact source interval, user and time provenance. Mask review alone never updates theme preferences. Approval creates a new immutable manifest/revision with the approved state and review-event reference while reusing unchanged plane blobs. The coordinator atomically binds any newly approved grade to the approved mask digest. It never edits an existing manifest in place.

The mask raster's longest dimension is at most 512 in baseline tracking, with the other dimension chosen to preserve source aspect ratio and rounded to the nearest positive integer. A higher-resolution user correction may opt into a separate bundle up to source resolution if the declared disk budget permits it. Dimensions cannot change within a bundle.

A renderer samples masks bilinearly. For normalized coordinate x, texel coordinate is x*mask_width-0.5, and similarly for y. Clamp texel indices to the edge for coordinates inside [0,1]; coordinates outside that interval return zero. There is no temporal interpolation between mask frames: select the mask for the selected source sample. Every requested source sample MUST have an entry, including explicitly invisible entries with zero coverage.

### Static still regions

A native still mask binds sample index zero to the still occurrence's saved mapping start. For this one-sample timing contract, the existing `frame_index_digest` key in the mask and review records contains the immutable still clip-mapping artefact digest. The still source record keeps its normal media kind and has no video frame index. Native still masks are manual, cover the complete still occurrence, and use the same review, coverage and appearance-lock ancestry validation as video.

A still region match renders the current grade into working linear for analysis, samples the two chosen oriented rectangles, and proposes one local layer of bounded controls on the reviewed source mask. A video region match samples the selected frame inside an approved source mask and derives one saved local grade for that mask's reviewed interval. Candidate scope and materialisation authenticate the reviewed mask and base grade. The current grade changes on Apply. PNG/JPEG or ProRes export freezes the exact reviewed masks, baseline recipes and LUT dependencies used by the saved grade.

### 4.3 Feathering and opacity

Opacity belongs to the local layer and is a finite scalar in [0,1]. Feathering belongs to the immutable mask revision, so preview and export cannot disagree about an unsaved UI radius.

The baseline mask editor supports Gaussian feathering with a declared radius r in mask pixels, r in [0,32]. At r=0, do nothing. Otherwise sigma=r/3, kernel radius=ceil(r), and kernel weights are exp(-k*k/(2*sigma*sigma)), normalized to sum to one. Apply separable convolution with zero outside the mask plane, then clamp to [0,1] and quantize using floor(value*65535+0.5). Store the final plane. Do not reapply feathering every time a propagated mask is rendered.

## 5. Tracking baseline and optional model adapters

### 5.1 Required non-model path

P3 MUST work with a manually selected brush/polygon mask and a classical tracking adapter. Model weights are not a launch dependency. The implementation uses Farneback dense optical flow with all parameters pinned:

~~~
pyr_scale = 0.5
levels = 3
winsize = 21
iterations = 3
poly_n = 5
poly_sigma = 1.2
flags = 0
~~~

The routine is ThemeGrade's own numpy version, so every build can track masks. The developer tests compare it with OpenCV 4.10.0.84 [S50]. The worker MUST record the implementation, its source digest and the numpy version. Bit equality across versions is not assumed; the accepted output is the saved mask artifact.

Flow images use the mask raster dimensions. Derive uint8 grayscale as floor(255*encode_srgb(clamp(Y,0,1))+0.5), with Y from working-linear RGB. Compute forward flow F from previous to current and backward flow B from current to previous.

At a current pixel x, let p=x+B(x). Compute the reliability of this frame pair as follows.

~~~
e_flow = length(B(x) + bilinear(F,p))
e_photo = abs(gray_current(x)-bilinear(gray_previous,p)) / 255
q = exp(-(e_flow/1.5)**2) * exp(-(e_photo/0.08)**2)
~~~

Out-of-bounds correspondences have q=0. q is a heuristic reliability score, not a calibrated probability. Do not multiply the mask or the intended grading opacity by q: that would introduce unrequested fading/flicker.

Tracker creation version `tg-farneback-2` uses back and forth error compensation and correction to limit resampling blur during propagation. Sample the previous coverage with B, then sample the provisional result back into the previous frame with F. Add half the round-trip difference to the previous coverage where the forward correspondence is in bounds. Sample the corrected coverage with B and clamp it to the minimum and maximum of the four original donor texels. Use the original coverage for integer backward correspondences and zero coverage for out-of-bounds correspondences. Creation version `tg-farneback-1` sampled the previous raw coverage once at each frame. Both versions retain their saved coverage planes and adapter provenance for replay. [Kim et al., Advections with Significantly Reduced Dissipation and Diffusion](https://pubmed.ncbi.nlm.nih.gov/17093342/)

Use the median q over propagated coverage >=0.5 as frame_confidence. If no such pixels remain, set frame_confidence=0 and mark visibility unknown. Mark needs_review when confidence<0.80, covered area changes by more than a factor of two in one frame, or centroid moves more than 0.15 of the image diagonal in one frame. Mark a periodic review checkpoint every 150 propagated frames from the latest approved anchor. These thresholds are product defaults to evaluate, not claimed accuracy guarantees.

### 5.2 Occlusion, exits and corrections

The baseline flow tracker cannot reliably reidentify a subject through a long occlusion. When tracking is uncertain, the job MUST preserve the last reliable result and return review intervals. It MUST NOT claim “object absent” solely because confidence dropped.

A user can mark an interval invisible, providing zero masks with explicit provenance, or add a new anchor when the object returns. A corrected anchor creates a new mask revision and repropagates until the next approved anchor or the range boundary. Existing accepted grade versions keep their original mask revisions.

Between two approved anchors, run propagation independently forward from the first and backward from the second. At each intermediate frame choose the direction with greater frame_confidence; ties choose the nearer anchor in source time, then the earlier anchor. A direction change receives needs_review if mask IoU between the two candidates is below 0.85. Store the chosen planes; rendering performs no dynamic selection.

A tracking job covers at most 120 source seconds and 7200 presentation frames. Longer ranges use sequential analysis jobs with approved/cached boundary anchors; this is an analysis scheduling limit, not a media export duration limit. The coordinator owns chaining and state transitions. Resume a saved sequence only with the same worker implementation and frozen project context. A changed implementation or context starts a new sequence from the approved anchor. Earlier saved chunks remain available for review.

### 5.3 Optional segmentation model

A SAM 2 adapter may propose image/video masks from clicks, boxes or masks [S18]. Natural-language region selection additionally requires grounding or a user click; SAM 2 alone is not a text-to-object interface.

The model registry MUST pin code, weight digest, license, device requirements, pre/postprocessing and supported prompts. Confidence values from different adapters cannot be substituted without a documented conversion. Every adapter must produce the same MaskBundle contract and review state. Model failure falls back to manual anchors; it must not create an empty “successful” track.

## 6. Local-layer contract

Each LocalLayerV1 contains:

~~~
layer_id
mask_track_id
mask_revision_digest
source_range: {start,end}
opacity
ops: complete OpsV1
keyframes: []
~~~

The mask must belong to the same source asset and orientation as the recipe. The renderer evaluates local layers in array order using the formula in 05. A layer is disabled outside source_range without deleting it.

Conflicting conversational requests are resolved as proposed edits to explicit layer IDs. “Make the sky warmer” must not overwrite a face layer just because both layers use a balance operation. Partial region feedback remains region-scoped under 07 and is not automatically learned as a theme preference.

When a mask revision changes, a saved grade is not rewritten. The coordinator creates a new GradeVersion referencing the new digest and schedules before/after review.

## 7. Appearance locks

AppearanceLockV1 contains lock_id, mask_track_id, mask_revision_digest, source_range, baseline_grade_version_id, baseline_recipe_digest and enforcement="restore_baseline". There is no strength slider: partial visual weighting comes only from the mask edge.

The baseline MUST be an immutable ancestor grade for the same clip occurrence, source asset, input interpretation, orientation, time mapping and output profile. Its creative render is evaluated in working-linear RGB before output encoding. Depth is capped at 16 and cycles fail E_SCHEMA. The application SHOULD cache baseline frames using their full dependency digests.

For baseline B, current result C and lock mask M:

~~~
C_locked = (1-M)*C + M*B
~~~

The lock preserves all three colour channels at M=1; it does not claim to preserve only hue, only skin identity or a hypothetical natural appearance. Alpha remains the source alpha.

For multiple locks, masks sharing one baseline digest combine by per-pixel maximum. If masks referencing different baselines both exceed 1e-6 at any active pixel in any covered sample, the recipe fails E_LOCK_CONFLICT and returns the conflicting lock IDs and source ranges. This conflict check is mandatory before final export; it is not resolved by arbitrary array order.

A requested local change inside an appearance lock is a proposal conflict. The app must offer a concrete choice: keep the lock and change other regions, or explicitly revise/remove that lock. It must not silently weaken the lock. A preview may show the conflict, but the coordinator does not mark the revision approved until resolved.

## 8. Quality gates and review states

Mask review states are proposed, needs_review, approved and rejected. Only approved masks may enter a final export. An approved manifest must have a reviewed visible or explicitly invisible state for every active sample; unknown visibility cannot be silently promoted. A user may approve a correct low-confidence visible mask after review, preserving its original confidence diagnostics. A user can approve a review interval after inspecting it, but the saved approval records the actual interval and mask revision. Approval of one frame does not imply approval of the whole video.

Temporal diagnostics run on source-aligned samples:

- Flow-warped mask disagreement, measured only on in-bounds reliable correspondences.
- Coverage area and centroid jumps.
- Colour changes outside active local masks, compared with the same global grade without locals.
- Protected-region deviation against the pinned baseline.
- Clipping fractions from the colour engine.
- Frame-request-order independence.

These diagnostics have different purposes. Raw consecutive RGB difference is not a valid flicker measure when objects move or lighting changes. A visually intentional grade can change brightness; objective metrics do not replace review.

## 9. Required deterministic fixtures

| ID | Input | Expected outcome |
|---|---|---|
| V01 | Samples [0,1/24), [1/24,2/24) | Request 1/24 selects sample 1 |
| V02 | VFR PTS 0,1/30,1/12 with matching durations | Selection uses intervals, not nominal 30 FPS |
| V03 | Timeline starts 10s, source starts 2s, rate=1 | Timeline 10.5s maps exactly to source 2.5s |
| V04 | Zero-rate declared-capability mapping | All timeline requests select the same source sample |
| V05 | Duplicate PTS | E_UNSUPPORTED_MEDIA |
| V06 | Four-pixel source and full-coverage constant mask | All source pixel centres sample mask=1 |
| V07 | Mask one at top-left, zero elsewhere | No vertical flip on preview, export or host adapter |
| V08 | Identity frame pair and fixed mask | Flow-zero fixture preserves coverage and confidence=1 |
| V09 | Injected backward flow of one pixel, matching forward flow | Mask shifts exactly one pixel; e_flow=0 in valid interior |
| V10 | Unknown occlusion | needs_review; no invisible claim or automatic opacity fade |
| V11 | Two lock masks, different baselines, shared positive pixel | E_LOCK_CONFLICT |
| V12 | Same baseline, overlapping lock masks 0.3 and 0.8 | Combined coverage=0.8 |
| V13 | Render sample order 9,0,8,1 | Same saved mask entries and outputs as chronological order |
| V14 | Flash histograms A,B,A satisfying thresholds | Flash event; no automatic cut at either edge |
| V15 | Repeated source occurrence with separate grade IDs | Neither grade changes the other occurrence |
| V16 | Two shots [0,10),[10,20), edit first exposure only | Hold anchors at 0 and 10; second shot remains baseline |
| V17 | Scoped edit starts inside an existing linear interval | Every unaffected source sample retains its prior evaluated OpsV1 |

Fixtures V08/V09 test the propagation mathematics with injected flow fields; they do not assert that an optical-flow implementation estimates exact motion on every real image.

## 10. Evidence

Reference-guided video LUT work supports per-video/per-shot look generation [S16](https://arxiv.org/abs/2508.00548). Semantic video colour transfer already studies regional matching and temporal instability [S17](https://openaccess.thecvf.com/content/CVPR2025W/CVEU/html/Kar_Temporal_Consistent_Semantic_Video_Color_Transfer_from_Multiple_References_CVPRW_2025_paper.html). SAM 2 supplies useful promptable video segmentation primitives [S18](https://ai.meta.com/research/sam2/). The exact confidence thresholds, baseline flow recipe, shot detector and review protocol here are proposed ThemeGrade engineering contracts and require the evaluation in 15_EVALUATION_AND_BENCHMARKS.md.
