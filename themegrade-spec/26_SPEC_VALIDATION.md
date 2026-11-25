# ThemeGrade — Specification Validation Report

Planning revision 1.1.0. Checked **25 November 2026**. Sections 2–4 retain the original 1.0.0-spec evidence. Section 6 records the checks for this planning update.

## 1. What was checked

The current pack contains **28 numbered design documents**, this validation report and a consolidated master. It covers product requirements, staged implementation, settings, deterministic processing, data/transport contracts, tests and research. The original embedded-code checks were run against the 26 design documents in the 1.0.0-spec pack.

These checks validate the specification and its embedded reference code. They do not establish that the full application, native renderer, model adapter, tracking pipeline or editor plugin has been implemented. Application acceptance tests remain the implementation work defined in documents 14, 16 and 23.

## 2. Checks actually completed

| Check | Observed result |
|---|---|
| Markdown code fences | All numbered documents have balanced fenced blocks. |
| Local Markdown links | All 52 local file-link occurrences in the checked design resolved. |
| Product traceability | All 54 FR identifiers appear exactly once in the traceability matrix. |
| Implementation backlog | 81 task IDs defined; dependency graph has no missing nodes or cycles. |
| Acceptance test references | 72 named tests defined; all referenced full test IDs resolve. |
| Source register | 50 registered source entries; referenced source IDs resolve. Reserved identifier gaps are intentional. |
| Central fixtures | TG-F001 through TG-F053 are defined; 53 unique central cases. |
| Embedded JSON | All 12 JSON code blocks parse, with duplicate-key and nonfinite-value rejection in the checker. |
| JSON Schema | Both embedded schema blocks pass the Draft 2020-12 metaschema check. Runtime semantic constraints remain separately required. |
| Embedded Python | Both complete Python blocks parse/compile. The fixture generator and reference preference solver were also executed. |
| SQLite DDL | The complete schema creates 36 tables successfully. The 27 specified immutable-table trigger pairs also install. Foreign-key consistency check returns no violations. |
| Reference solver | The 32-dimensional regularized preference solver converged on 32 deterministic synthetic comparison rows in five Newton steps. Two executions produced exactly equal results in the checked environment. |
| Fixture generator | Eight artifacts were created. Every listed SHA-256 and byte length matched the actual file. Repeating generation produced the identical manifest. |
| Generated PNG | The generated source image opens as a valid 2×2 RGB PNG. This is a synthetic engineering input, not an aesthetic demonstration. |
| Analytic constants | Seven exposure/profile/luminance/contrast/signed-transfer constants were recalculated and matched their stated values. |
| Placeholder scan | No unresolved implementation-placeholder markers remain. Explicit future capabilities and unrun gates remain clearly labelled. |

The dependency graph and test-reference check cover identifier/ordering consistency. They do not prove that every future implementation is correct. The source-register check validates internal references, not perpetual availability of external URLs.

## 3. Validation environment and limits

The document/code checks ran on **Linux x86-64**, **Python 3.12.14**, and the host **SQLite 3.53.1**. The production design targets a bundled Python 3.11 runtime and SQLite 3.51.3 baseline. TG-000 must build/validate the selected production artifacts on the declared macOS target; the host checks are not a claim that those exact candidate dependencies were installed here.

No SwiftUI, Metal, AVFoundation, Final Cut, Resolve, FxPlug or OFX runtime test was performed as part of writing this pack. No live model inference or paid provider capability test was performed. No user video corpus was supplied or graded. No preview/export speed, visual preference improvement, temporal tracking quality or commercial superiority result is claimed.

The solver check establishes reproducibility and numerical operation on its stated synthetic rows. It does not establish that a real user's taste can be learned from 32 choices. The product's minimum-data and held-out activation gates remain requirements to evaluate with actual eligible evidence.

## 4. Contract issues resolved during review

The independent document review led to concrete corrections before packaging:

