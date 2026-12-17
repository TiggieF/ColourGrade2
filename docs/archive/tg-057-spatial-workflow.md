# Native spatial workflow benchmark

This benchmark exercises the native Metal video viewport, reviewed mask storage, the frozen export coordinator and ProRes HQ publication. The source is the existing 1600 × 960 BT.709 neutral SDR verification clip, with six 24 fps H.264 frames and no audio. Four approved manual regions affect source sample 1, numbered from zero. The locked case also pins the first region to the immutable four-layer grade and applies a darker global grade around it. Each master contains all six source samples. Only one sample per export carries the spatial workload.

The packaged command creates a disposable library from the supplied fixture and runs headlessly. It records the source, index, recipe, approved-mask, snapshot and output digests, host and toolchain metadata, and process peak memory. Media and persistence run through the app’s existing native services and export job. The viewport runs normal draft and playback requests; instrumentation records image readiness and assignment to the matching generation in the viewport model. Physical display submission and presentation are unmeasured. Warmed drafts use a fixed sample, two alternating edits, 20 warm-up requests and 100 reported requests per recipe. The local recipe reuses the decoded proxy. The lock case decodes its source frame for each request and composites at source dimensions before proxy resampling. The first request for each spatial recipe includes preview-plan preparation. The process had already run a global preview, and the OS cache was uncontrolled.

Each recipe has a first export and two warmed repeats in the same process. Timings include freezing, staging, AVFoundation decode, grade, pack, encode, output validation and publication. The separate reopened-output verification and its pixel probes are outside export timing. The separate concurrency case verifies all six playback assignments and the reopened six-frame master. Cancellation uses the native cancel command after the graded sample is packed, records acknowledgement and settlement before checking that neither staging nor destination was left behind.

Paths marked integration were in the `.worktrees/colourGrade-p0-p4` worktree, which was removed on 13 December 2026. Their text records are in the evidence archive described in [development evidence](development-evidence.md), under the same `.build/` paths.

## Reproduce

Use the existing `NeutralSDR1600.mp4` from the previous appearance-lock check, or reconstruct the same decoded fixture with Python and FFmpeg. The container and source hash can vary with encoder versions.

```sh
mkdir -p .build/spatial-fixture
python3 -c 'import sys; n = 1600 * 960; sys.stdout.buffer.write((bytes([98]) * n + bytes([128]) * (n // 2)) * 6)' \
  | ffmpeg -hide_banner -loglevel error -f rawvideo -pixel_format yuv420p \
    -video_size 1600x960 -framerate 24 -color_range tv -colorspace bt709 -i - \
    -vf setsar=1 -c:v libx264 -crf 12 -pix_fmt yuv420p -color_range tv -color_primaries bt709 \
    -color_trc bt709 -colorspace bt709 -movflags +write_colr+faststart \
    .build/spatial-fixture/NeutralSDR1600.mp4
tools/themegrade package
tools/themegrade benchmark-video-spatial .build/spatial-fixture/NeutralSDR1600.mp4
```

The command prints its run directory. See `workflow/report.json` for raw measurements, `host.txt` and `build.json` for provenance, and `run.log` for exit diagnostics and system resource usage. A failed assertion stops the command with a nonzero exit and leaves its output for inspection.

## Measured development run

Commit `7392753`, optimized arm64 and ad hoc signed, on an Apple M2 Pro Mac14,9 with 8 performance and 4 efficiency CPU cores, 19 GPU cores, 16 GiB unified memory, the internal APFS SSD, and a 3024 × 1964 display. The Mac ran macOS 27.0.1 (26A434) on AC power. The build used Swift 6.2.3, Apple Clang 17.0.0, SDK 26.2 and a macOS 14.0 deployment target. The core uses `-ffp-contract=off`. Thermal state was nominal at the beginning and end of every export. The exact input SHA-256 was `810f269d70207c0f6af083cd98c25a0d1932ac8dda501a881806062e083b878c`. The dependency-lock SHA-256 and run-specific digests are in the raw artifacts. Native application-side work ran for 67.59 seconds. The process reached 301,006,848 bytes maximum resident size and a 285,426,744-byte peak memory footprint. The retained run directory used about 3.3 MiB on disk.

