# TG-048 native tracked-mask publication

The coordinator executes and publishes Farneback chunks against a natively approved, unfeathered manual anchor in one saved video occurrence and shot. Corrective tracking associates additional approved anchors with the original track. The coordinator derives exact frame times and durations from the saved frame index, freezes the occurrence mapping, source, grade, theme, prior mask and proxy hashes, and validates the worker manifest, anchor lineage and each coverage and confidence plane.

The job reaches success in the same SQLite transaction that creates the immutable proposed or needs-review revision. The transaction records the tracker configuration, exact review spans, prior revision and frozen job snapshot. It preserves the project revision and saved grade. Failure before commit leaves the new revision unpublished. The same revision ID and request replay the original publication. A different request with that revision ID, or a second proposal for the same prior and interval, is rejected.

The headless real-worker regression covers a two-frame variable-rate proposal, native reopen, a portable bundle round trip, low-confidence review intervals, reviewed-anchor admission, duplicate requests, changed project context and injected commit failure. A native library validates the retained successful job when present. Portable bundles retain the proposal and immutable job snapshot. Runtime job rows are local to the originating library.

## Native video workflow

In the video workspace, set both In and Out to select at least two presentation frames in one shot. Return to the approved manual mask's frame and select **Track Frames**. The mask needs zero feather, and the selected interval must include its anchor. The workspace reports proposal publication and the count of any review spans. Its existing Cancel action covers decoding and worker execution.

The workflow verifies the linked source under security scope and compares the inspected presentation index, oriented dimensions and SHA-256 with the saved asset and reviewed anchor. AVFoundation advances through the selected range in presentation order and each frame must match the next exact indexed PTS. The native decoder applies the source orientation and resizes to the saved mask raster. A neutral CPU render converts the source's Rec.709 BT.1886 values into working-linear RGBA32LE for the worker. The saved grade and display adjustments have no role in that conversion.

Decoded proxy bytes are backed by private temporary mappings so the app only constructs one source frame and its resized proxy at a time. Each chunk is bounded by 120 source seconds, 7,200 frames, the XPC artifact and allowlist limits, and 4 GiB of worker staging for proxies, seed planes, outputs and reverse-pass scratch. The worker stages its own authorized copy.

Long ranges start with a chunk containing the approved anchors, then continue toward the right and left edges as needed. Neighboring proposals share one exact presentation sample. The coordinator accepts the shared sample from a verified prior publication in the same sequence. A cached seed preserves coverage, confidence, source time and anchor provenance, and the 150-frame review cadence stays tied to the approved origin. An uncertain boundary stops the sequence and leaves completed proposals available for review. The interval between multiple approved anchors must fit in one chunk so the tracker can compare both directions across that interval. The workflow checks the source again after decoding, and the coordinator verifies the source and frozen project context around dispatch and publication. Repeating the same selection and anchors after interruption reuses completed chunks after validating their frozen input. A new worker build or configuration cannot continue from an earlier build’s cache.

The default development package provides manual masks. The package option `THEMEGRADE_PACKAGE_TRACKING=1` stages OpenCV 4.10.0.84 from the existing hash-locked local bootstrap environment. The worker still negotiates its tracking capability and validates its loaded OpenCV build. Packaging, signing, license review and release acceptance are separate gates.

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

Tracked revisions expose playhead overlays and review markers. Choose an exact interval to approve, mark that interval explicitly invisible, or add and approve a corrective anchor before retracking. Local grades bind the saved review digest for playback and final export. Each published chunk is reviewed as its own revision. A combined final-export mask revision and desktop acceptance remain open.