- Both comparison candidates now become immutable unapproved GradeVersions before feedback, including the candidate never applied.
- Semantic project revisions are separated from append-only evidence, candidate materialization and job writes, so storing a comparison does not invalidate its siblings.
- Add to theme has a recoverable evidence → draft → validation → activation → project-pin flow. Accepted grades remain pinned.
- Manual reference assets and selected facets/strength have their own durable selection versions and planner context; they are not falsely recorded as approved examples.
- Reference fitting preserves the supplied base and freezes unselected parameters. The exact facet mapping, strength and unsupported skin-matching case are defined.
- Per-shot grades compile into saved hold keyframes, rather than relying on hidden transient per-shot state.
- Signed intermediate RGB survives identity local layers; the transfer/curve contract and numerical resource bound are explicit.
- Export snapshots freeze encoding settings and any output-profile conversion plan. Preview/view conversion and export encoding are distinct, explicit stages.
- Theme rename/archive/rules-only duplication, metadata guards and active-evidence isolation have concrete storage/command semantics.
- Review export includes a portrait 1080×1920 bounding-box route for vertical reels while preserving aspect ratio and avoiding an invented crop.

## 5. Packaging integrity

The consolidated master is generated from the numbered documents in order. Cross-document links in that file point to its own document anchors. The original delivery's archive check applied to its packaged files. This workspace contains the Markdown pack and consolidated master. The current verification covers those files.

The table below fingerprints the 28 current design documents. This report and the master are excluded to avoid recursive self-hashing. Recompute the affected SHA-256 values and regenerate the master after a design edit. If producing an archive release, verify member names, integrity and byte equality against the same revision.