Warm distributions use nearest rank over 100 requests per recipe. Each tuple gives p50 / p95 / p99 / maximum in milliseconds.

| 1280 × 768 proxy | First request to assignment | Warm request to source ready | Warm source ready to image ready | Warm image ready to viewport assignment | Warm request to image ready | Warm request to viewport assignment |
|---|---:|---|---|---|---|---|
| Four approved local layers | 41.575 | 0.035 / 0.057 / 0.081 / 0.149 | 32.965 / 36.843 / 43.884 / 57.066 | 0.043 / 0.058 / 0.135 / 0.400 | 33.000 / 36.889 / 43.965 / 57.216 | 33.042 / 36.934 / 44.016 / 57.258 |
| Four layers and one pinned lock | 441.730 | 18.526 / 24.119 / 44.491 / 80.019 | 401.033 / 427.132 / 629.493 / 850.970 | 2.752 / 3.365 / 10.439 / 40.244 | 420.601 / 444.998 / 709.512 / 869.064 | 423.123 / 448.909 / 712.186 / 879.503 |

Both draft series returned different pixels for the two edits and matched their own image hash when checked again at the end. The substantially longer locked route spent most of the measured time after source readiness. That interval includes proxy preparation, grade and lock composition, resampling and image creation. GPU timing for this route was outside this experiment.

| Frozen ProRes HQ workload | First (ms / clip duration) | Warm repeat 1 | Warm repeat 2 |
|---|---:|---:|---:|
| Four approved local layers | 832.276 / 3.329× | 710.344 / 2.841× | 716.129 / 2.865× |
| Four layers and one pinned lock | 942.243 / 3.769× | 935.498 / 3.742× | 933.817 / 3.735× |

Freezing and reservation took 77.396–82.516 ms for the four-layer exports and 280.248–285.611 ms for the locked exports. Every published master reopened at 1600 × 960 with all six exact sample intervals and 10-bit precision. At the second frame, the maximum absolute RGB channel difference between the reopened local and locked exports was 0 at the protected-region probe and 0.026255697 at the surrounding-region probe. The concurrent locked export took 922.536 ms and assigned all six playback samples, with one assignment between the first and last packed export frames. The cancel case acknowledged the command in 2.172 ms and settled in 23.433 ms after the command. It had packed exactly two frames when cancelled and at settlement. The operation ended cancelled, removed staging and published no final output. The benchmark reported zero unexpected failures.

The source treatment and first/warm figures cover one short landscape clip and one active spatial sample. This run measured neither the physical display path nor GPU residency. The 720p global-only presented-preview target and 60-second 4K or portrait throughput targets in spec 12 require their separate workloads. The full spatial TG-057/TG-068 gates still require continuous spatial grades on longer frames and clips, sustained thermal/load and forced memory-pressure evidence, export with analysis concurrency, and production capability and release measurements. Companion editor measurements are excluded from this run.


## Paused locked-preview source reuse

Commit `5614bc7` adds bounded reuse of one exact locked source sample and its original proxy, with at most 64 MiB of Float32 payload. For the paused route, the retained input is keyed by clip, source, frame index and exact sample and is eligible only while the source file version matches its inspection. The current recipe is still rendered and locks are composited at source resolution. Source-pixel inspection, playback and adjacent-sample or source-file changes do not use that retained sample. Frozen export follows its existing exact frame path.

The baseline and candidate used the same source above and measured 100 warmed locked updates each. Times are milliseconds to viewport-model assignment.

| Metric | Current-base baseline | Reuse candidate |
|---|---:|---:|
| Cache hits | 0/100 | 100/100 |
| First locked request | 431.321 | 456.999 |
| Warm p50 | 421.631 | 226.212 |
| Warm p95 | 437.295 | 334.737 |
| Warm p99 | 490.199 | 417.933 |
| Slowest warm request | 516.468 | 755.614 |
| Warm source-ready p95 | 21.268 | 1.955 |
| Peak resident bytes | 292,585,472 | 308,740,096 |

