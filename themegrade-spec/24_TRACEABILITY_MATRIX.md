# ThemeGrade — Requirements Traceability

Version: 1.0.0-spec. This maps all 54 product requirements to implementation tasks and acceptance evidence. It is a planning matrix, not a completion report. Task IDs are in [16_IMPLEMENTATION_BACKLOG.md](16_IMPLEMENTATION_BACKLOG.md); test IDs are in [14_QUALITY_AND_TEST_PLAN.md](14_QUALITY_AND_TEST_PLAN.md). Domain document numbers identify the authoritative contracts.

## 1. Functional requirement coverage

| Requirement | Implementing tasks | Contract documents | Acceptance evidence |
|---|---|---|---|
| FR-001 Standalone operation | TG-001,012,014–029 | 03,04,10 | T-UI-01, T-REPRO-01, T-PACK-01 |
| FR-002 Declared formats | TG-014,030,031 | 05,10 | T-MEDIA-01/08 |
| FR-003 Immutable sources | TG-006,008,014,040 | 04,09,10 | T-DATA-01, T-MEDIA-06/07 |
| FR-004 Source interpretation | TG-002,014,030,031 | 05,06,10 | T-COLOR-01, T-MEDIA-01/02/04 |
| FR-005 Reference media | TG-023,024,032 | 03,05,06 | T-LEARN-04/05, T-MEDIA-01 |
| FR-006 Selected reference facets | TG-024 | 03,05,08 | T-LEARN-04; six global facets in 05; automatic skin-reference matching/texture remain gated extensions |
| FR-007 Language corrections | TG-035–038,052 | 03,08,13 | T-MODEL-01–04, T-IPC-04 |
| FR-008 Up to three candidates | TG-011,021,036,055 | 03,07,08 | T-LEARN-08, T-UI-01 |
| FR-009 Comparable choices | TG-008,021 | 03,07,09,13 | T-DATA-02, T-LEARN-03 |
| FR-010 Manual controls | TG-017,018 | 03,05 | T-COLOR-02, T-UI-01 |
| FR-011 Exact grade restoration | TG-005,018,027 | 05,09 | T-REPRO-01, T-COLOR-10 |
| FR-012 Explicit approval | TG-020,021 | 03,07,09 | T-LEARN-02/03 |
| FR-013 Theme management | TG-019,020,044 | 03,07,09,13 | T-DATA-03/08, T-UI-02 |
| FR-014 Visible feedback scope | TG-020,035,052 | 03,07,08 | T-LEARN-01/02, T-UI-02 |
| FR-015 Theme isolation | TG-002,007,020,022,053 | 02,07,09 | T-LEARN-01/03/07 |
| FR-016 Source/result examples | TG-020,022,027 | 07,09 | T-DATA-02/07, T-REPRO-01 |
| FR-017 Contextual correction history | TG-020,035,036,044 | 07,08,09 | T-IPC-04, T-UI-02 |
| FR-018 Same-source reasons | TG-021,053 | 03,07,09 | T-LEARN-03/06 |
| FR-019 Inspect/retract evidence | TG-044,054 | 03,07,09 | T-DATA-08, T-UI-02 |
| FR-020 Retrieve approved examples | TG-022,027,035 | 07 | T-LEARN-01/05 |
| FR-021 Optional preference ranker | TG-053–056 | 07,15,19 | T-LEARN-06/07/08; B3/B4 held-out report |
| FR-022 Theme versioning | TG-020,044,054 | 07,09,13 | T-DATA-03/08 |
| FR-023 Accepted-version pinning | TG-018,020,040,044 | 07,09,10 | T-DATA-03, T-REPRO-01 |
| FR-024 Neither semantics | TG-021,053,055 | 03,07 | T-LEARN-03/08 |
| FR-025 Unsupported/uncertain context | TG-023,035–038,045,052 | 03,05,08 | T-MODEL-02/04, T-UI-04 |
| FR-026 Shot boundaries | TG-032,034 | 06 | T-VIDEO-01/04 |
| FR-027 Stable shot grade | TG-031,034,045 | 05,06,12 | T-VIDEO-02/03/04, T-COLOR-09 |
| FR-028 Region selection | TG-047,049,052 | 03,06,08 | T-VIDEO-05/06 |
| FR-029 Region tracking | TG-048,049,056 | 06,15 | T-VIDEO-05/06; real moving-footage report |
| FR-030 Time-local corrections | TG-034,050 | 05,06 | T-VIDEO-02/04, T-COLOR-04 |
| FR-031 Full appearance locks | TG-051,052 | 05,06,08 | T-COLOR-08, T-VIDEO-06 |
| FR-032 Preserve scene geometry | TG-004,005,050 | 05,06 | T-COLOR-02/04/05, T-MEDIA-04 |
| FR-033 Useful diagnostics | TG-015,045,049,051 | 03,05,06,15 | T-UI-04, T-VIDEO-05/06 |
| FR-034 Playback/comparison views | TG-015,021,033 | 03,06,12 | T-UI-01/03/04, T-PERF-01 |
| FR-035 Graded exports | TG-026,040,041 | 10 | T-MEDIA-02/03/05/06 |
| FR-036 LUT representability | TG-025 | 05,10,11 | T-INTEG-01 |
| FR-037 FCPXML exchange | TG-059–063 | 06,10,11 | T-INTEG-02/03 |
| FR-038 Timing/audio/metadata | TG-030,039–041,060–063 | 06,10,11 | T-MEDIA-02/03/04/05, T-INTEG-02 |
| FR-039 Credentials/disclosure | TG-037,038,065,066 | 08,22 | T-SEC-01/05, T-MODEL-02 |
| FR-040 Offline/manual continuity | TG-018,022,026,038,040 | 04,08,22 | T-REPRO-01, T-MODEL-01, T-SEC-05 |
| FR-041 Undo/redo/history | TG-008,017,018 | 03,09,13 | T-DATA-02, T-UI-01 |
| FR-042 Job correctness | TG-009,010,036,042 | 08,12,13 | T-IPC-01/04/05/06/07 |
| FR-043 Responsiveness/resources | TG-016,031,033,057,068 | 12 | T-PERF-01/02 |
| FR-044 Recovery/integrity | TG-006–010,042,067 | 09,10,13,22 | T-DATA-05/06, T-MEDIA-06, T-PACK-03 |
| FR-045 Portable bundles | TG-043,064 | 09,22 | T-DATA-07, T-REPRO-02, T-SEC-03 |
| FR-046 Approved outcome browser | TG-024,027,044 | 03,07,09 | T-LEARN-04/05, T-UI-02 |
| FR-047 Version provenance | TG-002,005,007,011,037 | 05,08,09,13 | T-DATA-04, T-COLOR-10, T-REPRO-01 |
| FR-048 Editable host effects | TG-072–076 | 11,12 | T-INTEG-04, G-P5 |
| FR-049 Export progress/storage | TG-010,040–042 | 10,12,13 | T-IPC-05/07, T-MEDIA-06 |
| FR-050 Explicit external actions | TG-008,037,038,062,066 | 08,11,13,22 | T-MODEL-04, T-SEC-01/04/05 |
| FR-051 Guarded schemas/migration | TG-002,007,067 | 02,09,13 | T-DATA-04/06, T-COLOR-10 |
| FR-052 Inspect/change theme memory | TG-020,044,054 | 03,07,09 | T-DATA-08, T-LEARN-07, T-UI-02 |
| FR-053 Comparative evaluation | TG-045,053–056 | 07,15,19 | T-LEARN-06 plus B0–B5 experiment reports |
| FR-054 Accessibility | TG-012,028,070 | 03 | T-UI-03 |

