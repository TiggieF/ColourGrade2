# ThemeGrade — Colour Engine and Grading Mathematics

Version: 1.0.0-spec. Engine semantics: tg-color-1. Applies to P0–P5. Normative.

## 1. Purpose and boundary

This document defines a reproducible SDR pixel transform. It is the authority for colour profiles, operation names, parameters, interpolation, clamping, reference fitting and LUT export. A planner chooses validated parameters; it never supplies executable shaders or unrestricted mathematical expressions. Every rendered version MUST preserve the source media and pin its recipe, input interpretation, engine version and referenced artifacts.

The baseline changes colour and tone while retaining spatial geometry. It does not claim that clipping preserves tonal detail, that a LUT recreates different lighting, or that a reference image contains recoverable camera metadata. Grain, halation, relighting, denoising, sharpening, optical blur and texture generation are outside tg-color-1. They require separately versioned operations.

## 2. Profiles and sample interpretation

### 2.1 Accepted profile identifiers

| ID | Primaries / white | Encoded-to-working conversion | Permitted initial use |
|---|---|---|---|
| srgb_display_v1 | Rec.709/sRGB primaries, D65 | Piecewise sRGB display EOTF below | Tagged sRGB stills and explicitly declared sRGB SDR media |
| rec709_bt1886_zero_black_v1 | Rec.709 primaries, D65 | V raised to 2.4 | SDR Rec.709 video viewed on the specified ideal zero-black reference display |
| linear_rec709_d65 | Same | Identity | Internal renderer buffers only; not a user-import profile |

Working RGB is normalized display-linear RGB with reference white 1.0. The luminance vector is exactly w = (0.2126, 0.7152, 0.0722), so Y = w dot RGB. This is a practical display-referred SDR baseline; it is not a scene-referred exposure reconstruction.

For srgb_display_v1, use the following functions. Their low linear branches explicitly extend to negative intermediate values:

~~~
decode_srgb(V) =
    V / 12.92                              if V <= 0.04045
    ((V + 0.055) / 1.055) ** 2.4           otherwise

encode_srgb(L) =
    12.92 * L                             if L <= 0.0031308
    1.055 * L ** (1 / 2.4) - 0.055         otherwise
~~~

For rec709_bt1886_zero_black_v1:

~~~
decode_709_display(V) = V ** 2.4
encode_709_display(L) = L ** (1 / 2.4)
~~~

These equations intentionally do not invert the BT.709 camera OETF. Rec.709 primaries, a BT.709 signal tag and the display EOTF describe different things. The application MUST label its selected interpretation “Rec.709 SDR — gamma 2.4 reference display” and MUST NOT describe it as camera-linear decoding. A video transfer tag identifying BT.709 is eligible for this explicitly recorded display interpretation; it does not prove the camera's exact rendering history.

The sRGB equations are extended above 1.0 and below zero internally where specified. Negative values use the low linear branch and are never passed to a fractional power. Profile conversion uses working linear light, not a direct change of metadata labels. Unknown ICC profiles, Display P3, unverified Log, PQ, HLG, RAW and Dolby Vision require a validated future adapter or fail with E_COLOR_PROFILE_UNKNOWN / E_UNSUPPORTED_MEDIA.

### 2.2 Decode contract and alpha

The core accepts orientation-normalized, top-left-origin, interleaved float32 RGBA with an explicit stride and profile. External decoding MUST perform sample-range and YCbCr-to-RGB conversion exactly once, as specified in 10_MEDIA_AND_EXPORT.md.

Core input alpha is straight, finite and in [0,1]. A decoder receiving premultiplied RGB MUST unassociate it before the core. At alpha <= 1e-8 it MUST set RGB to zero; otherwise it divides premultiplied RGB by alpha. The core preserves alpha. At alpha zero it emits zero RGB. Colour operations never infer a background colour.

Finite encoded RGB outside [0,1] is clamped on import into this bounded SDR pipeline and counted as input_range_clipped. Any NaN or infinity in decoded samples aborts the asset's render with E_UNSUPPORTED_MEDIA. Alpha outside [0,1] is an invalid decode result, not silently repaired.

An internal working-linear buffer may bypass decoding only when its provenance includes the source profile, conversion version tg-color-1, media digest and source time. These MUST match the recipe and render request. “Looks linear” is insufficient.

## 3. Recipe contract and fixed operation order

RecipeV1 has the following required fields; the complete machine schema is owned by 09_DATA_MODEL_AND_STORAGE.md.

~~~
schema_version: "1.0.0"
engine_version: "tg-color-1"
source_asset_id: UUIDv7
clip_instance_id: UUIDv7
input_profile_id: one of the two accepted encoded profiles
working_space_id: "linear_rec709_d65"
output_profile_id: one of the two accepted encoded profiles
global_ops: OpsV1
global_keyframes: []
global_lut: null or LutRefV1
local_layers: []
appearance_locks: []
~~~