The candidate improved warm p95 by 23.45% and increased peak resident memory by 16,154,624 bytes. All six checked image hashes matched across runs. The reopened ProRes comparison retained zero protected-region channel difference and 0.026255697 surrounding-region difference. All six expected playback assignments completed in the overlap run. Export cancellation acknowledged in 1.852 ms, settled in 23.319 ms, and left the packed count at two with no published output. Physical presentation, larger clips, sustained loads, forced pressure and two locked clips were outside the measured scope.

The two machine-readable reports are in the preview-reuse worktree, under `.build/benchmark-video-spatial.uwYycv/workflow/report.json` and `.build/benchmark-video-spatial.jPsy06/workflow/report.json`.


## Retest with linked-source validation

The packaged `20933bc` build completed the same 1600 × 960 six-frame workload. There were 100 warmed requests per condition and 100 cache hits in each. Timings end at viewport-model assignment.

| Scenario | Warm p50 | Warm p95 | Warm p99 | Warm maximum | First active request |
|---|---:|---:|---:|---:|---:|
| Four local layers | 32.443 ms | 34.886 ms | 39.386 ms | 47.575 ms | 38.141 ms |
| Four layers and one lock | 209.936 ms | 221.254 ms | 225.099 ms | 251.120 ms | 449.569 ms |

The unlocked ProRes repeats took 694–930 ms and the locked repeats took 901–924 ms. The overlap case wrote all six frames and assigned all six playback previews. The cancelled case acknowledged in 2.087 ms, settled in 20.920 ms and stopped after two packed frames. The protected region had zero maximum channel delta, with a 0.026255697 change outside. The complete 45.59-second run reached 328,646,656 bytes maximum resident size, with nominal thermal readings at the recorded export boundaries.

Raw results and build provenance are in integration `.build/benchmark-video-spatial.p2yG1M/`. This is one short workload retest during development. It establishes observed correctness and timings for the packaged path. Physical presentation, sustained thermal/pressure behaviour and isolated causal comparison remain open.

## Sustained portrait playback processing and export

The tracking-enabled `8535b95` package ran the archived 1080 × 1920 Rec.709 24 fps source for 60 source seconds. The test decoded all 1,440 frames for preview processing while encoding a global-grade ProRes HQ master. The native trace proved that the two streams overlapped. It did not measure delivery to the physical display.

Preview processing p95 was 284.190 ms and the concurrent interval was 284.522 seconds. Maximum resident size was 851,345,408 bytes and peak memory footprint was 1,100,187,208 bytes. No system thermal, performance or CPU power warning was recorded before or after the workload. Independent FFprobe confirmed all 1,440 exact intervals, 10-bit 4:2:2 ProRes HQ and the BT.709 tags. The concurrent diagnostic uses video only. The earlier standalone portrait tests cover PCM sync. A separate in-flight cancel published no file.

This run used AC power on the development Mac with ordinary development activity. Raw process, host and independent output evidence is in integration `.build/evidence/p4-sustained-portrait/run.uNOesN/`. Regional workloads at this duration, simultaneous analysis, pressure handling under an OS notification and presented latency remain open.

### Global preview retest on the capability-aligned Mac build

The `cb496fc` package replayed the archived 1920 × 1080 and 3840 × 2160
12-frame H.264 fixtures on the M2 Pro with 16 GiB on AC power. No macOS
thermal or performance warning was recorded before or after. Twenty
warm-up requests preceded 100 measured draft changes and 100 measured seek
requests for each fixture. All requests settled at the requested frame.
The benchmark also confirmed that draft changes did not write a grade and
that the explicit save persisted the final +0.75 EV draft.

| Source dimensions | Warm draft p95 | Repeated seek p95 |
|---|---:|---:|
| 1920 × 1080 | 30.924 ms | 192.063 ms |
| 3840 × 2160 | 31.920 ms | 399.016 ms |

Timing stops when the matching image is ready in the viewport model.
The seek workload cycles through twelve frames and does not establish
a cold OS-cache result. These runs do not measure physical presentation,
sustained spatial load or memory pressure. Logs and source digests are in
integration `.build/evidence/p4-capability-integrated/perf-preview.TKPXm1/`.

## Continuous four-layer UHD grading

Run the automated check with a tracking-enabled bundle, Python 3 and FFmpeg
with the `libx264` encoder. The output directory must be new.

