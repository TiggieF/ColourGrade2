# TG-048 native tracked-mask publication

The coordinator executes and publishes Farneback chunks against a natively approved, unfeathered manual anchor in one saved video occurrence and shot. Corrective tracking associates additional approved anchors with the original track. The coordinator derives exact frame times and durations from the saved frame index, freezes the occurrence mapping, source, grade, theme, prior mask and proxy hashes, and validates the worker manifest, anchor lineage and each coverage and confidence plane.

The job reaches success in the same SQLite transaction that creates the immutable proposed or needs-review revision. The transaction records the tracker configuration, exact review spans, prior revision and frozen job snapshot. It preserves the project revision and saved grade. Failure before commit leaves the new revision unpublished. The same revision ID and request replay the original publication. A different request with that revision ID, or a second proposal for the same prior and interval, is rejected.

The headless real-worker regression covers a two-frame variable-rate proposal, native reopen, a portable bundle round trip, low-confidence review intervals, reviewed-anchor admission, duplicate requests, changed project context and injected commit failure. A native library validates the retained successful job when present. Portable bundles retain the proposal and immutable job snapshot. Runtime job rows are local to the originating library.

## Native video workflow

In the video workspace, set both In and Out to select at least two presentation frames in one shot. Return to the approved manual mask's frame and select **Track Frames**. The mask needs zero feather, and the selected interval must include its anchor. The workspace reports proposal publication and the count of any review spans. Its existing Cancel action covers decoding and worker execution.

The workflow verifies the linked source under security scope and compares the inspected presentation index, oriented dimensions and SHA-256 with the saved asset and reviewed anchor. AVFoundation advances through the selected range in presentation order and each frame must match the next exact indexed PTS. The native decoder applies the source orientation and resizes to the saved mask raster. A neutral CPU render converts the source's Rec.709 BT.1886 values into working-linear RGBA32LE for the worker. The saved grade and display adjustments have no role in that conversion.

Decoded proxy bytes are backed by private temporary mappings so the app only constructs one source frame and its resized proxy at a time. Each chunk is bounded by 120 source seconds, 7,200 frames, the XPC artifact and allowlist limits, and 4 GiB of worker staging for proxies, seed planes, outputs and reverse-pass scratch. The worker stages its own authorized copy.

Long ranges start with a chunk containing the approved anchors, then continue toward the right and left edges as needed. Neighboring proposals share one exact presentation sample. The coordinator accepts the shared sample from a verified prior publication in the same sequence. A cached seed preserves coverage, confidence, source time and anchor provenance, and the 150-frame review cadence stays tied to the approved origin. An uncertain boundary stops the sequence and leaves completed proposals available for review. The interval between multiple approved anchors must fit in one chunk so the tracker can compare both directions across that interval. The workflow checks the source again after decoding, and the coordinator verifies the source and frozen project context around dispatch and publication. Repeating the same selection and anchors after interruption reuses completed chunks after validating their frozen input. A new worker build or configuration cannot continue from an earlier build’s cache.

