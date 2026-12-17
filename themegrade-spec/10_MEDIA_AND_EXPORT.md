# ThemeGrade — Media Ingest, Decode, Export and Handoff

Version: 1.0.0-spec. Normative for the macOS 14+ Apple Silicon baseline. No encoder, decoder or performance result has been verified by writing this specification.

## 1. Service ownership and invariants

Native MediaService owns file access, probing, frame indexing, decode, orientation, audio handling and encoding. ExportCoordinator owns frozen export snapshots, preflight and atomic publication. Python analysis receives bounded authorized derivatives; it does not open arbitrary source paths, write the canonical database or encode the final deliverable.

The original file is immutable. Every derivative records the original digest and the transformations used to create it. A source file that changes after import is a different asset and causes E_STALE_CONTEXT for pending jobs. A source bookmark failing to resolve causes E_IO and a relink request; it never causes the app to select a same-named file automatically.

Codec recognition and colour-profile support are separate checks. A file can decode successfully while containing an unsupported colour interpretation. Conversely, known SDR colour tags do not establish that the codec or channel layout is supported.

## 2. Initial support matrix

“Required” means the implementation must ship and pass the fixture before that phase completes. It is not a claim that every file with that extension is valid.

| Media | Container / encoding | Phase and requirement | Additional constraints |
|---|---|---|---|
| Still | PNG, 8-bit or 16-bit RGB/RGBA | P1 required | Tagged sRGB; orientation normalized; no animation |
| Still | JPEG, 8-bit RGB | P1 required | Tagged sRGB, or explicit recorded sRGB declaration; no CMYK/YCCK |
| Still | TIFF, uncompressed or LZW, 8/16-bit RGB/RGBA | P1 required | Single image; tagged sRGB; no unusual extra channels |
| Video | MOV/MP4, H.264 8-bit 4:2:0 | P2 required | Progressive SDR Rec.709, explicit range/matrix handling |
| Video | MOV/MP4, HEVC Main/Main10 4:2:0 | P2 capability-gated | SDR only; successful local decode fixture and capability probe |
| Video | MOV, ProRes 422 / 422 HQ | P2 required | SDR Rec.709; decode precision retained |
| Audio | Embedded AAC-LC or PCM | P2 required | One mono/stereo programme; 44.1 or 48 kHz |
| Reference still | Same supported still formats | P1 required | Reference profile recorded separately from source |
| Reference video | Same supported video formats | P2 required | Explicit representative frame selection |
| LUT | Single .cube 3D table | P1 required | Exact domain, sizes and limits in 05 |

HEIC/HEIF, animated images, RAW, ProRes RAW, ProRes 4444/alpha video, MXF, interlaced sources, multiview media, embedded Dolby Vision, PQ, HLG, unknown Log and multichannel/surround audio are outside v1.0. A future validated adapter may add them without changing the renderer's existing profile meanings. The UI must distinguish “unsupported by ThemeGrade v1” from “invalid file.”

Required resource ceilings are 100 megapixels and 32768 pixels per dimension for stills; 4096 by 2160 or 2160 by 4096 and at most 60 nominal frames/s for video; 30 minutes per source video and 60 minutes per assembled export. Projects may contain larger media as unresolved references, but cannot claim it was successfully imported for rendering. These are conservative product limits, not platform codec limits. Raising them requires memory/duration tests and a capability revision.

## 3. Probe and import

The native probe returns an immutable ImportManifest with:

- Original byte length and SHA-256.
- Actual detected container and codec identifiers, not extension alone.
- Video dimensions, clean aperture, pixel aspect, orientation/mirror transform and sample bit depth.
- Primaries, transfer, matrix coefficients, full/video range, HDR metadata and ICC profile presence/digest.
- FrameIndex digest, presentation duration, nominal rate and variable-rate flag.
- Audio codec, rate, channels, layout, priming/padding and sample duration.
- Source timecode value/rate/drop-frame flag where present.
- Decoder capability/build identifiers and the selected interpretation profile.
- Recognized technical metadata, warnings and unsupported-feature codes.