An OpsV1 contains exactly six objects in the order below, with shape {op_id, params}. Unknown operations, duplicate operations, missing parameters, additional parameters and out-of-range values fail E_SCHEMA. The coordinator MAY fill defaults while constructing a proposal; stored recipes MUST contain every value explicitly.

| Order | op_id | Parameters and units | Bounds | Identity/default |
|---|---|---|---|---|
| 1 | exposure | ev, stops | [-4,4] | 0 |
| 2 | balance | warmth, tint, normalized creative controls | Each [-1,1] | Both 0 |
| 3 | contrast | amount, dimensionless | [0.5,1.5] | 1 |
| 4 | curve | y, five encoded-domain ordinates | Five finite nondecreasing values in [0,1] | [0,0.25,0.5,0.75,1] |
| 5 | split_tone | shadow_rgb, highlight_rgb | Each is three finite values, each in [-0.1,0.1] | Both [0,0,0] |
| 6 | saturation | amount, dimensionless | [0,2] | 1 |

Decode → photo detail → masked lighting → global OpsV1 → optional global LUT and local contrast → remaining local layers → appearance locks → final gamut clamp → output encoding. Keep the relative order of layers within each pass. Identity operations SHOULD bypass computation, but bypasses MUST meet the same numerical gates.

### 3.0 Photo detail

