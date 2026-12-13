#ifndef THEMEGRADE_CORE_H
#define THEMEGRADE_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TGEngine TGEngine;
typedef struct TGCompiledRecipe TGCompiledRecipe;

typedef uint32_t TGStatus;
enum {
    TG_OK = 0, TG_E_SCHEMA = 1, TG_E_VERSION = 2, TG_E_UNSUPPORTED_MEDIA = 3,
    TG_E_COLOR_PROFILE_UNKNOWN = 4, TG_E_RESOURCE_LIMIT = 5, TG_E_INTERNAL = 6,
    TG_E_OUT_OF_SCOPE = 7, TG_E_ARTIFACT_MISSING = 8, TG_E_CANCELLED = 9,
    TG_E_BACKEND_UNAVAILABLE = 10, TG_E_LOCK_CONFLICT = 11
};

typedef uint32_t TGProfile;
enum { TG_PROFILE_DEFAULT = 0, TG_PROFILE_SRGB = 1, TG_PROFILE_REC709 = 2, TG_PROFILE_LINEAR = 3 };

typedef uint32_t TGPurpose;
enum { TG_PREVIEW = 1, TG_ANALYSIS = 2, TG_EXPORT = 3 };

typedef uint32_t TGStage;
enum { TG_PROFILE_ENCODED = 0, TG_WORKING_LINEAR = 1, TG_PRE_CLAMP_WORKING_LINEAR = 2 };

typedef struct TGError {
    uint32_t struct_size;
    TGStatus code;
    char detail[256];
} TGError;

typedef struct TGFrameView {
    uint32_t struct_size;
    float *rgba;
    size_t width;
    size_t height;
    size_t stride_bytes;
    size_t capacity_bytes;
    TGProfile profile;
    uint32_t top_left_normalized;
    uint32_t straight_alpha;
} TGFrameView;

typedef struct TGDecodeProvenance {
    uint32_t struct_size;
    TGProfile source_profile;
    const char *source_sha256;
    const char *conversion_id;
    int64_t source_ticks;
    int32_t source_timescale;
} TGDecodeProvenance;

typedef struct TGRenderDiagnostics {
    uint32_t struct_size;
    uint64_t input_range_clipped;
    uint64_t lut_domain_clipped;
    uint64_t negative_channels;
    uint64_t above_one_channels;
    uint64_t pixels_clipped;
    uint64_t pixel_count;
    uint64_t gpu_elapsed_nanoseconds;
} TGRenderDiagnostics;

typedef int (*TGCancelCheck)(void *context);

typedef struct TGRenderRequest {
    uint32_t struct_size;
    TGPurpose purpose;
    TGStage input_stage;
    TGStage output_stage;
    TGProfile view_profile;
    int64_t source_ticks;
    int32_t source_timescale;
    size_t region_x;
    size_t region_y;
    size_t region_width;
    size_t region_height;
    const char *source_sha256;
    const TGDecodeProvenance *decode_provenance;
    TGCancelCheck cancel;
    void *cancel_context;
    TGRenderDiagnostics *diagnostics;
} TGRenderRequest;

enum { TG_MAX_LOCAL_LAYERS_V1 = 8, TG_MAX_APPEARANCE_LOCKS_V1 = 4, TG_MAX_MASK_DIMENSION_V1 = 512 };

typedef struct TGResolvedLocalLayerV1 {
    uint32_t struct_size;
    const uint8_t *ops_json;
    size_t ops_json_length;
    double opacity;
    const uint8_t *mask_uint16le;
    size_t mask_byte_length;
    uint32_t mask_width;
    uint32_t mask_height;
} TGResolvedLocalLayerV1;

typedef struct TGResolvedLocalLayersV1 {
    uint32_t struct_size;
    int64_t source_ticks;
    int32_t source_timescale;
    size_t layer_count;
    const TGResolvedLocalLayerV1 *layers;
} TGResolvedLocalLayersV1;

typedef struct TGResolvedAppearanceBaselineV1 {
    uint32_t struct_size;
    const char *recipe_sha256;
    TGFrameView working_linear;
} TGResolvedAppearanceBaselineV1;

typedef struct TGResolvedAppearanceLockV1 {
    uint32_t struct_size;
    const char *lock_id;
    const char *baseline_recipe_sha256;
    int64_t start_ticks;
    int32_t start_timescale;
    int64_t end_ticks;
    int32_t end_timescale;
    const uint8_t *mask_uint16le;
    size_t mask_byte_length;
    uint32_t mask_width;
    uint32_t mask_height;
} TGResolvedAppearanceLockV1;

