# Blinded Match Look review on Mac

The local viewer uses SwiftUI and AVFoundation. It opens the original media, the exact sampled reference and the two full exports. It works offline and keeps the first pass separate from editable follow-up projects. It needs Swift 6 and macOS 14 or later. Run these commands from the checkout root after setting up the project Python environment.

## Rehearse with development files

This checkout has a four-pair archived development study. To try it interactively, run

```sh
tools/evaluation/review-match-look --rehearse .build/evidence/finish-20261212/development-study.json
```

The archived clips show a longer motion example. For four short SDR pairs from the Stages 6–11 build with per-direction analysis, use `.build/evidence/stages-6-11-20261212/development-study.json` in the same command.

The command creates a new working directory in `.build/match-look-reviewer/` and prints the path. Each rehearsal is bound to synthetic data. To exercise the same media, real-time playback, checkpoint recovery and scoring without opening the form, use `--verify` in place of `--rehearse`. The test uses muted clips and placeholder ratings. Its `report.json` must show `data_kind: synthetic` and `acceptance: unmeasured`.

The archived study and its underlying media are local build artefacts. On another checkout, supply an available development manifest. A second command runs the regression tests without those media files.

```sh
.build/venv/bin/python -m unittest discover -s tools/evaluation -p 'test_match_look*.py'
```

## Prepare an independent review

1. Follow the [study protocol](spec/15_EVALUATION_AND_BENCHMARKS.md#51-preparing-paired-match-look-exports) and [single-case export instructions](archive/match-look-stage-plans.md#prepare-a-single-customer-case). Check permissions for the source, reference and embedded metadata. Use a brief and pseudonyms that reveal no method or personal details. The viewer preserves original bytes, including any location metadata in those files.
2. Freeze creator and session assignments, case and participant targets, allowed exclusions, useful preference share, uncertainty plan and display conditions. Use the same clean package, starting grade, candidate allowance and edit budget for both methods. Check near-duplicates yourself. The packer detects identical source bytes reused across partitions, including reuse as reference media or as an exact sampled frame. Separate reference-only anchors may repeat.
3. To assess each source and reference direction prospectively, put `"preference_scope": "per_route"` alongside `preference_analysis` in each applicable medium's conditions **before packing**. All targets, cluster thresholds and technical exclusion limits then apply separately to each direction within that medium. Plan sample sizes and any multiple-comparison correction accordingly. The pooled medium stays descriptive. Existing packs and the default `"medium"` scope retain the medium-level analysis and descriptive directional results.
4. Freeze a roster with a seed and unique pseudonyms. The example below assumes `reviewer-01` is enrolled. Keep all private files outside the participant directory.

```sh
.build/venv/bin/python tools/evaluation/match_look_review.py pack study.json \
  --partition held_out --roster roster.json --out .build/private-study
.build/venv/bin/python tools/evaluation/match_look_review.py prepare-reviewer \
  .build/private-study --participant-id reviewer-01 --out .build/reviewer-01
tools/evaluation/review-match-look .build/reviewer-01/assignment.json
```

Give a participant only their own assignment folder on a review Mac. The coordinator can launch the viewer locally. The folder contains the assignment and numbered media directories with the correct side order. The scorer reconstructs the authorised assignment using the private study key. Changing a rehearsal to human and recomputing the file hash fails this check. This protects assignment identity. Supervise the session to establish participant identity and confirm the viewing conditions.

## Complete the first pass

Read what to match and preserve. Inspect the source and exact reference frame alongside both exports. **Actual pixels** lets you scroll the original still images at pixel scale. On clips, use **Play** on each of Source, Left and Right. One clip plays at a time at normal speed. You can pause or replay it. Switching away from the review window pauses playback and the comparison timer.

Confirm the viewing conditions, choose the export closer to the brief, and mark usability separately for both sides. Use **Tie** for an equal match and **Neither** if both miss the brief. **Skip** records a reason without counting a preference. Use it for playback or display problems. The viewer checks each file's digest and requires all three end-of-playback events for a video rating. These events cannot verify every displayed frame, monitor calibration or the participant's attention.

**Save and continue** finalises the current comparison. To resume, open the same `assignment.json`. Completed comparisons persist in `progress.json`. The current unsaved trial starts over. When finished, return only `response.json`. Keep this original before any [editable follow-up](archive/match-look-stage-plans.md#prepare-an-editable-follow-up).

## Score and review

Pass all completed response files for a study to the same invocation. Keep the report private.

```sh
.build/venv/bin/python tools/evaluation/match_look_review.py score .build/private-study \
  .build/reviewer-01/response.json .build/reviewer-02/response.json --out .build/private-scores.json
```

Read `routes` for the four directions, including unavailable cases and reviewer skips. Each direction has its own participation counts, preference distribution, usability, scene failures, edit outcomes and any planned uncertainty interval. `retain_baseline` lists missing evidence or failed criteria. A prospectively planned direction with adequate technical coverage, confirmed viewing and a passing held-out human preference criterion can reach `pending_independent_review`. An independent reviewer still needs to check missing and unusable results, protection, replay, exported files and, for clips, timing and full-segment quality. No score automatically authorises a customer claim.