A still recipe MAY carry an optional `detail` object: `sharpness` and `texture` in [0,1], the measured `blur` (Gaussian sigma in source pixels, [0,3]), `edge` (the source's longest side in pixels), `grain` and eight `noise` levels from dark to bright, all on encoded luma. A recipe without it keeps its original canonical document and digest. The host applies it to the decoded photo before the engine runs, so `tg-color-1` never sees it and its gates are unchanged. An appearance lock's baseline uses the detail saved with that baseline.

It changes encoded Rec. 709 luma only and scales linear RGB by the resulting ratio. First a Wiener filter for the measured blur runs in linear light. Then a guided filter at two sizes raises texture. Both are weighted by how far the variance around the local mean is above the noise, and both are held to the range of the pixels around them with a small allowance. Blur and grain scale with the rendered size. Video and .cube export don't support it. The method and its pass marks are in [N21](../docs/next-stage-plans.md#n21--clearer-photos).

### 3.1 Exposure

For linear colour C:

~~~
C' = C * 2 ** ev
~~~

Exposure is a creative gain on the normalized signal, not a promise to recover clipped camera highlights. Intermediate values above 1.0 are retained until a specified domain clamp.

### 3.2 Balance

Let a = warmth and b = tint. Define:

~~~
gR = 2 ** ( 0.25*a - 0.125*b)
gG = 2 ** ( 0.25*b)
gB = 2 ** (-0.25*a - 0.125*b)
normalizer = 0.2126*gR + 0.7152*gG + 0.0722*gB
C' = C * (gR,gG,gB) / normalizer
~~~

Multiplication and division are channel-wise. Positive warmth increases red relative to blue. Positive tint increases green relative to red/blue. The UI MUST label this tint direction; it MUST NOT present the parameter as a camera Kelvin or standardized mired value. The normalization preserves the luminance of a neutral white before clipping.

### 3.3 Contrast

Use pivot p = 0.18 and epsilon = 1e-8:

~~~
Y = dot(w,C)
scale = (max(Y,epsilon) / p) ** (amount - 1)
C' = C * scale
~~~

This changes contrast around a fixed linear-luminance pivot while preserving pre-clamp RGB ratios. It leaves zero black at zero and leaves a neutral 0.18 unchanged. The fixed epsilon defines behaviour near black and avoids division by zero.

### 3.4 Tone curve

The fixed encoded-domain abscissae are x = [0,0.25,0.5,0.75,1]. Each channel is encoded with the extended sRGB function, mapped through the monotone piecewise-linear curve, then decoded with extended sRGB:

~~~
u = encode_srgb(C_channel)
v = piecewise_linear(x,y,u)
C'_channel = decode_srgb(v)
~~~

For u within [x_i,x_(i+1)], use v = y_i + (y_(i+1)-y_i)*(u-x_i)/(x_(i+1)-x_i). At an exact knot, either adjacent interval returns the same value. For u > 1, use v = y_4 + 4*(y_4-y_3)*(u-1). For u < 0, use v = y_0 + 4*(y_1-y_0)*u. This signed extension is required because a local layer may receive negative intermediate channels from prior split tone or saturation. The low linear branches of sRGB encode/decode preserve these values. No implicit clamp occurs at a local-layer boundary.

This is a shared creative curve domain even when the source/output is Rec.709 video; it is not an undocumented conversion of the source profile. Equal neighbouring ordinates are permitted and intentionally flatten that range. Automatic fitting MUST NOT create a nonmonotone curve. Independently moving five RGB channels is not supported: one curve applies to all three channels.

### 3.5 Split tone

Let vS and vH be the two supplied RGB vectors. Remove their luminance component:

~~~
dS = vS - dot(w,vS)*(1,1,1)
dH = vH - dot(w,vH)*(1,1,1)
y = clamp(dot(w,C),0,1)
s = 4*y*(1-y)**2
h = 4*y*y*(1-y)
C' = C + s*dS + h*dH
~~~

The weights are zero at exact black and white. The operation preserves linear luminance before clipping. Intermediate negative RGB is allowed after this stage; the subsequent saturation operation is linear and accepts it. The final clamp and diagnostics report lost gamut.

### 3.6 Saturation

~~~
Y = dot(w,C)
C' = Y*(1,1,1) + amount*(C - Y*(1,1,1))
~~~

Amount zero is luminance-preserving monochrome. Amount one is identity. This is not a perceptually uniform saturation operator. Its limitations MUST be reflected in user tests; the application MUST NOT silently replace it with a host's differently defined saturation control.

## 4. Optional global LUT and interpolation

LutRefV1 contains sha256, size, strength and input_domain. Size MUST be 17, 33 or 65. Strength MUST be in [0,1]. Input domain MUST be srgb_encoded_v1. A LUT has N cubed RGB vertices, each finite and in [-0.5,1.5]. Values past black and white let a table bend where a colour clips; the final gamut clamp comes later. The artifact digest is the SHA-256 of canonical manifest bytes; that manifest includes the SHA-256 of the canonical float32 vertex blob and its size/domain. The dependency is therefore bound transitively. Arbitrary parser-dependent ordering is forbidden.

LutManifestV1 has exactly schema_version="1.0.0", artifact_type="lut3d", size, input_domain="srgb_encoded_v1", output_domain="srgb_encoded_v1", vertex_order="r_fastest", vertex_format="rgb_float32le", vertex_blob_sha256 and source_file_sha256. The source-file digest is nullable for generated tables. The manifest's size must match the recipe reference and the vertex byte length must be size**3*3*4. Canonicalize its JSON using the pack's RFC8785 rules before hashing. The recipe's sha256 refers to this manifest digest, not to arbitrary original .cube file bytes.

Vertex order is red-fastest: index = r + N*(g + N*b), followed by RGB output channels. Values are little-endian float32 in the canonical artifact. Importing a .cube file requires a single 3D table of 2 to 65 points a side. A missing domain means 0 to 1; any other domain, a 1D table or a shaper fails E_UNSUPPORTED_MEDIA. Other sizes are read trilinearly onto 33 points (below 17) or 65. Values are held to [-0.5,1.5]. The caller declares the encoding. A table made for Rec. 709 values is fitted again for sRGB steps before it is stored, because the engine reads every table in sRGB.

For each channel u in [0,1], set f=u*(N-1), i=min(floor(f),N-2), t=f-i. Interpolate the eight vertices with the product weights (1-tR or tR), (1-tG or tG), and (1-tB or tB). At u=1, i=N-2 and t=1. Trilinear interpolation is normative; tetrahedral interpolation is not an interchangeable implementation.

~~~
bounded = clamp(C,0,1)
u = encode_srgb(bounded)
mapped = decode_srgb(trilinear_lut(u))
C' = (1-strength)*C + strength*mapped
~~~

At strength zero the entire LUT stage is bypassed. At nonzero strength, the number of channels changed by the bounded-domain clamp is recorded as lut_domain_clipped. Alpha does not enter a LUT.

## 5. Local layers, locks and animated controls

Local layers apply the same six operations to the current linear image. For a layer mask M, scalar opacity o, and local transform F:

~~~
m = clamp(M,0,1) * o
C_next = (1-m)*C_current + m*F(C_current)
~~~

A local layer with `placement` set to `before_grade` adjusts only exposure, warmth and tint on decoded linear pixels. This restriction applies to every keyframe. Omit `placement` for ordinary local layers to preserve existing canonical bytes. Reject other values. Each pass follows array order and a later layer sees the earlier result. Masks are sampled at source presentation time and normalized source coordinates according to 06_VIDEO_AND_MASKS.md. Global LUTs are not allowed inside local layers in v1. A layer inactive outside its half-open source range is an exact identity.

Global and local keyframes contain source_time, a complete OpsV1 and an outgoing interpolation value of linear or hold. Numeric parameters interpolate component-wise. Interpolating two valid monotone curves this way preserves monotonicity. Before the first keyframe, use the static OpsV1. After the last, hold the last. Between anchors, use the earlier anchor's outgoing interpolation. The exact-time upper anchor takes precedence. Arrays, operation order and LUT artifact identity do not interpolate.

Appearance locks are evaluated after all local layers. They restore a pinned baseline render under a tracked mask, not an imagined “natural skin colour.” Masks equal to one restore all three baseline channels; feathered edges blend. Locks never modify alpha. Baseline dependencies MUST be acyclic and limited to depth 16. See the lock conflict and compositing rules in 06.

## 6. Final clamp, output and preview

After local processing and locks:

~~~
final_linear = clamp(C,0,1)
encoded = encode_profile(final_linear, output_profile_id)
~~~

Diagnostics separately count negative and greater-than-one channels before final clamping, and report per-frame affected-pixel fractions. A warning means the chosen grade exceeded the bounded gamut; it is not proof the original camera clipped.

The core returns straight-alpha float32 RGBA. Premultiplication, integer quantization and codec conversion occur only in the explicit exporter. A still exporter that supports transparency MUST preserve alpha; opaque video exports require opaque input or an explicit background-compositing choice.

A validated export conversion plan may request output_stage=final_working_linear and receive the final clamped linear buffer for one explicitly selected output encoding by MediaService; it must not request a second creative pass. A preview may request view_profile_id=srgb_display_v1 from the same final linear image without changing the saved recipe's output_profile_id or digest. The OS display/ICC conversion is a separate viewing step. Export MUST use the pinned output profile. A screenshot of an OS-managed preview is not an export reference. Cache keys include purpose, view profile and display-configuration digest.

## 7. Deterministic reference-fit baseline

P1 reference.fit requires no learned checkpoint. It proposes a bounded starting match for a selected source/reference frame pair while preserving the supplied base recipe. It does not certify semantic equivalence or perfectly separate visual attributes.

### 7.1 Facets, base state and strength

ReferenceFitOptionsV1 contains allowed_facets (a nonempty unique array of the enum values below) and strength (finite in [0,1], default 1). Default facets are all six supported global facets. The supplied base recipe and selected source time are mandatory. Resolve its global keyframes at the selected sample PTS before fitting. Never reset a nonidentity base to identity.

| Facet ID / UI label | Parameters eligible for fitting | Baseline status |
|---|---|---|
| palette / Colour palette | balance.warmth, balance.tint | Supported global approximation |
| exposure / Exposure | exposure.ev | Supported; user can omit it to retain this parameter |
| contrast / Contrast | contrast.amount | Supported |
| shadow_depth / Shadow depth | curve.y[1] | Supported curve approximation |
| highlight_softness / Highlight softness | curve.y[3] | Supported curve approximation |
| saturation / Saturation | saturation.amount | Supported |
| skin_treatment / Skin treatment | No eligible global parameter | E_OUT_OF_SCOPE until a separately validated paired-mask local-fit adapter exists |

Facet selection freezes all unmapped parameter values exactly. It does not guarantee that those perceptual properties remain visually identical: colour balance can affect luminance and contrast can affect perceived saturation. The UI must state this coupling. Curve endpoints y[0], y[2], y[4], split-tone vectors and any global LUT remain frozen.

The baseline global fitter rejects a base containing local layers or appearance locks with E_OUT_OF_SCOPE; it must not ignore those dependencies. The P3 user can still make reviewed local corrections/locks manually or through bounded proposals. Automatic skin-reference matching is not silently claimed by that feature. A static global LUT is permitted only when its verified artifact is supplied and included in candidate rendering.

### 7.2 Statistics and objective

1. Decode source and reference with their recorded profiles.
2. Build 64 by 64 linear-light box-area analysis images without cropping. Exclude alpha below 0.99 and require at least 1024 remaining samples in each.
3. Render each candidate through the frozen base's global pipeline with only eligible controls replaced.
4. Compute linear-luminance quantiles at 0.05, 0.25, 0.5, 0.75, 0.95. Sort n values; use index q*(n-1) and linearly interpolate adjacent order statistics.
5. Compute mean chromaticity mu: average C/max(sum(C),1e-8) over pixels. Separately compute mean chroma d=mean(sqrt(sum((C-Y)**2)/3)).

Statistics use the candidate's final clamped image. Let f be the pre-clamp fraction of pixels with an out-of-range channel. For selected scalar controls theta with base theta0 and widths w below:

~~~
R = sum_over_selected_controls(((theta-theta0)/w)**2)
J = mean_over_5_quantiles(
        (log2(max(q_candidate,1e-4)) - log2(max(q_reference,1e-4)))**2)
    + 10*sum((mu_candidate-mu_reference)**2)
    + 4*(d_candidate-d_reference)**2
    + 0.05*R + 20*f
~~~

Use different variable names for mu (three-component chromaticity) and d (scalar chroma). The base's objective is measured, not assumed zero.

### 7.3 Bounded search

Visit eligible controls in this fixed order: exposure.ev, balance.warmth, balance.tint, contrast.amount, curve.y[1], curve.y[3], saturation.amount. Start from the evaluated base OpsV1.

| Control | Search interval around base | Regularizer width w |
|---|---|---|
| exposure.ev | Base +/-1, intersect [-4,4] | 1 |
| warmth / tint | Each base +/-0.5, intersect [-1,1] | 0.5 |
| contrast.amount | Base +/-0.25, intersect [0.5,1.5] | 0.25 |
| curve.y[1] | Base +/-0.1, intersect [y[0],y[2]] | 0.1 |
| curve.y[3] | Base +/-0.1, intersect [y[2],y[4]] | 0.1 |
| saturation.amount | Base +/-0.5, intersect [0,2] | 0.5 |

Optional fit_bounds may narrow these intervals but must contain the base value. Invalid/empty intervals fail E_CONFLICT; widening the baseline bounds is prohibited. A zero-width interval is frozen.

Run three passes. For each selected scalar, evaluate 5, then 9, then 17 evenly spaced points spanning its fixed feasible interval in the corresponding pass. Include the current and base values, deduplicate exact numeric duplicates and sort ascending. Keep other current values fixed. Select minimum J; ties within 1e-12 prefer the value nearest the base, then the smaller numeric value. At most 260 candidate evaluations are required for all seven scalars, including the initial base. Cached identical candidates may avoid repeated rendering.

After fitting, apply strength by parameter interpolation theta_final=theta0+strength*(theta_fit-theta0) to eligible controls only. This is interpolation of grading parameters, including exposure in stops; it is not an additional renderer blend. Interpolated monotone curves remain valid because frozen neighbours and feasible bounds are retained. Re-evaluate the final objective. If improvement over the base is below 1e-6, return an exact no-op/base result.

### 7.4 Output and scope

Return the complete candidate OpsV1, exact changed parameter paths, options/bounds, base/source/reference digests, fitted/final/base objectives and clipping diagnostics. When a curve ordinate changes, the wire edit replaces the complete /global_ops/3/params/y array under 08; unselected ordinates remain identical and selected index names are provenance only. The coordinator applies those edits through the source-range compiler in 06, preserving unaffected source samples; it must not overwrite global_ops and thereby discard existing keyframes. The worker never updates the database.

The UI describes the result as a statistical starting match. A reference dominated by sky may be inappropriate for an interior. Video reuses a creative recipe with explicit shot-specific compensation under 06, rather than fitting an unrelated grade independently on every frame.

### 7.5 Match Look fitter

The optional top-level `fit_version` value `deterministic_reference_fit_v2` selects the Match Look objective on `reference.fit`. Omitting the field selects the B2 baseline in sections 7.1–7.4. Unknown versions fail `E_VERSION`. The new fitter uses the same source and reference identity checks, global renderer, analysis grid, search order for existing controls, and strength interpolation. Local layers and appearance locks remain outside this objective.

Match Look adds the selectable `shadow_colour` facet. It can change the three `split_tone.shadow_rgb` components, visited in RGB order after the existing controls. Each interval is base ±0.08 intersected with [-0.1, 0.1], with regularizer width 0.08. An edit replaces the complete shadow vector and reports changed component paths separately. `highlight_rgb` remains frozen. This is a tonal-range colour operation within the existing engine, so recipe and renderer versions stay unchanged.

Choose analysis samples from the rendered base and decoded reference independently. After the baseline opacity check, retain samples where linear luminance is at least 0.01 and no channel reaches 0.995. Shadow-colour samples also need linear luminance at most 0.25. Base sample membership stays fixed during the search. Require 1024 usable samples on each side for any fit, and 128 shadow samples on each side to activate `shadow_colour`. Hold any unsupported facet at the base value. This avoids drawing a colour target from near-black or clipped pixels, and does not attempt to infer whether scene elements in the two inputs correspond.

Tone statistics are log2 luminance quantiles at [0.10, 0.25, 0.50, 0.75, 0.90], with floor 1e-4 and the interpolation in section 7.2. Exposure compares absolute medians. Contrast compares all four nonmedian quantiles relative to the median. Shadow depth and highlight softness compare the two quantiles below and above the median respectively. Each selected tone facet adds its mean loss. The loss for an absolute residual d in stops is d² up to 0.5 and d − 0.25 above 0.5. Relative tone and normalized colour measurements therefore do not use a target mean brightness to stand in for the creative treatment.

For valid samples, compute each pixel's chromaticity as RGB/max(sum(RGB),1e-8). A selected palette adds 20 times the squared Euclidean difference between componentwise median chromaticities. Saturation adds 12 times the squared difference between the median per-pixel Euclidean distances from neutral (1/3, 1/3, 1/3). Shadow colour adds 40 times the squared Euclidean difference between componentwise median chromaticities on the shadow subsets. Add 0.01 times R from section 7.2 plus 20 times the source's pre-clamp clipped fraction. Discard settings that increase the source's estimated clipped fraction by more than 0.005 over the base. Assess strength interpolation against the same constraint and keep the exact base if the final improvement is below 1e-6. These are analysis proxy statistics. Full-resolution clipping and perceptual acceptance are separate checks.

The result includes `fit_version`, `fit_status` and sorted `fit_limited_facets` in addition to the existing output. A successful change uses `matched`. An exact base uses `kept_base_zero_strength`, `kept_base_weak_evidence` when all requested facets lack usable samples, or `kept_base_no_improvement` when the final candidate cannot improve on the base within the constraints. If some facets lack support, the fitter can report `matched` for the supported changes and list the skipped facets. Record the version with candidate provenance. Objectives are comparable within a version; footage and customer acceptance determine comparative quality across versions.

### 7.6 Paired region sampling

A Match Look v2 request can supply `paired_regions`, with exactly two entries named `source` and `reference`. Each has an `image_sha256` that matches its selected staged derivative and `bounds_ppm` containing four ordered edges `[left, top, right, bottom]`. Edges are integer millionths from 0 through 1,000,000 in the derivative's oriented raster, measured from its top-left. The right edge must exceed the left edge, and the bottom edge must exceed the top edge. Validate both image identities, both selections, and their exact frame and job scope using the fit request's existing bindings. Return `paired_regions_sha256` as the canonical digest of those selections for caller verification and retention with the fitted version.

Apply the two selections independently before area resampling. For an axis of length n, the inclusive first pixel is `ceil(lower * n / 1,000,000)` and the exclusive end is `floor(upper * n / 1,000,000)`, evaluated with integer arithmetic. This admits only derivative pixels wholly inside the selected rectangle. If either crop has an edge shorter than 16 pixels or fewer than 256 derivative pixels with alpha at least 0.99, it contributes no analysis samples. Retain the same usable sample thresholds and weak-evidence return described above. A missing or invalid member fails the request. A geometrically valid region with too little support leaves the base intact.

The fitter returns operations evaluated against its supplied analysis input. Applying a result as a local layer requires native rendering of the frozen input at that layer position, an identity fitter base for that derivative, an explicit reviewed mask, and normal appearance-lock restoration and export checks. The selected rectangles narrow statistical sampling and do not author a mask, alter timeline state, or authorize a project-wide grade.

### 7.7 Scene-aware fitter

The `fit_version` value `deterministic_reference_fit_v3` is the default of the main Match to Reference. It keeps the identity checks, analysis grid, controls, usable-sample thresholds, weak-evidence return and strength interpolation of section 7.5. It replaces the assumption that the reference should be copied measurement by measurement.

1. Search the section 7.5 objective over every v3 control with the default bounds, ignoring facet selection. Call the result the compared candidate.
2. Measure the rendered base and the reference in CIELAB (D65): lightness quantiles, colour by lightness quarter, near-neutral colour, chroma, spread and clipping, 44 values in all. A stored linear table maps them to a likely look, with each control expressed as a share of its radius and clamped to [-1, 1]. `tools/evaluation/match_scenes.py train` writes the table as the closed-form answer of one ridge regression.
3. Hold weak estimates back. With s the importance-weighted length of an estimate, multiply it by s³/(s³ + d³), where d is 0.33 for the reference and 0.7 for the photo. The look to apply is the reference's estimate minus the photo's own.
4. Trust the comparison by t = 1/(1 + (c/(3(1 + g)))⁴). Here c is the mean quantile distance between the compared candidate and the reference along 13 CIELAB directions, and g, from 0 to 1, says how well light and dark fall in the same places in both pictures.
5. Move each selected control by t times the compared move plus 1 - t times the estimated look, within the control's radius and the request's bounds. Unselected facets keep the base value exactly.
6. Scale the whole move down, by eight halvings, until at most 2% more of the photo than in the base goes above 1.15 in any channel, and at most 2% more goes below -0.03, both before the final clamp. This replaces the clipping rule of section 7.5 for v3.

7. When t is below 0.5, make four other readings in the same way: **careful**, half of each move; **stronger**, the reference's estimate without holding it back; **warmth_is_light**, with warmth and tint at the base; and **warmth_is_edit**, with warmth and tint from the compared candidate. The two warmth readings need a selected palette. Render the first answer and each reading on the source samples, and keep a reading only if its mean CIELAB distance from the first answer and from every reading kept before it is at least 3. Strength applies to each reading as to the first answer.

The result adds `fit_same_scene` (t) and `fit_reference_look` (the largest component of the reference's held-back estimate). When readings were kept it also adds `fit_alternatives`, a list of `{kind, candidate_ops}` in the order above, and `fit_choice_reason`: `warmth` if a warmth reading was kept, otherwise `strength`. The caller shows them beside the first answer and says why, and MUST NOT pick one itself. The objective fields still report the section 7.5 distance for comparison, but do not decide whether a v3 result is kept. A v3 request must not contain `paired_regions`: chosen regions already say what corresponds and use v2. When t is low, the caller must say that the pictures show different scenes and that warmth may come from the light.

### 7.8 Copied mood

The `MoodLUT` fit serves an explicit request, Copy the Mood, to give a photo the light and colours of a reference that shows something else. It runs natively, without `reference.fit`, and returns a 33³ `.cube` with encoded-sRGB input and output. It MUST NOT be chosen automatically, because it copies warmth that section 7.7 holds back.

1. Render the photo without any table, reduce both pictures to 256 pixels on the long edge, and keep opaque pixels. Return nothing if either has fewer than 256. Convert to Oklab, with L for lightness and (a, b) for colour.
2. Tone: at 41 lightness levels, interpolate 0.35 times the difference of the two lightness quantiles (49 of them, 2% to 98%), each limited to ±0.10. Smooth it, limit the slope of the curve to [0.5, 1.7], keep it rising and keep black and white in place.
3. Colour: at each level, take the weighted mean colour and the mean distance from it, with a Gaussian weight of width 0.08 in lightness. Blend both with the picture's overall median by 0.03 parts. Read the reference at the moved lightness.
4. The offset at a level is the reference's mean minus 0.25 times the photo's, times d²/(d² + 0.03²), where d is the distance between the means. Its length is limited to 0.09 by a tanh, and it fades out toward black and white. The gain is the ratio of the two distances, each plus 0.02, within [0.65, 1.25].
5. For each table colour, apply the gain around the photo's mean and add the offset divided by 1 + (r/0.12)², where r is the colour's distance from that mean. Hold back 70% of both for skin: hues near 53° with a width of 17°, and a chroma from about 0.03 to 0.17.
6. Bring a colour outside sRGB back by lowering (a, b) only.

The light and colour of the change have separate strengths, each from 0 to 1. Light moves each lightness part of the way from where it was to where step 2 puts it. Colour scales the sum of step 5's two changes. At full strength the table is the one above, to the bit. While the two strengths are equal the caller may instead blend the full table with the table's strength.

A photo used as its own reference MUST change by no more than rounding. The recipe's other adjustments stay, and any earlier table is replaced, which the caller must say before saving.

## 8. Exporting an ordinary .cube LUT

A LUT export is one .cube file with the static global transform, including decode and encode, between the recipe's own encodings. Comments in the file state the encoding and the measured closeness. Nothing else is written.

A table carries only colour. Local layers, appearance locks, photo detail and local contrast are left out, and a changing grade gives the colours of the frame on screen. The app MUST say what is left out before the file is saved.

**Values.** Sample the transform on a grid of 2N-1 points a side, before the final clamp, and encode past 0 and 1 (below 0 the curve is mirrored). Writing these values down is worst where colours clip, because the bend falls inside a cell. So the N-point table is moved to lower the squared error at those 2N-1 points, with one exception: where the right answer is 0 or less, anything at or below 0 is right, and where it is 1 or more, anything at or above 1 is. The problem is convex. Twelve averaged-correction steps of size 4/3 start from the sampled values, with every value held to [-0.5,1.5]. An app that clips the table's own values first shows about what the sampled table would.

**Size and closeness.** Compare the table, read trilinearly and clamped, with the direct renderer on two groups of 100,000 deterministic colours. A radical inverse h_b(n) reverses the base-b digits of n=1..100,000 across the radix point.

1. Even: (h_2, h_3, h_5).
2. Near grey, and denser in the dark: each channel is h_2^2 + 0.6 h_3 (h_b - 0.5) for b = 5, 7 and 11, held to [0,1]. Tables are weakest near black, and even colours hardly reach it.

A colour's error is its largest absolute encoded-channel error. A group's error is the one that all but 1 colour in 10,000 stay within, and the table's error is the larger of the two. Use 33 points a side when it is <=2/255, and 65 otherwise. Every grade gives a file. The app describes the closeness in words: "Looks the same" up to 2/255, "Very close" up to 5/255, and "Strong colours differ a little" above that. [The limits are checked on real photos](../docs/improvement-plan-2026-12-17.md#n22--fix-what-is-broken).

Write decimal vertices with nine significant digits, LF newlines and red-fastest ordering.

## 9. Numerical and deterministic requirements

Parameters, masks, LUTs and frame buffers MUST be finite. The supported working RGB magnitude is abs(channel)<=1e6 after every operation, LUT, local composite and lock stage. Exceeding this numerical resource domain aborts the frame with E_RESOURCE_LIMIT and subcode NUMERICAL_RANGE_EXCEEDED; it does not clamp or silently alter the grade. This explicit bound prevents extreme stacked gains/contrasts from overflowing float32. Reference fitting discards out-of-domain candidates and returns a no-op with diagnostics if no improvement is eligible. JSON rejects NaN/infinity. Corrupt artifact hashes fail E_IO. An unexpected internal nonfinite result fails E_INTERNAL and leaves no completed output file.

The CPU reference computes intermediate arithmetic in float64 and emits float32. The Metal backend uses float32. Fast-math transformations that violate the conformance bounds are forbidden. The identity bypass is exact for finite normalized working samples before encoding; profile round trips use the stated tolerance because transfer thresholds are rounded constants.

tg-color-1 has no random operation. It MUST NOT call a random-number generator. Reference fitting, tie-breaking and sample selection are deterministic. Future stochastic operations require an explicit algorithm/seed contract and a new engine version.

| Gate | Required bound |
|---|---|
| CPU analytic fixtures, normalized encoded RGB | Maximum absolute error 2e-6 |
| CPU vs Metal conformance frames | Maximum absolute channel error 2e-5 and no invalid samples |
| Alpha round trip through core | Exact float32 equality |
| Different frame request orders | Same backend output bytes for the same request/cache key |
| Lossy codec exports | Separate media gates; never compared bit-for-bit with float buffers |

## 10. Required fixtures

Unless stated otherwise, these are working-linear RGB values immediately before output encoding, opaque alpha, no LUT and no local layers.

| Fixture | Input / operation | Required result |
|---|---|---|
| C01 identity | (0.125,0.125,0.125), all defaults | Same linear RGB |
| C02 exposure | C01, ev=1 | (0.25,0.25,0.25) |
| C03 sRGB encode | Linear 0.25 | 0.5370987304831942 per channel |
| C04 Rec.709 display encode | Linear 0.25 | 0.5612310241546865 per channel |
| C05 monochrome | (0.2,0.1,0.05), saturation=0 | (0.11765,0.11765,0.11765) |
| C06 contrast pivot | Neutral 0.18, amount=0.5 | Neutral 0.18 |
| C07 low contrast | Neutral 0.045, amount=0.5 | Neutral 0.09 |
| C08 black lift | Black, curve y=(0.1,0.25,0.5,0.75,1), sRGB output | Encoded (0.1,0.1,0.1) |
| C09 local blend | Current neutral 0.2, local ev=1, mask=0.25, opacity=0.8 | Neutral 0.24 |
| C10 hard appearance lock | Current 0.4, baseline 0.1, mask=1 | Neutral 0.1 |
| C11 invalid curve | y=(0,0.5,0.4,0.75,1) | E_SCHEMA, no frame |
| C12 invalid sample | One input NaN | E_UNSUPPORTED_MEDIA, no completed artifact |
| C13 identity reference | Same opaque source/reference gradient, identity base | Identity OpsV1 and zero improvement |
| C14 cube edges | Identity LUT, eight corners and exact grid vertices | Input equals output within CPU gate |
| C15 ordering | Render frames 9,0,8,1 then 0,1,8,9 | Matching frame outputs byte-identical on one backend |
| C16 signed local identity | Source (0.2,0.1,0.05), global saturation=2, then identity local layer | Pre-clamp RGB remains (0.28235,0.08235,-0.01765) |
| C17 negative curve identity | Linear -0.01 through sRGB encode, identity curve and decode | Encoded intermediate -0.1292; decoded -0.01 |
| C18 facet invariance | Nonidentity base, allowed_facets=[palette] | Only warmth/tint may change; all other parameters remain exact |
| C19 reference strength | Any valid base/reference, strength=0 | Exact base/no-op; no grade reset |
| C20 unsupported facet | Baseline fitter receives skin_treatment | E_OUT_OF_SCOPE; no global skin guess |
| C21 numerical resource domain | Any stage produces abs(channel)>1e6 | E_RESOURCE_LIMIT / NUMERICAL_RANGE_EXCEEDED; no hidden clamp |

The central fixture manifest in 19_REFERENCE_FIXTURES.md owns executable input locations and test IDs; the numerical expectations here are authoritative.

## 11. Evidence and interpretation

OpenColorIO describes explicit transforms and processor-based colour management; using it later requires a pinned configuration and validation rather than assuming that a library name guarantees correct transforms [S20](https://opencolorio.org/). LUT-based image processing and language-conditioned LUT research support the separation of expensive look selection from inexpensive rendering [S19](https://arxiv.org/abs/2009.14468), [S16](https://arxiv.org/abs/2508.00548). The equations, bounds, reference-fit objective and gates in this document are ThemeGrade design decisions, not claims copied from those systems.
