# ThemeGrade — Final Cut Pro and DaVinci Resolve Integration

Version: 1.0.0-spec. P1/P2 media exchange, P4 FCPXML, P5 native effects. Normative.

## 1. Product boundary

ThemeGrade remains a standalone application with its own projects, themes, immutable grades and renderer. Final Cut Pro is the first editing partner. DaVinci Resolve is a second integration target. Neither editor is required for manual grading, theme reuse or local export.

Interoperability is delivered in layers:

| Route | Available phase | What the user receives |
|---|---|---|
| Still/video export | P1/P2 | Normal rendered files the editor can import |
| Global .cube LUT | P1 | A colour transform with explicit input/output assumptions |
| Tested FCPXML return | P4 | A duplicate timeline referencing graded replacement clips |
| FCP FxPlug effect | P5 | ThemeGrade rendering inside a Final Cut clip effect |
| Resolve OFX effect | P5 | ThemeGrade rendering inside a Resolve effect node |
| Workflow panels / scripting | P5, capability-gated | Fewer manual handoff steps and bounded timeline context |

A LUT cannot express spatial masks or temporal tracking. XML interchange cannot turn an arbitrary ThemeGrade recipe into every native FCP/Resolve grading control. The later plugins preserve editability through the ThemeGrade renderer; they do not claim that its controls become equivalent native colour-wheel nodes.

## 2. Immediate file and LUT workflows

The first workflow is import original media → grade in ThemeGrade → export a ProRes master or per-clip copies → import into the editor. Original sources and ThemeGrade recipes remain available for revision. The grade is baked into these media copies; revising it requires rerendering from the original.

The global LUT workflow exports the static global transform of a photo, a video, a style or a before-and-after picture as one 3D `.cube` file. The file's title and comment lines name its input and output (sRGB for photos, Rec. 709 for video), and before saving, the app states how close the file is on real photos and what it leaves out (areas, protected places, Clarity, local contrast). Final Cut's Custom LUT effect accepts .cube files and allows input/output colour-space selection [S33]. The user must choose the matching settings.

A LUT must be applied exactly once. If it includes an input conversion, adding the same technical conversion before it is incorrect. ThemeGrade's file goes from encoded sRGB or Rec. 709 input through the creative grade to the same encoding, and says so in its comment lines. It must not be advertised as an arbitrary camera LUT.

LUT export is not the route for a grade containing tracked faces, selective sky corrections, locks or animated controls. The app must explain which export route preserves those features and offer rendered media.

## 3. FCPXML capability negotiation

### 3.1 Initial certified profile

The initial P4 adapter profile is fcpxml_1_10_cuts_v1. It reads/writes FCPXML version 1.10 only, as a .fcpxml document or the Info.fcpxml entry of a .fcpxmld bundle. This is an intentionally selected compatibility baseline, not a claim that 1.10 is the newest format.

The adapter capability record contains adapter_version, supported_read_versions, supported_write_versions, tested_host_name, tested_host_version/build, OS build, fixture_bundle_digest and last_passed_at. An installed host/build is supported only after the designated import/export conformance suite passes. Resolve's acceptance of a particular FCPXML version must be tested independently; successful FCP import does not establish Resolve compatibility.

When a received version is unsupported, preflight reports the detected version and the available adapter versions. It offers re-export from the editor using a tested version, or a rendered-media handoff. It MUST NOT edit the root version string and pretend the document was converted. A later schema adapter is a separate capability with its own fixtures.

### 3.2 Safe and bounded parsing

Parse UTF-8 XML with external entities, remote resources and XInclude disabled. Validate against a bundled, reviewed Apple DTD for the declared version, then validate semantics. Apple explicitly notes that DTD validity does not guarantee successful import.

Reject XML larger than 64 MiB, nesting deeper than 64 levels, more than 100,000 elements, duplicate resource IDs, dangling references, cycles and paths escaping explicitly authorized media locations. A bundled file is resolved relative to its bundle under native file-access permissions. No parser is permitted to fetch media from an arbitrary web URL.

Keep the original XML bytes as an immutable artifact for provenance and preservation of supported unchanged data. Do not modify the user's existing FCP library bundle.

