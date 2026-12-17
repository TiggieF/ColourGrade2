# ThemeGrade — Research Review and Canonical Source Register

Version: 1.0.0-spec. Sources checked: **25 November 2026**. Source IDs below are shared across this pack. Commercial capabilities are reported from official documentation, not hands-on verification. Published results belong to their authors and experimental settings; none are ThemeGrade results.

## 1. Evidence policy and conclusions

This is a targeted engineering/product review, not a systematic literature review or patent search. It establishes relevant prior work, implementation options and known availability limits. It does not establish that an idea is unique, commercially unrestricted or superior to competing software.

Four conclusions shape the specification:

- Conversational grading, reference matching, saved styles and context-dependent look reuse already have direct commercial precedents [S01–S06].
- Personalised editing from approved adjustments and comparative preferences has both product and research precedents [S07–S08, S11–S13].
- Executable colour transforms and tool-controlled editing provide credible ways to preserve content and editability [S14–S19]. They do not eliminate colour-management, masking or temporal problems.
- Some attractive research methods have unavailable or restricted artifacts. The first runnable implementation must therefore use a deterministic colour engine, manual controls, baseline reference fitting and structured memory without needing a paper checkpoint [S11, S15, S22].

The proposed contribution is the integrated implementation and measured behaviour: explicit theme boundaries, limited-feedback adaptation, local/temporal constraints, reproducible recipes and reliable editor exchange. Whether any part constitutes a publishable research contribution depends on the experiments in document 15 and a later focused literature review.

## 2. Direct products and disclosed architecture

### S01 — Colourlab Ai 4 Styles and Learn