```sh
python3 tools/verify-spatial-uhd.py /path/to/ThemeGrade.app .build/spatial-uhd-run
```

The verifier creates a two-second 3840 × 2160 Rec.709 H.264 clip at 24 fps.
The four textured regions move independently throughout all 48 samples. The
native benchmark creates seed masks, tracks them using the packaged worker,
approves the full fixture range and freezes four layers at 75% opacity with
nonidentity exposure and saturation. It requires distinct moving mask data
and four active layers throughout the frame index. It measures five viewport
model assignments, renders three ProRes HQ masters, renders another master
while playback processes all 48 samples and cancels a fifth export in flight.

FFprobe verifies the dimensions, Rec.709 tags, 10-bit ProRes HQ format and
every exact frame interval of each published master. An independent FFmpeg
decode checks each moving region's luma against the expected linear-light
exposure blend at its known trajectory. Four trailing probes and one fixed
probe per frame confirm that the background retains its source luma.
`independent.json`, `workflow/continuous-uhd.json` and `run.log` record the
source and output digests, pixel errors, timings and process memory figures.

The synthetic two-second workload covers continuous regional grading and
export/playback overlap at UHD resolution. Sustained spatial throughput,
editor integration under load, representative customer footage and physical
display presentation still need separate evidence.

### Six-second tracked mask assembly

```sh
python3 tools/verify-spatial-uhd.py /path/to/ThemeGrade.app .build/spatial-uhd-extended --extended
```

The six-second fixture has 144 samples at UHD/24. The four regions change
direction at different samples and stay in view. Each region is tracked in
three chunks that share source samples 63 and 126. The benchmark uses the
production review and assembly methods to produce one full-range mask per
region, then seeks to each boundary and its neighboring samples. It runs the
same repeated exports, playback overlap and cancellation as the short check.

The independent verifier checks every frame interval and two exterior luma
probes on opposite sides of each moving region, in addition to its center
and the fixed background probe. Each master must satisfy 576 moving-center
and 1,296 exterior probes with the same tolerances as the two-second test.
This measures continuous grading through mask handoffs. The 60-second spatial
and 15-minute thermal workloads use separate runs.

The clean `7199511` build passed the extended check on the Apple M2 Pro
development Mac during concurrent verification activity. All four masters
retained 144 exact frame intervals and passed every luma probe. The largest
error was 0.074 of an 8-bit luma code at a moving center and 0.25 at an
exterior probe. The three exports took 9.452, 9.390 and 9.494 seconds.
The playback-overlap export took 10.343 seconds. The playback model assigned
all 144 frames, including 22 during packing, and the eight seek assignments
took 408.578–441.938 ms. The in-flight cancel settled in 26.508 ms
after two packed frames and published no master.

Every export started and finished at nominal thermal state. The full native
run, including tracking and review, took 367.02 seconds and reached
915,439,616 bytes maximum resident size. Source and binary digests, the
independent report and native traces are in integration
`.build/evidence/customer-release-checkpoint/exact-spatial-extended/`.

### Fifteen-minute spatial export workload

Start from a completed six-second extended run. The verifier creates a new
library copy, relinks the saved clip to a byte-identical fixture copy and
retains the original reviewed mask and recipe digests.

```sh
python3 tools/verify-spatial-uhd.py /path/to/ThemeGrade.app .build/spatial-uhd-soak \
  --soak-from .build/spatial-uhd-extended
```

After one warm-up master, the native app runs successive frozen ProRes HQ
exports for at least 900 monotonic seconds. `run.log` records each export
completion, timing and thermal endpoints. `workflow/thermal-soak.json`
keeps the native trace. `independent.json` records power at the start and
end, compares median export times in the first and last thirds and binds
every timed master to its exported digest. It also checks exact frame
intervals and luma in the first, midpoint and last timed masters. The run
retains approximately 3 GB of output media locally and uses the six-second
source throughout. The 60-second spatial export and companion editor scenario
use separate workloads.

