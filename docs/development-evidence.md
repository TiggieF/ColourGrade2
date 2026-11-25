# ThemeGrade P0–P2 development evidence

Recorded 25 November 2026. The development application runs on the local Apple Silicon Mac. The phase verdict depends on the latest results below and the required checks in [23_RELEASE_GATES.md](spec/23_RELEASE_GATES.md).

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

### Acceptance limits

- The native keyboard/AX work demonstrated import, named controls, exposure save, reopen and playback. A full VoiceOver and reduced-motion walkthrough remains unrun.
- Native exports use the selected clip occurrence and its explicit source range. Multiple graded occurrences can produce separate deliverables. A single assembled multi-clip video is outside the verified workflow.
- Sustained long-stream behaviour beyond the 72-frame concurrency sample and full interactive presentation timings remain unmeasured. The reported 4K export missed its proposed throughput target.
- P3 tracked masks, appearance locks and learned preference ranking, plus P4/P5 editor integration and production distribution, remain future stages.

Raw exact outputs and test counts are in `.build/evidence/smoke-p0-p2-{generated,real,video}.log`, `.build/evidence/final-native-tests.log`, `.build/evidence/final-worker-tests.log`, `.build/evidence/final-core-tests.log` and `.build/evidence/native-capabilities.json`.