typedef struct TGResolvedAppearanceLocksV1 {
    uint32_t struct_size;
    int64_t source_ticks;
    int32_t source_timescale;
    size_t lock_count;
    const TGResolvedAppearanceLockV1 *locks;
    size_t baseline_count;
    const TGResolvedAppearanceBaselineV1 *baselines;
} TGResolvedAppearanceLocksV1;

uint32_t tg_abi_version(void);
TGEngine *tg_engine_create(const char *backend_id, TGError *error);
int tg_recipe_compile(TGEngine *engine, const uint8_t *json, size_t length,
                      TGCompiledRecipe **out_recipe, TGError *error);

/* The caller verifies the canonical artifact manifest and vertex-blob SHA-256
   before binding. The compiled recipe checks its pinned manifest digest,
   size and bounds and owns its own copy of the verified float32 vertices. */
int tg_recipe_bind_lut(const TGCompiledRecipe *recipe, const char *manifest_sha256,
                       const float *rgb_vertices, size_t value_count,
                       TGCompiledRecipe **out_recipe, TGError *error);

/* Opt-in, full-frame local contrast following a calibrated LUT. The three
   gains use a signed, fractional change in neighbourhood contrast. */
typedef struct TGDetailContrastV1 {
    uint32_t struct_size;
    double shadows, midtones, highlights;
    double retain_warm;
    uint32_t protect_colour;
    double red, green, blue, tolerance;
} TGDetailContrastV1;

int tg_recipe_bind_lut_detail_v1(const TGCompiledRecipe *recipe, const char *manifest_sha256,
                                 const float *rgb_vertices, size_t value_count,
                                 const TGDetailContrastV1 *detail, TGCompiledRecipe **out_recipe, TGError *error);

int tg_render(TGEngine *engine, const TGCompiledRecipe *recipe,
              const TGFrameView *input, TGFrameView *output,
              const TGRenderRequest *request, TGError *error);

/* The caller verifies review rules, source/orientation and mask artifact
   provenance, selects the exact sample, and resolves ranges and keyframes.
   Supply up to eight active layers in recipe order. Each layer contains one
   complete OpsV1 JSON array and tightly packed, top-left mask samples with
   dimensions in [1,512]. Masks cover the full oriented input, even when
   rendering a region. Descriptors and pointed-to bytes must remain valid and
   immutable for the synchronous call, and may not overlap writable buffers. */
int tg_render_with_local_layers_v1(TGEngine *engine, const TGCompiledRecipe *recipe,
                                  const TGFrameView *input, TGFrameView *output,
                                  const TGRenderRequest *request,
                                  const TGResolvedLocalLayersV1 *local_layers, TGError *error);
/* The caller verifies the immutable baseline DAG and mask provenance, then binds
   the selected exact source sample. Baselines must be unique by recipe digest and
   cover the full oriented input even for a tile. Pass straight RGBA float32 in
   pre-clamp working linear (alpha is ignored). Optional local_layers precede locks.
   All descriptors and buffers are borrowed for the call and must remain immutable
   and disjoint from the writable output. TG_PRE_CLAMP_WORKING_LINEAR is supported
   only with a locks descriptor, TG_ANALYSIS and no view override, to produce baseline buffers.
   TG_E_LOCK_CONFLICT includes both IDs and half-open source ranges, and is
   reported before output writes even if the overlap is outside a requested tile. */
int tg_render_with_appearance_locks_v1(TGEngine *engine, const TGCompiledRecipe *recipe,
                                      const TGFrameView *input, TGFrameView *output,
                                      const TGRenderRequest *request,
                                      const TGResolvedLocalLayersV1 *local_layers,
                                      const TGResolvedAppearanceLocksV1 *appearance_locks, TGError *error);

/* The first lighting_count layers contain linear exposure and balance only.
   Apply them on decoded pixels before all global operations and the LUT. The
   remaining layers follow any spatial detail. Locks, when supplied, run last.
   Borrowing and pre-clamp rules match tg_render_with_appearance_locks_v1. */
int tg_render_with_lighting_v1(TGEngine *engine, const TGCompiledRecipe *recipe,
                               const TGFrameView *input, TGFrameView *output,
                               const TGRenderRequest *request, const TGResolvedLocalLayersV1 *local_layers,
                               uint32_t lighting_count, const TGResolvedAppearanceLocksV1 *appearance_locks,
                               TGError *error);

void tg_recipe_destroy(TGCompiledRecipe *recipe);
void tg_engine_destroy(TGEngine *engine);

#ifdef __cplusplus
}
#endif
#endif