## 4. Certified FCPXML subset

The P4 initial profile handles one selected project and one sequence. Its primary picture storyline contains ordinary 1x asset-clip elements and gap elements. It supports a constant project frame rate, progressive video, square pixels, supported opaque SDR sources and the linked mono/stereo audio allowed by 10.

The importer recognizes:

- Resource format entries with explicit frameDuration, width, height and colour-space information.
- Resource asset entries with supported original-media media-rep references.
- library/event/project containers or a direct project representation permitted by the schema.
- sequence timing, duration and timecode format.
- spine asset-clip offset, start, duration, name, ref and enabled state.
- Basic markers and keywords as unchanged metadata.
- Unmodified connected audio-only asset clips with known resources and timing, preserved for return to FCP.

The app is not an audio mixer. Connected audio is retained in the XML and original media references; the standalone preview may play only the supported native programme. It must state the preview limitation and must not falsely claim a full audio mix export.

The first profile rejects, with exact element/clip details:

| Feature | Baseline fallback |
|---|---|
| Existing colour corrections, camera-LUT overrides or image effects | Export a clean duplicate timeline or pre-render the intended source appearance |
| Spatial transforms, cropping, stabilization or optical flow | Use a pre-rendered source variant with a new source identity |
| Variable speed, reverse, freeze or non-1x rate | Pre-render the segment and retain its source mapping as provenance |
| Multicam, compound clips, synchronized/nested sequences | Flatten the selected segment in the editor into supported media |
| Titles, generators and compositing layers in the graded range | Finish/add these in the editor after grading, or use an explicit flattened handoff |
| Transitions, including dissolves | Use a cut-only handoff or render the complete transition segment explicitly |
| Mixed frame rates or VFR in the picture sequence | Produce an explicitly approved CFR source derivative |
| Unsupported HDR or audio layouts | Convert through a validated adapter or keep the feature in the editor |

These fallbacks are user-visible choices; the importer must not silently strip unsupported elements. A future dissolve or transform profile may preserve those elements after dedicated tests. It is not part of fcpxml_1_10_cuts_v1.

## 5. Timecode and source mapping

FCPXML times are rational strings such as 1001/30000s. Parse them exactly and convert into the canonical Time type without float seconds. Emit reduced rational values with an s suffix; integer seconds may use the same rational form.

FCPXML source offsets and native presentation timestamps may use different origins. For the supported asset mapping:

~~~
native_source_time =
    native_asset_first_pts
    + (xml_clip_source_time - xml_asset_start)
~~~

The importer must verify this relation against decoded first/last frames and the source timecode metadata. Do not equate a one-hour source timecode with one hour of decoder PTS.

Timeline offsets are interpreted in their declared parent coordinate system and retained exactly when constructing the duplicate timeline. Never recalculate every offset from a guessed frame count. A preflight table shows clip occurrence, source asset, source range, timeline range, grade ID, proposed replacement and supplied handles.

Repeated uses of one asset receive separate clip_instance_id values. Replacements are keyed by occurrence plus grade and render range. If two occurrences share identical frozen inputs they may reuse a rendered artifact by digest, but this is an optimization after equivalence is established.

## 6. Returning graded replacements

The return operation follows these steps:

1. Freeze the imported source map, supported structure, grades and export settings.
2. Render per-occurrence ProRes replacements with approved ranges/handles.
3. Verify dimensions, duration, exact requested frame coverage, colour tags, audio policy and timecode.
4. Create new asset resources pointing to the replacements.
5. Preserve supported sequence offsets, clip order, names, markers and unchanged connected-audio references.
6. Update source starts/durations consistently with the replacement's timecode and retained handle range.
7. Name the new project using the original name plus “ThemeGrade” and the export version.
8. Write and validate a new XML/bundle and a human-readable handoff report.

The original project is never overwritten. The user imports the result as a new project and can compare first/middle/last frames and edit boundaries.

The default one-second handles in 10 are optional for a cut-only timeline and clipped to source availability. A local effect active at a cut must have approved tracking coverage for any requested graded handles. If its coverage is missing, preflight must offer zero handles for that clip or a separate tracking/review job. Do not stretch the last mask across unseen frames.