The local [camera development experiment](../docs/archive/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs) runs before this admission boundary. It records separate hashes for camera data, development parameters and the approved SDR rendition. The latter becomes the project input. A project bundle containing that input can reproduce the saved grade independently of the camera decoder. For a newly approved camera input, the import manifest also stores a bounded `camera_development` record with original, transform, decoder build and output identities and the technical settings. Bind it to that specific asset, media kind, dimensions and video index. Reject any mismatch before publication. Normal SDR and older imports omit the field. Do not reconstruct it by matching filenames or output hashes. The project includes neither the sensor original nor the technical cube. Keep those separately for redevelopment.

ImageIO can report a default sRGB profile for a JPEG with no colour declaration. Check EXIF colour space or an embedded ICC segment before accepting it as tagged. A pending declaration is specific to the bytes examined, the destination project, the selection and the intended role.

A user declaration of an untagged source profile MUST be explicit and stored with provenance. The app can say “this file lacks colour tags”; it cannot infer a trustworthy camera transform from its appearance. Changing a declaration creates a new interpretation/version and invalidates dependent previews, descriptors, fits and masks when their pixels change.

Inspect orientation and metadata before creating thumbnails. Do not apply a camera LUT automatically because a filename includes “Log.” Do not convert unsupported HDR to SDR by clamping its decoded values into [0,1].

## 4. Decode and range conversion

### 4.1 Platform adapter

Use ImageIO for the supported still subset and AVFoundation/VideoToolbox for video, with capabilities queried on the actual machine. The adapter must expose its output colour interpretation. Any API that implicitly performs colour conversion must be configured and tested so that the conversion occurs exactly once.

The preferred core boundary is float32 straight RGBA. A decoder may retain 10/16-bit or float buffers until this boundary. Intermediate 8-bit conversion of a 10-bit source is forbidden. The original resolution and presentation index are authoritative; a proxy is not a final export source.

### 4.2 Explicit YCbCr convention

For an 8-bit limited-range BT.709 sample:

~~~
Yp = (Ycode - 16) / 219
Cb = (Cbcode - 128) / 224
Cr = (Crcode - 128) / 224

Rp = Yp + 1.5748*Cr
Gp = Yp - 0.1873242729306488*Cb - 0.4681242729306488*Cr
Bp = Yp + 1.8556*Cb
~~~

For n-bit limited-range integer samples, multiply the code offsets and divisors by 2**(n-8). For full-range integer samples, use Yp=Ycode/(2**n-1), Cb=(Cbcode-2**(n-1))/(2**n-1) and Cr equivalently; the neutral chroma code is exactly 2**(n-1). These are encoded RGB values, not linear light. The profile conversion in 05 follows afterwards.

The adapter must honor declared chroma siting and subsampling. A platform converter is permitted, but its colour-bar and ramp tests must meet the conformance envelope. If chroma siting is unreported and the selected decoder cannot resolve it, accept only a separately tested codec-specific convention recorded in its capability profile.

For the M03 paired 8-bit bars, quantize each range independently to the nearest code from the same in-gamut BT.709 RGB′ target. Compare the interior of each constant-colour patch before creative grading or re-encoding. For the red, green and blue channels, use absolute chroma coefficient sums `k = [1.5748, 0.1873242729306488 + 0.4681242729306488, 1.8556]`. A single-range sample must agree with the target within half a Y′ code step plus `k` times half a chroma code step, with one float32 ULP at 1.0 for output rounding. For the full/limited pair the channel bound is:

~~~text
full_bound    = 0.5/255 + k*0.5/255 + 2^-23
limited_bound = 0.5/219 + k*0.5/224 + 2^-23
paired_bound  = full_bound + limited_bound
~~~

The paired bounds are approximately 0.01084715 for red, 0.00699238 for green and 0.01202452 for blue. The interior-patch tolerance covers source code quantization and float output rounding. Codec re-encoding, patch edges with chroma interpolation and perceptual review have their own checks.

Limited-range superwhites/undershoots may generate out-of-range RGB. The bounded SDR import clamp in 05 records them; it must not quietly present them as recovered HDR headroom. Missing matrix/range metadata requires either an explicit verified interpretation or E_COLOR_PROFILE_UNKNOWN.