Every package can track masks. Since 17 December 2026 the worker uses its own numpy version of the Farneback routine, so the package no longer needs OpenCV; see [N19](../next-stage-plans.md#n19--a-smaller-quicker-app). The worker still negotiates its tracking capability and records the routine's source digest. Packaging, signing, license review and release acceptance are separate gates.

## Reproducing the headless check

From the checkout, use local pinned worker resources containing `Python`, `Analysis` and `AnalysisDependencies`:

```sh
tools/make-video-fixtures --tracking
swift build --product ThemeGrade
trial="$(mktemp -d .build/video-tracking.XXXXXX)"
.build/debug/ThemeGrade --verify-video-tracking "$trial" \
  .build/video-fixtures/rotated-vfr.mp4 "$TRACKING_RESOURCES"
```

The check imports a generated rotated H.264 VFR source, reviews a manual anchor, and publishes frames 2–4 at exact PTS 1/30, 2/15 and 1/6 seconds. It reopens the library, verifies the original anchor and both propagation directions, and reads all coverage and confidence planes at 288 × 512. It verifies exact partial approval and a corrective two-anchor retrack. It also verifies rejection of off-index boundaries, stale project context, changed source bytes and unavailable worker resources. Cancellation after worker capture leaves that job unpublished. With a reduced test limit, the check also tracks in forward and backward chunks, verifies the identical cached boundary after portable import, resumes after cancelling a later chunk, and confirms that an uncertain boundary prevents the next job.

## Archived motion and explicit invisibility

The opt-in archived check uses the previously verified BT.709 test copy of the Ingenuity excerpt. The pinned worker marks zero-based samples 23–25 as unknown and retains nonzero coverage at sample 24. Freezing a grade against the unresolved proposal fails. Applying the native **Mark Invisible** review stores explicit provenance and zero coverage for those three samples. A separate review preserves coverage at samples 8–22. The check reopens both approvals from a portable bundle with included originals and exports the selected 20-frame window.

The independent check compares two decoded Rec.709 ProRes HQ masters, with and without the reviewed grade. Both preserve all 20 source-relative presentation intervals. The grade changes samples 8–22. The invisible samples and the two outside samples match the identity master byte for byte after decoding. This verifies one archived review boundary. Human acceptance and representative tracking evaluation remain open. [Source provenance and earlier run](development-evidence.md#native-reviewed-tracking-on-the-archived-ingenuity-excerpt)

With a tracking-enabled development package and the local archived fixture:

```sh
trial="$(mktemp -d .build/archived-visibility.XXXXXX)"
fixture="$PWD/.build/evidence/p3-real-motion-native.DrvEGM/ingenuity-assumed-bt709.mp4"
"$THEMEGRADE_APP_BUNDLE/Contents/MacOS/ThemeGrade" --verify-video-tracking \
  "$trial" "$fixture" --bundled --archived-ingenuity
.build/venv/bin/python tools/evaluation/verify_archived_visibility.py "$fixture" "$trial"
```

## Assemble approved chunks

Review each chunk in the video mask inspector. Select a tracked revision for the region, expand **Assemble Approved Chunks**, select the exact approved revisions, and choose **Assemble Selected Chunks**. The new **Approved Assembly** becomes the selected mask. **Add Layer** in **Local Grade** binds its full source interval to a new grade. Previously saved grades retain their mask revisions.

Assembly requires one shared indexed frame between neighbors and identical mask and confidence planes, confidence values and visibility at that frame. Visible seams also preserve matching propagation lineage. Two authenticated invisible approvals may name different interval endpoints. Each constituent must match the same source, occurrence mapping, track, raster and tracker configuration. A gap, larger overlap, conflicting seam or unreviewed input prevents publication. The transaction records the ordered constituent manifest digests, the assembled manifest digest and exact interval in a native `MaskRevisionReviewed` event. Reopen and final export reconstruct the assembly from its constituent approvals. Portable bundles retain both the new event and its constituent provenance.

The headless native check independently approves two overlapping chunks of the rotated VFR fixture, assembles one five-frame mask, saves a local grade against it, and renders a five-frame ProRes master from the portable-imported grade. It checks the exact presentation durations and original source SHA-256. Desktop acceptance remains open.

## Replay tracked video after portable relocation

Use a tracking-enabled development package and the generated tracking fixture. The runner needs FFmpeg and FFprobe on `PATH`.

```sh
tools/make-video-fixtures --tracking
trial="$(mktemp -d .build/portable-video.XXXXXX)"
.build/venv/bin/python tools/verify-portable-video-transfer.py \
  "$THEMEGRADE_APP_BUNDLE" .build/video-fixtures/rotated-vfr.mp4 "$trial/transfer"
```

The check adds a one-second mono PCM programme to the rotated VFR fixture. The author pins the appearance of an approved tracked region, applies a global exposure change, approves the resulting grade and exports both linked and included-original bundles. A copy of the same strictly verified development app imports each bundle into a fresh library with private temporary directories. The linked import requires exact relink from the relocated path and rejects a same-length file with a different SHA-256. The included import resolves its original from the new library's object store.

The runner records all exact frame intervals and decoded picture digests for the sender and both recipient ProRes 422 HQ masters. It also compares all 48,000 decoded 24-bit PCM samples to the source. The report covers the same-host T-DATA-07 subcase. T-REPRO-02 requires a second supported setup.