## 2. Cross-cutting invariants

| Invariant | Implementation boundary | Evidence |
|---|---|---|
| Rendering never invokes a model or advances a tracker | RenderService API, worker/job separation, plugin callbacks | Instrumented T-COLOR-09/T-INTEG-04 |
| Every final grade is a versioned supported recipe | Coordinator validator, immutable GradeVersion, renderer compiler | T-DATA-02/04, T-COLOR-10 |
| A comparison is between real immutable grades | MaterializeProposalCandidates before comparison | T-DATA-02, TG-F046 in 19 |
| Semantic revisions change for meaning, not incidental artifacts | Coordinator command classification and project_events | T-IPC-03/04, TG-F046–049 |
| A new remembered example becomes usable through explicit version/pin state | Add-to-theme macro and immutable receipts | T-LEARN-02, T-DATA-03/08 |
| Scope and theme isolation are enforced before ranking | Repository eligibility and query boundary | T-LEARN-01/03/07 |
| Grade replay is independent of model availability | Saved recipe/artifact closure | T-REPRO-01/02 |
| Export is frozen, validated and atomically published | ExportSnapshot and ExportCoordinator | T-MEDIA-02/03/05/06 |

## 3. Reading the matrix during implementation

Each requirement's implementation record must add code pointers, actual test/report paths and status. Do not replace the requirement with a task number and assume it is satisfied. When a task changes a shared contract, inspect all requirements mapped to that document. An optional feature disabled by a documented gate stays visible as disabled_optional; it is not marked passed.

All v1 requirements are covered above. FR-048 is explicitly P5. Texture, camera Log/HDR breadth, local model checkpoints and additional platforms remain versioned extensions in 25 rather than hidden v1 commitments.