### 4.3 Proxy construction

Create proxies by decoding the original, normalizing orientation, converting into working-linear RGB and applying box-area resampling. Preserve source presentation timestamps in the proxy manifest. A proxy frame retains source_asset_id, sample_index, source PTS and source interpretation digest.

Preview proxies use a longest edge of 1280 by default; analysis proxies are smaller as specified by their algorithms. Proxy material may be encoded as lossless PNG or approved intra-frame media for responsiveness, but model inputs must record any additional compression. Final rendering always returns to the original decode path.

## 5. Audio and timing

Colour grading must not change audio content, sync or channel order. The native pipeline handles audio separately and never sends it to a colour model by default.

The first master exporter decodes supported audio to PCM and writes 24-bit PCM into MOV at the source programme's 44.1 or 48 kHz rate. It retains mono/stereo layout. It does not silently normalize loudness, resample or downmix.

For trimmed ranges, map the start/end times to audio sample boundaries using exact rational arithmetic and nearest-integer rounding, ties away from zero. The manifest records each rounding displacement; it may not exceed half an audio sample at each boundary. Retain decoded encoder-priming/padding information so AAC input does not introduce a start delay. Audio is trimmed once, not both in decode and mux.

A multi-clip native timeline requires a common audio rate. Mixed-rate programmes require an explicitly selected, validated resampling adapter; until that capability exists, return E_OUT_OF_SCOPE and offer video-only output or an editor handoff retaining the original audio. Video-only export is an explicit user choice, never an automatic loss of audio.

For a source-timing export, retain its presentation timestamps and durations. A CFR conversion is a distinct job mode, cfr_sample_hold, with a recorded rational output rate. At each destination frame start select the source sample containing the mapped time. It may duplicate/drop presentation samples; it performs no motion interpolation. Audio follows the timeline clock. The user must see that a timing conversion is being made.

## 6. ExportSnapshotV1

EnqueueExport freezes a snapshot, including these required semantic fields. 09 owns the machine schema and 13 the command envelope.

| Field | Requirement |
|---|---|
| export_id / project_id / project_revision | Preallocated IDs and frozen project revision |
| grade_bindings | Each clip occurrence, immutable GradeVersion ID and recipe digest |
| source_bindings | Asset ID, source digest, interpretation and FrameIndex digest |
| timeline_mapping | Exact ordered ranges/time maps; no live references |
| dependency_digests | All masks, LUTs, lock baselines and required artifacts |
| output_preset_id | One of the tested presets below |
| encoding_settings_digest | Required digest of resolved EncodingSettingsV1 below, including dimensions and all selected options |
| output_profile_id | Matches each rendered recipe or an explicitly versioned conversion plan |
| output_conversion_plan_digest | Null when no override is needed; otherwise the validated conversion manifest digest below |
| timing_mode / frame_rate | preserve_source_timing or cfr_sample_hold; rate required for CFR |
| audio_policy | preserve_programme or explicit omit; final PCM/AAC codec is resolved by the preset/settings |
| handle_duration | Exact nonnegative Time; zero for a finished master |
| encoder_capability_id | Pinned local capability/build record |
| destination_token | Native bookmark/reservation reference, never worker-selected path |

If a finished timeline contains recipes with different output encodings, render each to working-linear and apply one declared timeline export profile. This is an explicit export conversion plan, not a mutation of saved recipes. Every clip's original recipe and chosen output transform remain in the manifest.

The conversion manifest has exactly schema_version="1.0.0", conversion_id="tg-export-linear-profile-1", engine_version="tg-color-1", working_space_id="linear_rec709_d65", output_profile_id and clip_profiles. Each clip_profiles entry has clip_instance_id, recipe_digest and recipe_output_profile_id. Render each bound recipe to final clamped working-linear RGB, then apply the selected export encoding once. Do not re-encode already encoded bytes by changing labels. The coordinator validates and hashes this plan before enqueue.

A project change after enqueue does not affect the snapshot. The UI can continue editing while the exporter reproduces the frozen version.

