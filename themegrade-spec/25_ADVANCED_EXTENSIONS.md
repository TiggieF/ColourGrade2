# ThemeGrade — Versioned Extensions Beyond v1

Version: 1.0.0-spec. This document gives concrete extension boundaries so the first implementation remains coherent. None of the capabilities here is silently included in the `tg-color-1` recipe. P5 plugins are specified in [11_EDITOR_INTEGRATIONS.md](11_EDITOR_INTEGRATIONS.md); broader research and colour extensions require separate activation gates.

## 1. Capability contract

Every extension declares a stable capability ID, schema and engine versions, required runtime/dependency hashes, accepted input/output profiles, resource limits, export representability, replay strategy and acceptance report. Unsupported capabilities must be visible in an imported project. Do not remove an unknown operation and render the rest as though the grade were complete.

A capability can be `unavailable`, `installed_unvalidated`, `validated_experimental`, or `release_supported`. Only release_supported features appear as ordinary supported options. Experimental features are opt-in and write their status into provenance. A saved grade pins the capability/version that produced it.

## 2. Grain, halation and glow

Grain and halation are useful creative dimensions but they are spatial/temporal effects, not global colour mappings. The v1 engine has exposure, balance, contrast, curve, split-tone and saturation plus an optional validated LUT. There is no grain operation or random seed field in RecipeV1. The UI must not claim that a texture facet has been transferred when the renderer cannot express it.

The proposed extension capability is `texture_v1`, with a new recipe/engine version and operations placed after local colour adjustments and before appearance-lock restoration and final output encoding. An appearance lock therefore protects the selected baseline appearance, including the absence or presence of its original texture. If a user wants grain across a locked region, that is an explicit revised lock policy in a new recipe, not a silent exception.

### Grain contract to finalize in its implementation spike

Required fields are operation ID/version, unsigned 64-bit seed encoded as a decimal string, amount, size in source-pixel units, monochrome/colour mode, luminance-response curve, temporal mode and grain-space declaration. Temporal mode must distinguish a fixed pattern from deterministic evolving grain. Counter-based random samples derive from the seed, source presentation timestamp/frame identity, pixel coordinate and channel; rendering frame 20 before frame 10 gives the same frame-20 result. A stateful global RNG is prohibited.

The spike must select and publish the exact integer PRNG/hash, distribution, spatial filter, edge behaviour and floating-point tolerance before the operation becomes executable. Parameters without fixed mathematics remain disabled design fields. Evaluation separates intentional grain variation from unwanted grading flicker. Export of grain requires rendered media or a capable plugin; a .cube cannot represent it.

### Halation/glow contract to finalize

Required fields include threshold domain, luminance threshold, radius in source-pixel units, kernel definition, RGB weighting, intensity, blend rule and maximum halo/tile overlap. The effect uses an explicit working domain; a threshold in scene-linear light is not interchangeable with a display-encoded threshold. The kernel's finite support determines tile padding so full-frame and tiled renders match. Source dimensions and crop order must be pinned to prevent a host proxy from changing the look.

A future effect may be approved only after impulse/ramp fixtures, halo-border tests, CPU/Metal parity, out-of-order frame rendering and reference-image evaluation. Its performance must be measured separately from the cheap global grading pipeline.

## 3. Camera Log and wider-gamut SDR workflows