The clean `04d0504` build completed 900.061 timed seconds on the Apple M2 Pro
development Mac and published 95 masters containing 13,680 graded frames
across repetitions. The median export took 9.509 seconds in the first third
and 9.341 seconds in the last third, a 1.77% decrease during ordinary
development activity. The native export intervals accounted for 897.54 seconds
of the timed loop. The Mac reported AC power before and after the run, and
every timed export started and finished at nominal thermal state. Maximum
resident size was 610,975,744 bytes and peak memory footprint was
511,067,360 bytes across the complete process.

All 95 timed master digests matched their native export records. Independent
decodes of masters 1, 47 and 95 verified 144 exact frame intervals each.
The maximum moving-center and exterior errors were 0.074 and 0.25 of an
8-bit luma code. The raw native and independent reports and retained masters
are in integration `.build/evidence/versioned-release-coverage/thermal-soak/`.

### Contiguous 60-second UHD export

```sh
python3 tools/verify-spatial-uhd.py /path/to/ThemeGrade.app .build/spatial-uhd-minute --minute
```

The verifier creates one 60-second UHD/24 H.264 source from twelve identical
closed five-second cycles. Each of the four neutral textured regions follows
its own bounded trajectory. FFprobe must verify all 1,440 exact intervals
and the identical encoded packets at corresponding cycle positions. FFmpeg
downsamples decoded luma from the first cycle to the native 512 × 288 mask
raster. The app converts it to neutral working-linear proxies and uses them
at the corresponding indexed times throughout the source. The packaged
Farneback worker still generates the mask planes. The app reviews its chunks
programmatically, assembles each full-range mask and freezes four real
persisted layers for export.

The run reports tracking and review time separately from three complete
native ProRes HQ exports. Independent verification checks all 1,440 intervals
in each master. It samples luma from each source second, at both endpoints
and around every shared chunk boundary. `independent.json` records the exact
luma sample indices. It verifies the render against the approved mask planes
read from the content-addressed library and independently replays the blend
in linear light. It also checks the intended moving-region geometry using
the original center and exterior tolerances. The command records both results
and exits with a failure if the tracked geometry misses those tolerances.
The shorter tracked runs exercise the normal tracking decode route, playback
overlap and in-flight cancellation.

The clean `3affbd8` build tracked and reviewed the four masks in 436.022
seconds. The first complete master took 96.318 seconds. The repeats took
98.682 and 105.313 seconds. The observed 1.605–1.755× real-time factors were
within the existing 3× four-layer target, and export thermal endpoints were
nominal. The complete native process reached 1,253,556,224 bytes maximum
resident size.

All three masters retained the exact 1,440 presentation intervals. Each
passed the frozen-mask blend check across 93 stratified samples, with a
maximum render error of 0.124 of an 8-bit luma code. The 187 exterior probes
with zero mask coverage per master retained their exact source luma. The
intended-region geometry failed on each master at 26 center probes and 377
exterior probes. The maximum departures were 3.277 and 4.50 codes. At the
first failure, sample 300 at source pixel (1060, 1420), the tracked mask had
up to 12.08% coverage. It predicted luma 66.221 from source luma 65. The
master measured 66.25.

The raw native report, independent report and unchanged masters are in
integration `.build/evidence/automated-acceptance/exact-minute-uhd/`. The
minute workload measured frozen render performance and exposed tracking
drift on the repetitive synthetic clip.

#### Recheck after correcting mask transport

The clean `65050bb` build ran the byte-identical source with `tg-farneback-2`.
All three masters passed the original geometry tolerances and retained all
1,440 exact presentation intervals. Each master passed 372 center probes
and 837 exterior probes across the same 93 sampled frames. Maximum center
and frozen-mask blend errors were 0.074 of an 8-bit luma code. All 837
exterior probes had zero mask coverage and retained their source luma.

Tracking and review took 506.506 seconds. The first export took 94.013
seconds and the repeats took 91.474 and 91.800 seconds. The observed factors
were 1.525–1.567× real time, within the existing 3× four-layer target. All
export thermal endpoints were nominal. Maximum resident size for the native
process was 877,805,568 bytes.

The original failed masters remain in their original evidence folder. The
revised run, including the packaged worker identity and independent report,
is in integration `.build/evidence/anchor-coordinate-tracking/exact-minute/`.