## 7. Required export presets

| Preset ID | Format | Image / video policy | Audio |
|---|---|---|---|
| still_png16_srgb | PNG, 16-bit RGB/RGBA | sRGB profile embedded; orientation baked; no resizing by default | None |
| still_jpeg_srgb | JPEG, quality 0.95 using the pinned ImageIO adapter | sRGB; opaque input or explicit background | None |
| master_prores422hq_709 | MOV, ProRes 422 HQ | 10-bit 4:2:2 SDR709; original or declared output dimensions | 24-bit PCM, source rate/layout |
| review_h264_709 | MP4, H.264 High, 8-bit 4:2:0 | SDR709; even dimensions; default landscape box 1920 by 1080 or portrait box 1080 by 1920 | AAC-LC 192 kbit/s stereo or 96 kbit/s mono |
| lut_cube_global | .cube + manifest | Static global transform only, rules in 05 | None |
| editor_prores_replacements | MOV files + manifest / FCPXML | Per-occurrence graded ProRes 422 HQ with handles | Preserve supported embedded programme when requested |

For review_h264_709, target video bitrate is max(4,000,000,round(width*height*fps*0.12)) bits/s, where fps is used only for encoder-rate configuration, not durable timing. The encoder may vary actual bitrate; record it. Review files are not archival colour references.

For that preset's default size, use orientation-normalized source dimensions (w,h). Choose bounding box (1920,1080) when w>=h, otherwise (1080,1920). Let scale=min(1,box_width/w,box_height/h); round each scaled dimension to the nearest positive integer, ties upward, and preserve the resulting clean aperture. Apply the explicit even-padding policy when required. Thus a vertical 9:16 reel can export at 1080 by 1920 without a landscape crop; square footage fits inside 1080 by 1080. Show the resolved dimensions/resize/padding in preflight and freeze them in EncodingSettingsV1. The preset never invents a crop or upscales a small source.

JPEG output with transparency is rejected unless the user explicitly selects a background. Composite against that background in working-linear light before encoding. Image exports initially require srgb_display_v1. A recipe with Rec.709 output can create a separately recorded sRGB export conversion plan; relabelling its encoded bytes as sRGB is forbidden.

Video presets use Rec.709 primaries, BT.709 encoded-signal metadata and BT.709 matrix coefficients. The intended display interpretation remains the gamma-2.4 profile in 05. The exporter records this distinction in its manifest. Do not carry original Log/PQ/HLG tags onto an SDR render.

### 7.1 Integer quantization and padding

Quantize full-range image channels as floor(clamp(value,0,1)*(2**n-1)+0.5). The baseline adds no random dither. Alpha uses the same rule. A future dither mode requires a versioned deterministic seed contract.

A 4:2:0/4:2:2 encoder may require even dimensions. Never silently crop. For review output, an explicit padding option repeats the last row/column to the next even dimension and records clean aperture. Master/export dimensions must be validated before queueing.

### 7.2 Frozen EncodingSettingsV1

Every export freezes an encoding_settings_digest, even when all preset defaults are used. The canonical manifest has exactly:

~~~
schema_version: "1.0.0"
settings_version: "tg-encoding-1"
preset_id: the chosen output_preset_id
encoder_capability_id: UUIDv7, equal to the snapshot binding
capability_record_digest: SHA-256 of the immutable native capability/build record
media_kind: "still" | "video" | "lut"
container: "png" | "jpeg" | "mov" | "mp4" | "cube_bundle"
output_profile_id: accepted output profile
content_width, content_height: positive integers, or null for LUT
encoded_width, encoded_height: positive integers, or null for LUT
clean_aperture: {x:0,y:0,width:content_width,height:content_height}, or null
resize_mode: "none" | "box_area_linear"
padding_mode: "none" | "edge_to_even"
alpha_policy: "preserve" | "opaque"
background_linear_rgb: null or three finite values in [0,1]
image_quality: for JPEG, the quality chosen in Settings at enqueue, 0.50–1.00 in steps of 0.01 (default 0.95); otherwise null
video_settings: null or VideoEncodingV1
audio_settings: null or AudioEncodingV1
platform_encoder_settings: canonical JSON object of resolved platform settings
~~~