No existing FCP colour effect is silently kept over a baked ThemeGrade replacement. The initial profile requires clean source appearance to prevent double grading. If the user wants a pre-existing effect included, they supply a pre-rendered version and the manifest records that source's already-rendered appearance.

### 6.1 Minimal document construction

The writer emits a legal FCPXML 1.10 document with resources, then the selected project structure. Resource assets use media-rep kind="original-media" with file URLs. Format references define dimensions and frame duration. Asset starts, clip source starts, offsets and durations are all explicit.

The writer must use a real XML serializer for escaping names and paths. File URLs are produced with native URL APIs. Spaces, Unicode, apostrophes and ampersands in clip names are fixture cases, not string-concatenation exceptions. The writer may preserve supported original XML subtrees, but every rewritten resource reference must be revalidated.

## 7. Portable editable grade bundle

P5 plugins consume a versioned .tggrade directory bundle. It contains:

- manifest.json with schema/engine versions, recipe digest and dependency manifest.
- recipe.json with canonical RecipeV1 bytes.
- Content-addressed LUT and mask manifests/planes.
- Any pinned appearance-lock baseline recipes and their dependencies.
- Source identity, expected dimensions/orientation and time-mapping information.
- Optional preview thumbnails, clearly non-authoritative.

The bundle contains no API key, raw prompt execution code, model requirement or live database connection. It must remain renderable offline. The source media may remain external because the host supplies frames, but identity and mapping must still be validated.

The plugin loads a pinned bundle version. A new standalone revision does not silently change an open editor project. Reload is an explicit action, and the host saves the new digest/state. Missing or changed dependencies invalidate the grade; a same-named file is not a replacement.

## 8. Final Cut Pro FxPlug adapter

Apple's FxPlug architecture provides custom image effects, including out-of-process rendering and Metal support [S31]. The P5 implementation uses a separate FxPlug 4 wrapper around ThemeGrade's portable rendering core. FCP packaging includes the required Motion template; the exact SDK/host requirements are recorded in the release capability profile.

The wrapper must:

- Convert host buffers to the defined straight-alpha/core representation.
- Declare and validate the host input colour interpretation and output contract.
- Map host time to source presentation time explicitly.
- Map host render regions and source coordinates, including pixel centres and orientation.
- Load compiled immutable recipes and frame-indexed mask dependencies.
- Expose documented controls or bundle selection through the inspector.
- Support host cancellation, concurrent requests and tiled rendering safely.
- Translate core errors to a visible host effect failure.

Editing a scalar control in the host creates a plugin-local recipe revision with the same operation semantics and bounds. It does not directly update the standalone database or teach the theme. When imported back into ThemeGrade, that state is a new proposed grade. The full array order, curve semantics and dependency hashes remain explicit.

No network request, model call, sequential tracking or training occurs inside the render callback. Analysis takes place in the standalone app or its bounded helper before a new bundle is published.

## 9. Resolve OFX adapter and scripting

Resolve supports third-party OpenFX effects on colour nodes [S35]. Its P5 wrapper is separate from FxPlug but calls the same C++ colour compiler/renderer. CPU and Metal paths target the macOS baseline. A future Windows/CUDA adapter is separately scoped.

The wrapper must negotiate supported buffer format, alpha, render scale, tile bounds, GPU device/queue and colour-space contract. OpenFX permits arbitrary frame requests and concurrency; sequential callback state is invalid [S34]. Every request resolves an exact source-time sample and immutable mask entry.

The app must define a documented node placement: the plugin receives the expected encoded or working-linear Rec.709 representation and returns the agreed representation. A colour-managed Resolve project must explicitly configure the transforms around this placement. The plugin must not guess whether Resolve already applied a camera conversion or output transform.

Resolve scripting is an optional convenience layer. It may use only functions verified in the installed Developer SDK and edition, with explicit capability tests. Applying supported LUT/CDL/DRX grades, importing media or queueing renders does not imply unrestricted access to all colour-node controls. A planner cannot submit arbitrary Python/Lua or assume unsupported node mutations will work.

A plugin's editable ThemeGrade control is not automatically a native Resolve primary correction. A .drx translation is not a required export format in v1.0.