The local experiment stores a technical cube or Core Image settings and hashes alongside a separate SDR rendition. A grade replays that rendition directly. For new camera approvals, the project preserves a copy of the technical record per input. The decoder fingerprint describes the reported build versions. Independent camera charts and a portable chain from sensor original to approved rendition remain open. [Current limits and tests](../docs/archive/match-look-stage-plans.md#adaptive-lighting-and-camera-inputs)

The proposed release route uses a verified colour-management adapter, for example a pinned OpenColorIO configuration with explicit input transform and display/output transform. The adapter manifest must contain the configuration digest, official camera/profile identifier, transform IDs, working-space definition, interpolation/precision settings and export tags. “Log” by itself is not a valid profile name.

The implementation must determine whether the engine operates before or after the scene-to-display rendering transform. Applying v1 display-linear creative controls to scene-linear camera values without revising their semantics is prohibited. A working-space change requires a new engine version or an explicitly defined adapter stage with tested bounds. Keep technical normalization separate from the saved aesthetic so the same theme can adapt to cameras without copying camera-specific conversion mistakes.

Required validation includes official or independently verified reference charts, exposure sweeps, saturated colours, negative/out-of-gamut values, highlight roll-off, transform ordering and export/reimport. Each supported camera/profile pair is a registered capability, not a blanket claim of all-camera support. Sources S20 OpenColorIO and S21 ACES provide colour-management background; they do not automatically validate ThemeGrade's implementation.

### RAW development and reference interpretation

Under [TG-077](27_STAGE_PLANS.md#lighting-and-camera-roadmap), register still and video decoders separately per camera and recording format. Store the original digest, decoder/runtime hashes, development settings, colour interpretation and approved rendering for each input. Include the exact presentation sample and any time-varying development metadata for video. An embedded preview cannot stand in for full development. Treat a changed decoder or conversion as a proposed new interpretation requiring a fresh preview and approval.

Develop or normalise each input once into the documented matching space. Keep technical conversion outside reusable creative preferences. Compare a selected RAW or Log reference with its approved developed view. Require independently rendered controls, negative profile tests and offline export/reimport for [each supported pairing](../docs/archive/match-look-stage-plans.md#stage-11--qualify-mixed-sources-and-references). Stop if a pinned dependency is unavailable. Never guess a camera curve from a flat image.

### Adaptive lighting inside a shot

The development prototype compiles a reviewed correction into held and linear v1 keyframes, with none of the ramps crossing a cut, gap or skipped frame, and leaves the original recipe available for undo. The analysis session is transient. For release the [Stage 7](../docs/archive/match-look-stage-plans.md#stage-7--keep-a-look-through-lighting-changes) extension has its own version and defaults to off. Freeze the measurement space, approved anchor, exposure and chromatic adaptation model, smoothing and slew limits in seconds, confidence thresholds, gap handling and deterministic compilation rules before activation. Pin the analysis inputs, overrides and approved curve to the grade revision. Keep technical input conversion, time-dependent correction, creative look, appearance-lock restoration and output encoding in a tested order.

Never depend on mutable previous-frame state during render. A static LUT cannot represent this correction. Require exact range and lock preservation, out-of-order playback and export checks, measured drift and source-cadence review. Keep the [v1 video rules](06_VIDEO_AND_MASKS.md) intact. Use a new recipe or engine version for behaviour the existing evaluator cannot express.

## 4. HDR and delivery variants

HDR requires separate working/display/output semantics, metadata handling and perceptual validation. PQ, HLG and Dolby Vision are not interchangeable switches. The extension must state the intended mastering/display assumptions, peak/reference-white mapping, gamut mapping, tone mapping, bit depth, metadata ownership and SDR conversion route. Preview on an SDR screen must be labelled as a tone-mapped view.

An HDR grade and its SDR social-media derivative should be distinct export variants linked to a shared creative intent, not assumed pixel-equivalent. Test both export metadata and actual displayed appearance on appropriate devices. Unknown dynamic metadata cannot be copied while changing pixel meaning without an explicit validated workflow. This capability remains research/development until those requirements are implemented.

## 5. Learned reference adapters and richer personal models

Reference-conditioned research models may propose a LUT, bounded operation parameters or a full preview. Production application still passes through the validated recipe/renderer boundary. If a model can only output a generated image and cannot preserve content or produce a reproducible supported transform, it is an experimental preview tool and cannot masquerade as the normal grade engine.

Each adapter needs a license record for code and weights separately, a frozen checkpoint hash, supported profiles, input-size limits, runtime measurements, deterministic/provenance controls and held-out comparison with the deterministic reference fitter. A paper title is not a dependency. An unreleased checkpoint cannot block the baseline app.

A future personalized embedding or low-rank adapter must preserve theme isolation, original/result pairs, explicit feedback eligibility, revocation and version pinning. Compare it with structured memory/retrieval and the small contextual ranker. Activate only when it improves held-out results for the intended theme without increasing constraint violations. If data is insufficient, retaining the simpler method is valid product behaviour.

## 6. Local multimodal planner

The model interface in 08 supports local inference, but no unverified local checkpoint is required for v1. An installed local model must pass the same structured-proposal and vision capability checks as a cloud adapter, and its actual output quality must be evaluated. Device memory and latency are measured with the app running; theoretical model size is not sufficient.

The optional RTX 2070 Super can be used for a separate research/evaluation worker if the owner chooses to configure it. It is not a required server for the Mac app. A network-connected workstation worker would need authentication, encryption, cancellation, artifact transfer and an explicit trust/consent contract; the private local-pipe protocol is not safe to expose directly on a LAN.

## 7. Windows and additional editors

**Deferred.** The Windows port and new editor plugins are deferred to a future release by owner decision on 13 December 2026. Keep the core and recipes portable; plan no Windows work until this is revisited.

The C++ core and JSON recipes are designed for portability; SwiftUI is a Mac shell. A Windows release requires a separate desktop UI, media/codec service, secure credential store, packaging, GPU backend and host test matrix. SQLite data and content-addressed assets can be portable, but macOS bookmarks are not. Project bundles resolve portable media references and request relinking on another OS.

Resolve integration initially uses rendered media/LUT exchange and later OFX. Additional editors should use their documented effect APIs or validated interchange formats. Do not promise native editable colour-node conversion merely because an editor can load a LUT or render an OFX effect. Match the shared renderer first; add host-native parameter mapping only for a tested representable subset.

## 8. Team collaboration and SaaS

Accounts, collaborative editing, cloud media storage, billing and shared model training are outside v1. Adding them changes privacy, concurrency and ownership substantially. A future design needs per-user/project permissions, version conflict handling, explicit reference-media rights, upload budgets, encryption/key management and a deletion model. Do not add a backend solely to store preferences that already work locally.

## 9. Extension readiness checklist

An extension is ready for coding only after its input/output schema, exact semantics, failure modes, deterministic fixtures and acceptance thresholds are written. It is ready for users only after runtime and perceptual evidence pass. The first backlog deliberately completes P0–P4 before these research branches. This document preserves the paths for later work without weakening the initial implementation contract.