VideoEncodingV1 has exactly codec (prores422hq or h264_high), bit_depth (10 or 8 respectively), chroma_subsampling (422 or 420), average_bitrate_bps (null for ProRes, positive integer for H.264), expected_frame_rate (positive rational numerator/denominator) and gop_frames (1 for ProRes, ceil(2*expected_frame_rate) for H.264). The actual bitrate value is frozen, not recomputed from changed UI settings.

AudioEncodingV1 has exactly codec (pcm_s24le or aac_lc), sample_rate (44100 or 48000), channels (1 or 2), channel_layout (mono or stereo consistently), bitrate_bps (null for PCM; 96000 mono or 192000 stereo for AAC), source_priming_policy="trim_source_metadata" and sample_boundary_rounding="nearest_ties_away". audio_policy=preserve_programme means preserve the supported source programme/timing through the preset-selected encoding; it does not promise an unchanged compressed bitstream. omit requires audio_settings=null.

For a LUT, dimensions/aperture are null, video/audio settings and image_quality are null, resize/padding are none, alpha_policy is opaque, background is null and platform_encoder_settings is empty. Its LUT-specific settings remain in the LUT export manifest.

Platform settings are restricted to the selected encoder capability's allowlist of JSON primitives, arrays and objects. They contain actual resolved codec/profile, colour and rate-control settings, not a live API object or an instruction to choose defaults later. The pinned capability record defines their translation to native API keys.

V1 resizing only downsizes, preserving source aspect ratio within one output pixel of rounding. content dimensions identify the requested unpadded image; encoded dimensions reflect any explicit even-edge padding. Apply grading at source resolution, then exact box-area resampling to the final clamped working-linear image, then output encoding. For alpha-bearing stills, resample premultiplied linear colour and alpha, then unassociate with the 1e-8 zero-alpha rule. Background compositing, if explicitly chosen, occurs in linear light before output encoding. Upsizing and arbitrary crops are outside baseline export.

The coordinator rejects a settings manifest that contradicts the preset, dimensions, profile, audio policy or codec capability. These settings are immutable inputs to caching, replay and output validation. The capability_record_digest is included in the export dependency closure; resolving a mutable registry ID is not sufficient. The recorded capability ID and record digest must agree with the snapshot and actual selected encoder.

## 8. Handles, repeated clips and metadata

Handles are extra source material before and after an edited range. The default editor handoff requests one second on each side, clipped to available source media. The manifest records requested and supplied handles separately. A transition requiring more than available handles is a preflight error unless the user chooses a flattened transition fallback.

Render unique media for each timeline occurrence/grade combination. Identical source files appearing in two positions with different grades must not collide by filename. Use clip-instance ID plus short recipe digest in filenames. Asset IDs and media hashes drive matching; a basename alone is insufficient.

Preserve source timecode when representable, along with reel/camera/scene/take identifiers and original source references in the handoff manifest. Generated media receives correct codec, dimensions, sample rate and output colour metadata. Keep original metadata as provenance, not as false claims about the newly encoded file.

MOV timecode needs a proper timecode track and association, not a comment string. If the selected platform writer cannot preserve the source timecode semantics, the export must disclose the limitation and retain exact source mapping in the manifest; it cannot claim a timecode-preserving handoff.

## 9. Capability discovery and local validation

At first run and after OS/app changes, MediaService constructs a capability record. The record includes machine/OS build, encoder/decoder identifiers, supported formats, hardware/software path, bit depth, alpha handling, colour-tag behaviour and test results.

A platform “supports codec” query is necessary but insufficient. Each enabled exporter must complete a short encode → decode self-test containing colour bars, a neutral ramp, a known frame counter and an audio impulse. Failed features remain disabled. A tested software fallback is permitted, but performance changes must be visible and the chosen path recorded.

Apple's M2 Pro specifications include media acceleration, and AVAssetWriter supports media writing [sources below]. Those platform facts do not establish ThemeGrade throughput, precision or every codec/profile combination.