| Design file | SHA-256 |
|---|---|
| 00_START_HERE.md | `eb96f7031219c06d26886df8a84bf43300cce5bbdcb3b72a085b62aa2c848d26` |
| 01_PRD.md | `fbe716bc19ce7c8a4cd4361628524198271142c6b2844072b812e45cac7fb026` |
| 02_SCOPE_AND_DECISIONS.md | `4b4652afca39e7ebbbf34c2c78aa4f6dc0dfaa9faab9ec5dedc3eddd95dc24cb` |
| 03_UX_AND_WORKFLOWS.md | `d9bb610251bc3b3374e4c03be1d32f2222ad510dee679e8a21fdbb55f1fb127f` |
| 04_SYSTEM_ARCHITECTURE.md | `619d9bde2ae9fc4c90f590160111b1e470492aff2e811fb414da7f5b0d8333dc` |
| 05_COLOR_ENGINE.md | `de2155155d0856e99c3ac5eaa2ddaaa9b4c5dc2a40f6f4ba7c5b42ae5badd56e` |
| 06_VIDEO_AND_MASKS.md | `f13edfcc97b574916dcb296e046692b45c8eb0875772c6559cb90af8e319f224` |
| 07_THEME_MEMORY_AND_LEARNING.md | `976692fb99e804cdf4422d4108ff6e0c325b5e4958a6e7b90eb6682ccbe01e9d` |
| 08_AGENT_AND_MODEL_CONTRACTS.md | `79b3584ff71b6d0a60fc1ee116d8023e49dbe50d05a8da7cdf959d8504b51ea6` |
| 09_DATA_MODEL_AND_STORAGE.md | `44b9c90145fc0fcb067e43a665e3f2c032f5b2eb81a944e7f33a754227b09b8b` |
| 10_MEDIA_AND_EXPORT.md | `88d9442b8e13d240e1f5003b65b6e22038a8c027ae4b7b26a567c6d5d28164cd` |
| 11_EDITOR_INTEGRATIONS.md | `6ee73c3aa3045e02c2a141c6a8c4a7ebfb7bc7b573d25da9c9ce7e0e24129393` |
| 12_PERFORMANCE_AND_RENDERING.md | `e975a6b62e5d9d562e44bcfdf470b5f406e2773db6e85ba16b2e2f1dbe055dd6` |
| 13_API_AND_JOB_PROTOCOL.md | `bd3dad5733289c1915a36616cda9ea004ff5923791aa0465daa81a5fdfb6ed7e` |
| 14_QUALITY_AND_TEST_PLAN.md | `abbd8bd534922e47e69c81e3d6100febdcab68ca7332c3863aa1ea5e2da0bafc` |
| 15_EVALUATION_AND_BENCHMARKS.md | `de7b2e73e3eac62c59147e02a966d00b42b353a4ba6282ce0de9686e321f051d` |
| 16_IMPLEMENTATION_BACKLOG.md | `33acb4706699914f11c8b9abf08ddf861cbbc262e9cb16a22c39db9b916aac72` |
| 17_CODEX_HANDOFF.md | `4fed6d80cdf0eead4d1c65508ab734aa3bcf57f464f586c4f57bcfada1016f24` |
| 18_RISK_REGISTER.md | `467c7f06d38c6369fb3c26bd4e528ad127eb531bace7776ff94a089ef67af943` |
| 19_REFERENCE_FIXTURES.md | `f30025ec37da21f3881e450d41710605cb521ff09ef601cb05558a7d40c072ce` |
| 20_RESEARCH_AND_SOURCE_REGISTER.md | `068c7468d050bb742713cb4694edc97402cb914b16545de6c8682b9b346d6eb8` |
| 21_DEPENDENCIES_AND_LICENSES.md | `b02b81de4f773d606b5f955908d8307dfa08106fa42c0b03fdae239abf0a07de` |
| 22_SECURITY_PRIVACY_AND_PACKAGING.md | `b5b4a1084a9993b5ee30fe75a8e7b033fcd2851d42cb8e4df0b7047ef37d04d1` |
| 23_RELEASE_GATES.md | `b78a87197607897b936ae3c2ee8b399ca8d5da491460a29b90caba043e557711` |
| 24_TRACEABILITY_MATRIX.md | `d0254e28cef549f519045de7555231487c58ebb15fee0fe92e389446247d32ca` |
| 25_ADVANCED_EXTENSIONS.md | `1a0b9bd0ef80eb1f038494554cf0cf11a8a8bda02c9b3e1654547eaed04826f0` |
| 27_STAGE_PLANS.md | `d8c1d6cbd5a95e5497196173a8012d8f045fe4f37ea00bd38af346aaa21c330c` |
| 28_SETTINGS_CATALOGUE.md | `561e2f34d55f418642f0b114ca125f2fdfd685eb3e199ce10eac479d69e39269` |

## 6. Planning revision verification

The revision check ran in the local workspace on Darwin arm64 with Python 3.9.0. It compared the 26 original design fingerprints before refreshing them. Twenty-two pre-existing documents matched the original bytes. The changes were to the entry point, PRD, backlog and handoff, with two new planning documents and this updated report.

| Check | Observed result |
|---|---|
| Numbered source documents | 29 documents in sequence. Markdown fences balanced and 111 local file/heading links resolve. |
| Product coverage | 54 PRD requirement IDs match 54 unique traceability rows. The stage plan includes 27 workflow stories. |
| Stage coverage | Each of the 81 backlog tasks maps to exactly one of 28 stage slices/research items. Dependencies resolve and are acyclic. TG-000 is the sole unblocked initial task. |
| Test references | 72 named tests in the catalogue. Test references in the backlog, traceability matrix, stage plans and settings resolve, including compact ranges. |
| Settings coverage | 97 settings/policy rows across six areas, eight deferred capability families and eight settings acceptance cases. Proposed defaults are marked in 28. |
| Consolidated edition | All 29 source documents appear in order, local anchors resolve and fenced content matches the source documents. All 28 current design-file hashes match the refreshed table. |

The planning checks did not rerun the original embedded-code experiments. TG-000 bootstrap, native app, preview/export measurements, live provider, editor and distribution gates remain open.