Primary source: [Styles, style references and rules](https://docs.colourlab.ai/user-guide/left-panel).

The documentation describes saved/exportable styles, a Learn operation, captured grade adjustments, distinct look/similarity references and applicability rules by scene/bin, shot type and location. One style is active per project. This directly overlaps reusable theme logic. The described operation establishes stored examples/offsets/routing; it does not by itself establish neural fine-tuning from every click. Relevant documents: 01, 03, 07, 15.

### S02 — Colourlab automatic per-clip reference selection

Primary source: [Colour Grade panel](https://docs.colourlab.ai/user-guide/color-grade). Supporting source: [First grade workflow](https://colourlab.ai/learn/first-grade).

Auto-reference chooses among style references for each clip, rather than applying one reference indiscriminately. The workflow includes user refinement and saving a learned style. This is an established baseline for scene-aware reuse; no comparative quality or temporal guarantee is inferred.

### S03 — Colourlab language-model orchestration

Primary sources: [Claude and MCP](https://colourlab.ai/technology/claude-mcp), [AI Grading panel](https://docs.colourlab.ai/user-guide/ai-grading).

Official material separates language-model coordination from local image tools and documents conversational look suggestions. Its supported Resolve automation example is fetch, balance and push; the full operation set depends on installed versions. This supports the planner/tool architecture, while preventing a claim that using an LLM to operate grading tools is new.

### S04 — Colourlab data flow

Primary source: [Privacy policy, sections 3.4–3.6](https://docs.colourlab.ai/about/privacy-policy), effective 7 May 2026.

The policy describes optional still-image analysis through OpenAI, descriptions/embeddings stored locally, Claude orchestration receiving prompts/context/project metadata, and local media processing. It is evidence of disclosed data flow, not an independent audit or proof that every mode is offline. ThemeGrade's own transmission contract must be implemented separately.

### S05 — Proprietary perceptual analysis and preference claims

Primary sources: [Colourlab research](https://colourlab.ai/research/), [Image intelligence](https://colourlab.ai/technology/image-intelligence).

Colourlab describes proprietary perceptual neural analysis and intent learning informed by references and prior decisions. It explicitly says research summaries do not disclose proprietary methods and are not presented as peer-reviewed papers. Exact network design, training data, preference objectives, memory architecture and negative-feedback adaptation remain unknown from these sources. Do not describe the proposed ThemeGrade architecture as a reverse engineering of this system.

### S06 — fylm.ai neural grading and reference tools

Primary sources: [NeuralToneAI](https://fylm.ai/neuraltoneai/), [AI Colour Match](https://fylm.ai/ai-colour-match/).

The product documents supplied colourist models, image-context grading, manual refinement, batch use, reference matching and LUT generation from before/after pairs. Public material reviewed does not specify a persistent per-user model trained on chat corrections or rejected alternatives. That uncertainty is not proof the product lacks every such feature. Performance/speed claims on the site are vendor claims.

### S07 — Imagen personal editing profiles: photo-adjacent

Primary source: [Personal AI Profiles](https://support.imagen-ai.com/hc/en-us/articles/6069711141009-What-is-a-Personal-AI-Profile).

The documentation describes models learned from edited photos and editing settings, recommends separate profiles for separate styles, and excludes local masks/cropping/retouching from profile training. It says a profile does not select a different style from the photography type. This is a personalised still-photo precedent, not evidence of video tracking or temporal consistency. A finished JPEG alone does not supply the editing metadata that this product expects.

### S08 — Imagen learning from final corrections

Primary sources: [Adding final edits](https://support.imagen-ai.com/hc/en-us/articles/20420383065373-Add-final-edits-to-train-your-AI-Profile), [Training an existing profile](https://support.imagen-ai.com/hc/en-us/articles/6069799037457-When-and-how-to-train-your-Personal-AI-Profile).

Users can upload final corrected settings and later retrain a profile. The documented sample thresholds are product-specific; they are not universal lower bounds or promises for ThemeGrade. This separates actual learned parameter prediction from a saved preset or retrieved example.

### S09 — Colourlab Final Cut Pro exchange

Primary source: [Final Cut Pro workflow](https://colourlab.ai/workflows/final-cut-pro/).

The documented route uses XML plus rendered media. Grading is baked into returned clips rather than returned as editable Final Cut effects. It also lists limitations for multicam and titles. This informs a practical baseline, not permission to silently drop unsupported elements in ThemeGrade.

### S10 — Colourlab DaVinci Resolve exchange

Primary source: [DaVinci Resolve workflow](https://colourlab.ai/workflows/davinci-resolve/).

The page distinguishes Studio's direct fetch/push node workflow from rendered OTIO returns and explains transfer limitations. Repeated pushes overwrite affected grades. Some older beta documentation conflicts with newer workflow pages, so actual installed-version behaviour requires testing. ThemeGrade's v1 promise is its own tested subset, not parity with these connections.

## 3. Research methods, limitations and artifact status

### S11 — RefRetouch: personalised retouching without test-time fine-tuning

Primary sources: [Author project page](https://tememuruts.github.io/RefRetouch-Project-Page/), [paper record](https://arxiv.org/abs/2602.17044).

The method encodes before/after retouching differences into a latent and retrieves relevant examples for a new image. The project describes a colour-space MLP that can be sampled into a LUT. This motivates storing original/result pairs and retrieving by adjustment-relevant similarity. It is principally image retouching, not evidence of tracked local video edits. **The checked project page says code is to be released.** RefRetouch must not be a required dependency or represented as already executable here. Publication metadata inconsistencies are not used to infer a release date.

### S12 — Learning Personalized Photographic Style from Pairwise User Preferences

Primary source: [Author project and PPSD links](https://hello-jinwoo.github.io/pps/).

The work studies comparative photographic preferences, with user-specific decoding, preference embeddings and exemplar-conditioned baselines. It supports collecting same-source comparisons and evaluating held-out preferences. The project links a dataset; no dataset was downloaded for this pack, and its usable terms/artifacts must be checked before ingestion. Still-image preference evidence does not establish how many comparisons a particular video user needs or whether themes remain isolated.

### S13 — Sequential Line Search for Efficient Visual Design Optimization by Crowds

Primary sources: [SIGGRAPH 2017 author page](https://koyama.xyz/project/sequential_line_search/), [author code](https://github.com/yuki-koyama/sequential-line-search).

The method turns a multidimensional visual design search into sequential one-dimensional preference queries using Bayesian optimisation. The code repository is MIT-licensed and has C++/Python interfaces. It is an optional candidate-selection research baseline, not the mandatory v1 ranker. Its demonstration setting does not establish automatic semantic-region selection, cross-scene style transfer or convergence for ThemeGrade's larger parameter space.

### S14 — JarvisArt: intelligent photo-retouching agent

Primary sources: [NeurIPS 2025 proceedings](https://proceedings.nips.cc/paper_files/paper/2025/hash/4ac4365b98bc242acd5ab974a05c68a8-Abstract-Conference.html), [author repository](https://github.com/LYL1015/JarvisArt).

The paper coordinates professional retouching tools through a multimodal agent and describes supervised/post-training stages and an Agent-to-Lightroom Protocol. The repository exposes inference, training/evaluation information and model/data links. This supports tool-based, interpretable editing as prior work. It is photo/Lightroom-centred; its reported metrics are not evidence of video temporal quality or native FCP compatibility. Code, weights, base-model terms and dataset rights need separate artifact review.

### S15 — AceTone: conditional LUT generation

Primary sources: [paper](https://arxiv.org/abs/2604.00530), [official implementation](https://github.com/martian422/AceTone), [preview checkpoint](https://huggingface.co/Vivre/AceTone-3B-PST-Preview).

The paper predicts tokenised 3D LUTs conditioned on language or reference images. The repository exposes a tokenizer, model/training/evaluation code and a preview model link. The checked checkpoint card has little descriptive content. A public preview is not evidence that every text-guided/reference-guided capability or full paper checkpoint is released and validated. Keep it optional until its exact supported inputs, artifacts, licences, memory use and outputs are tested. A global LUT cannot encode an object-specific mask.

### S16 — Video Color Grading via Look-Up Table Generation

Primary sources: [ICCV 2025 paper record](https://arxiv.org/abs/2508.00548), [author repository](https://github.com/seunghyuns98/VideoColorGrading).

The framework generates a reference-conditioned LUT through diffusion and describes text-driven lower-level adjustments. The repository provides inference/training code and pretrained-weight links. This is a direct video/reference baseline and evidence that generating a transform can preserve structure. It does not establish freedom from all source flicker or arbitrary local tracking errors. Repository Apache-2.0 status must not be assumed to clear every external training video, LUT, dependency or downloaded weight.

### S17 — Temporal Consistent Semantic Video Color Transfer from Multiple References

Primary source: [CVPR 2025 Workshop paper](https://openaccess.thecvf.com/content/CVPR2025W/CVEU/html/Kar_Temporal_Consistent_Semantic_Video_Color_Transfer_from_Multiple_References_CVPRW_2025_paper.html).

Kar and Su address semantic correspondence and temporal consistency, including an online-training approach. It motivates testing semantic-region matching and real moving footage. Public paper access was verified; a production-ready licensed implementation/checkpoint was not established in this review. No performance or suitability for the user's hardware is inferred.

### S18 — SAM 2 / SAM 2.1

Primary source: [Meta official repository](https://github.com/facebookresearch/sam2).

SAM 2 supplies promptable image/video segmentation with streaming memory and click/box video interaction. SAM 2.1 checkpoints are linked. The repository specifies Apache-2.0 for checkpoints/training/demo code, with additional third-party notices. It is a candidate mask adapter, not a colourist or relighting model. Its published GPU speed is not a Mac benchmark; device support, memory, occlusion handling and correction workflow require validation. Sequential tracking belongs before rendering, not inside a random-access host callback.

### S19 — Image-adaptive 3D lookup tables

Primary sources: [Zeng et al. paper](https://arxiv.org/abs/2009.14468), [author implementation](https://github.com/HuiZeng/Image-Adaptive-3DLUT).

A small network predicts weights for learned basis LUTs from a reduced input; the resulting transform applies to full-resolution pixels. This supports separating analysis cost from render resolution. The older repository's dependencies require porting review. Its enhancement targets and device timings do not establish personalised cinematic preference or performance on the user's Mac. A reimplementation of the idea still needs independent training/data rights if training is attempted.

### S20 — OpenColorIO

Primary source: [OpenColorIO](https://opencolorio.org/).

OCIO provides colour-management infrastructure and configuration-based transforms. It is a later adapter option, not an excuse to infer missing camera metadata. Pin both library and configuration; a matching library version with a different config can produce different pixels. V1's narrow SDR engine remains explicit and independently tested.

### S21 — ACES

Primary source: [Academy ACES documentation](https://docs.acescentral.com/).

ACES distinguishes input, working/look and output transforms. These concepts inform pipeline boundaries and future camera/HDR work. This pack does not claim its initial SDR pipeline is an ACES implementation or that installing ACES reconstructs clipped footage.

### S22 — VeraRetouch

Primary source: [Official repository](https://github.com/OpenVeraTeam/VeraRetouch).

The project documents reference retouching, LUT acceleration and macOS/iOS/Live Photo demonstrations. Its code is Apache-2.0, while its stated model-weight terms limit use to academic research and prohibit commercial use. It is relevant prior work and an optional research comparison; the weights are excluded from the default product build. A Live Photo demonstration is not proof of long-clip or multishot temporal reliability.

S23–S29 are reserved. IDs are not renumbered when new references are added.

## 4. Platform, format and dependency references

The following are authoritative specifications or official implementation documentation. They define capabilities; they do not prove ThemeGrade's unbuilt adapters conform.

| ID | Primary source | Claim supported / implementation boundary |
|---|---|---|
| S30 | [Apple FCPXML reference](https://developer.apple.com/documentation/professional-video-applications/fcpxml-reference) | Exchange structure for assets, edits and metadata. FCPXML represents a subset, not an entire native library. Freeze and validate the supported version/DTD. |
| S31 | [Apple FxPlug](https://developer.apple.com/documentation/professional-video-applications/fxplug) | Custom image-effect integration for Final Cut/Motion. Separate later wrapper, not a workflow-extension feature. |
| S32 | [Apple Workflow Extensions](https://developer.apple.com/documentation/professional-video-applications/workflow-extensions) | In-editor workflow UI and exchange. It does not replace a pixel-rendering effect. |
| S33 | [Apple custom LUTs](https://support.apple.com/en-by/guide/final-cut-pro/ver24f966423/mac) | Custom LUT effects and explicit input/output interpretation. Import support does not make a LUT carry masks or temporal state. |
| S34 | [OpenFX rendering](https://openfx.readthedocs.io/en/main/Reference/ofxRendering.html), [thread safety](https://openfx.readthedocs.io/en/main/Reference/ofxThreadSafety.html) | Hosts can issue concurrent renders and abort work. An effect must implement its declared safety level and cannot assume sequential frame requests. |
| S35 | [Blackmagic Resolve colour tools](https://www.blackmagicdesign.com/products/davinciresolve/color) | Shot matching, primary/secondary tools and region selection are existing capabilities. This is not proof of a particular scripting API. |
| S36 | [Swift/C++ interoperability](https://www.swift.org/documentation/cxx-interop/) | Supported mixed-language patterns and constraints. Use a narrow tested renderer boundary. |
| S37 | [AVFoundation overview](https://developer.apple.com/av-foundation/) | Native audiovisual reading, writing, playback and metadata infrastructure. Probe actual codec/profile capability. |
| S38 | [SQLite WAL](https://www.sqlite.org/wal.html), [copyright](https://www.sqlite.org/copyright.html) | WAL behaviour and public-domain library status. Use supported local storage and a tested patched build. |
| S39 | [JSON-RPC 2.0](https://www.jsonrpc.org/specification) | Request/response/error/notification semantics. Content-Length framing and job lifecycle are additional ThemeGrade contracts. |
| S40 | [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785) | JSON canonicalisation for stable hashes. Parser/number restrictions still require explicit enforcement. |
| S41 | [RFC 9562](https://www.rfc-editor.org/rfc/rfc9562) | UUID format, including UUIDv7. UUIDs are identifiers, not content hashes. |
| S42 | [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339) | Timestamp syntax. Media timing remains rational ticks, not wall-clock strings. |
| S43 | [JSON Schema 2020-12](https://json-schema.org/draft/2020-12) | Schema vocabulary. Runtime validators must explicitly enforce formats and semantic invariants. |
| S44 | [Python 3.11 documentation/licence](https://docs.python.org/3.11/license.html), [3.11.18 release](https://www.python.org/downloads/release/python-31118/) | Runtime train, concrete source-only release and PSF terms; bundled components have their own notices. Exact artifact hash is recorded at build. |
| S45 | [NumPy 1.26.4 release](https://numpy.org/doc/stable/release/1.26.4-notes.html), [licence](https://numpy.org/doc/stable/license.html) | A known Python-3.11-compatible numerical baseline and BSD-style terms. Not a claim it is the latest or tested here. |
| S46 | [CMake 3.30.9 announcement](https://discourse.cmake.org/t/cmake-3-30-9-available-for-download/14241), [licence](https://cmake.org/licensing/) | A concrete build-tool baseline and BSD-3-Clause licensing. |
| S47 | [FFmpeg legal/build guidance](https://ffmpeg.org/legal.html) | Licence obligations depend on enabled components. Optional media tooling must record its actual build, not just the name FFmpeg. |
| S48 | [PyTorch previous versions](https://pytorch.org/get-started/previous-versions/), [licence](https://github.com/pytorch/pytorch/blob/main/LICENSE) | Optional inference-runtime version combinations and upstream terms; not a licence for separately downloaded weights. |
| S49 | [pytest licence](https://docs.pytest.org/en/stable/license.html), [8.3.5 package](https://pypi.org/project/pytest/8.3.5/) | Development test-runner terms and a candidate pin. Native tests remain usable without a model framework. |
| S50 | [OpenCV licence](https://opencv.org/license/), [headless 4.10.0.84 package](https://pypi.org/project/opencv-python-headless/4.10.0.84/) | OpenCV 4.5+ uses Apache-2.0; bundled codec/third-party components need separate identification. Developer tests only; the app doesn't include it. |
| S51 | [Apple Image I/O](https://developer.apple.com/documentation/imageio), [VideoToolbox](https://developer.apple.com/documentation/videotoolbox) | Native image decoding/metadata and video codec services. Query capabilities and validate colour handling. |
| S52 | [MIT–Adobe FiveK](https://data.csail.mit.edu/graphics/fivek/) | RAW images, expert edits and associated research licences. Not a default product asset set. |
| S53 | [PPR10K official repository](https://github.com/csjliang/PPR10K) | Portrait-retouching dataset with human-region masks/group structure. Dataset agreement says non-commercial research, distinct from project-code Apache terms. |
| S54 | [SQLite 3.51.3 release](https://www.sqlite.org/releaselog/3_51_3.html) | A concrete release containing the WAL-reset fix described in S38. Proposed minimum baseline, not a statement of latest version. |
| S55 | [jsonschema 4.23.0 package](https://pypi.org/project/jsonschema/4.23.0/) | Draft 2020-12 support and MIT terms. Format checking must be explicitly activated; semantic validation remains necessary. |
| S56 | [Anthropic Messages API](https://platform.claude.com/docs/en/api/messages/create) | Optional native provider-adapter transport and message structure. Exact model/capabilities belong to the implementation registry, not an assumed permanent API response. |
| S57 | [Anthropic vision guide](https://platform.claude.com/docs/en/build-with-claude/vision) | Image-input preparation and supported vision workflow for an optional planner. Sending representative frames is distinct from uploading full video. |
| S58 | [Zhuo and Sim, 2011](https://dblp.uni-trier.de/rec/journals/pr/ZhuoS11.html), [Polyblur](https://arxiv.org/abs/2012.09322) | Measuring blur from how much edges weaken when blurred again, and reversing mild blur with a small filter. Used in N21. No code was copied. |
| S59 | [Guided image filtering](https://people.csail.mit.edu/kaiming/eccv10/index.html) | Separating fine texture from strong edges. Used in N21. No code was copied. |
| S60 | [The perception-distortion tradeoff](https://arxiv.org/abs/1711.06077) | Why images that look sharper can be less faithful. The reason N21 uses no generative model. |

## 5. Claims that remain hypotheses

There is no verified evidence in this review that ThemeGrade will need fewer corrections than Colourlab, that a particular number of user examples is sufficient, that all creative preferences can be captured by a small ranker, or that an M2 Pro will meet a particular full-resolution frame rate. These are experiment questions.

The review did not establish a complete public account of commercial systems' use of negative feedback, persistence of conversational corrections or preference-model updates. Do not convert that gap into “competitors cannot do this”. Similarly, the existence of an academic code repository does not demonstrate production robustness, suitability for redistribution or support for every mode described in its paper.

## 6. Maintaining this register

For each implementation adoption, add the exact artifact URL, revision/tag, SHA-256, fetched date, licence text location, tested platform and capabilities. Preserve this checked-date snapshot; add a dated update rather than rewriting past availability claims without explanation. If a source changes or disappears, distinguish a locally archived permitted record from a live source.

Performance or superiority claims require a pointer to a reproducible ThemeGrade experiment, not only a research citation. Package release notes should use source IDs for borrowed ideas and describe independent implementation decisions plainly. The source register guides engineering; it does not replace the artifact/licence manifest in document 21.