## 10. Preflight, atomic completion and recovery

Before rendering:

1. Revalidate source/dependency hashes and file access.
2. Validate recipe/profile/codec compatibility and all requested masks' approval state.
3. Validate complete frame coverage, timing, audio layout and handles.
4. Reserve a unique output destination and estimate required disk space.
5. Confirm no destination aliases a source, existing artifact or another active export.
6. Create a temporary sibling output and manifest under a job lease.

Check cancellation between frames, audio blocks and writes. Failure/cancellation leaves the original and any previous completed export unchanged. Partial output is never announced as complete.

After encoding, close and flush the container, reopen it, validate its manifest properties and decode the first, last and selected middle frames. Verify audio duration/sync and expected file count. Compute output hashes. Atomically move the complete files/manifest into the reserved destination, then commit the completed ExportRecord. A multi-file bundle is first completed in a temporary directory and published by directory rename on the same filesystem.

A crash before publication produces an interrupted job. Resume only when a codec/container-specific checkpoint has been validated against the identical snapshot; the initial implementation restarts encoded files. Existing independently completed replacement clips may be reused by hash if their snapshots match.

## 11. Acceptance fixtures and tolerances

| Gate | Required result |
|---|---|
| M01 tagged sRGB PNG identity | Decoded/re-encoded PNG16 differs by at most one output code value per channel |
| M02 limited-range neutral | 8-bit Y=16/Cb=Cr=128 maps to black; Y=235 maps to white before encoding |
| M03 range metadata | Independently quantized full/limited BT.709 bars meet the single-range and paired interior-patch bounds in §4.2 before encoding |
| M04 10-bit pipeline | Inspect pre-encoder working buffers for the 1024-step synthetic neutral ramp; no 8-bit intermediate is introduced. Lossy codec output need not retain 1024 distinct values |
| M05 orientation | Asymmetric numbered-corner fixture is upright and unmirrored in preview/export |
| M06 CFR duration | Frame count and PTS match the frozen timeline exactly |
| M07 VFR preservation | All expected presentation intervals preserved in source-timing mode |
| M08 PCM sync | Audio impulse offset differs by no more than one audio sample after documented trim rounding |
| M09 ProRes smooth patches | Mean absolute normalized encoded-channel error <=0.003; maximum <=0.02 on declared patch interiors |
| M10 unsupported HDR | PQ/HLG/Log fixture rejected before grading, with identified profile issue |
| M11 cancel/failure | No final output publication; previous completed output and source unchanged |
| M12 two occurrences | Same source, two grades → distinct correct replacement files and references |
| M13 disk exhaustion | E_IO/E_RESOURCE_LIMIT, no completed manifest or truncated final file |
| M14 handles | Requested/supplied handles exact; source-boundary truncation recorded |
| M15 audio unsupported | Multichannel fixture rejected or explicit video-only choice; no silent downmix |

M09 measures controlled smooth fixtures, excluding the two-pixel boundary of chroma patches. It is not a quality guarantee on all footage. The separate codec benchmark must report PSNR/SSIM and human review for the chosen representative clips; colour-engine float tests remain independent of lossy-codec tests.

## 12. Sources and scope of claims

- [Apple AVAssetWriter documentation](https://developer.apple.com/documentation/avfoundation/avassetwriter) supports the native media-writer route.
- [Apple TN2310: Timecode support](https://developer.apple.com/library/archive/technotes/tn2310/_index.html) explains timecode tracks through AVAssetWriter/Reader.
- [Apple TN3104: Recording ProRes](https://developer.apple.com/documentation/technotes/tn3104-recording-video-in-apple-prores) documents ProRes writer configuration.
- [Apple M2 Pro MacBook Pro specifications](https://support.apple.com/en-gb/111340) document the hardware family; runtime gates remain mandatory.
- [Apple custom LUT documentation, S33](https://support.apple.com/en-by/guide/final-cut-pro/ver24f966423/mac) establishes the initial LUT handoff route.

All support ceilings, presets, bitrates, tolerances and phase assignments above are proposed ThemeGrade product contracts. They must be implemented and measured before being described as shipped capabilities.