## 10. Workflow extensions and user interaction

A Final Cut Workflow Extension is companion UI delivered inside a macOS container app; Apple describes it as an extension of the app's workflow [S32]. It is not a pixel-effect renderer.

The optional extension may display the selected range, synchronize a playhead, open the corresponding ThemeGrade project, expose handoff status and import a completed supported bundle. Its access is limited to the documented timeline interface. It must not claim to read every native effect parameter or mutate every timeline object.

Useful interaction is “Open this range in ThemeGrade,” review a result, then “Return graded copy.” It is not an agent clicking through arbitrary hidden editor state. Every return still has a preflight report and a new project/version.

## 11. Shared-engine consistency and failure

The same creative recipe can differ visually if a host changes input/output conversion, LUT interpolation, effect order, alpha handling or display management. Integration tests therefore separate:

1. Numeric core conformance on controlled buffers.
2. Host-adapter conversion/mapping conformance.
3. Encoded-media export and display behaviour.

The core CPU/Metal bound in 05 remains authoritative. A host bridge on controlled float buffers must remain within max absolute channel error 5e-5 against the standalone reference. Codec tests use 10. A screenshot comparison on an unknown display is not proof of numerical identity.

Missing mask coverage, unknown time mapping or a profile mismatch fails final rendering. An interactive preview may show an explicit error overlay; it must never quietly render a different grade or present an identity fallback as the approved look. A user can explicitly bypass the effect through the host's ordinary effect controls.

## 12. Integration acceptance suite

| ID | Fixture | Required result |
|---|---|---|
| I01 | Supported 1.10 cut/gap timeline | Import, grade, return and reimport with exact order/ranges |
| I02 | Unsupported root version | Actionable version mismatch; no fake version-string conversion |
| I03 | Duplicate resource ID / dangling ref | E_SCHEMA before media rendering |
| I04 | External XML entity / network reference | Rejected; no network access |
| I05 | Same source used twice, different grades | Correct independent replacements |
| I06 | Source timecode starts at one hour | Correct decoded source mapping; no one-hour seek error |
| I07 | Unicode filenames and XML-special names | Lossless names and valid URLs |
| I08 | Missing local-mask handles | Preflight choice; no fabricated tracking |
| I09 | Existing colour effect | Unsupported-feature report; no double-graded return |
| I10 | Resolve XML target untested | Media/LUT route offered; XML compatibility not claimed |
| I11 | FxPlug arbitrary time/tile order | Same requested output within host gate |
| I12 | OFX concurrent frames and cancellation | No shared-state race, leaked resource or incomplete final output |
| I13 | Missing bundle dependency | Visible failure; pinned digest not silently replaced |
| I14 | Host input conversion intentionally doubled | Mismatch fixture fails comparison and integration preflight |
| I15 | New standalone theme version | Existing editor project keeps pinned grade until explicit reload |

Record host app versions/builds and include an exported fixture project from each tested host. DTD validation alone cannot close the integration milestone.

## 13. Primary documentation

- [FCPXML description and limitations, S30](https://developer.apple.com/documentation/professional-video-applications/describing-final-cut-pro-items-in-fcpxml.md).
- [Apple FCPXML document type definition](https://developer.apple.com/documentation/professional-video-applications/document-type-definition).
- [Apple FCPXML bundle reference](https://developer.apple.com/documentation/professional-video-applications/fcpxml-bundle-reference).
- [FxPlug, S31](https://developer.apple.com/documentation/professional-video-applications/fxplug.md).
- [FxPlug setup and Motion-template requirement](https://developer.apple.com/documentation/professional-video-applications/setting-up-for-fxplug-development.md).
- [Workflow extensions, S32](https://developer.apple.com/documentation/professional-video-applications/workflow-extensions.md).
- [OpenFX rendering contract, S34](https://openfx.readthedocs.io/en/latest/Reference/ofxRendering.html).
- [Resolve colour/effect integration, S35](https://www.blackmagicdesign.com/products/davinciresolve/color).

OpenTimelineIO may help with internal edit descriptions, but its current documentation lists different adapters for older FCP XML and FCPXML. Using OTIO is not a substitute for this explicit tested subset or a claim that all grades/effects translate.
