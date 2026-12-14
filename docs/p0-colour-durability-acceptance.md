# G-P0 colour and durability acceptance evidence

On 26 November 2026 the clean test commit `c47829947c3829dd4e472821c528d07e21191db6` (tree `cf00a003d306320f2a425015cce5b1430e7df4be`) was exercised on Mac14,9 with Apple M2 Pro, arm64 macOS 27.0.1 (26A434), Xcode 26.2 (17C52), Swift 6.2.3, Apple Clang 17, macOS SDK 26.2 and a deployment target of 14.0. The tests used a CMake 3.30.9 release executable, SwiftPM release XCTest bundle and CPython 3.11.18. The fixture bindings used domain schema 1.0.0 and reported SQLite 3.51.3, renderer `tg-color-1` and ABI 1. Swift migration coverage targets library schema 3. All operations used local synthetic input and disposable libraries.

## Outcome matrix

| Spec case | Executed assertion and outcome | Acceptance boundary |
|---|---|---|
| T-COLOR-01 | TG-F004 reran C01–C04 through `ReferenceFixtureBindings`. `profileTransferFixtures` in `native/core/tests/core_tests.cpp` checked sRGB decode on either side of 0.04045, sRGB encode on either side of 0.0031308, and Rec.709 decode at 0.5 against independent constants. The wrong encoded profile left the output unchanged. Unknown/PQ/HLG/Log recipe profile identifiers failed compilation with `E_COLOR_PROFILE_UNKNOWN`. | CPU transfer and recipe guards passed. An earlier native media report tested an actual PQ/BT.2020 file. Actual unknown ICC, HLG and Log file fixtures were unrun here. |
| T-COLOR-02 | TG-F004/005 checked C01–C04 and C11, including missing and reordered operations. `numericFixtures` checked C05–C08 and independent nonidentity balance and split-tone results. `frameValidation` checked visible clipping and its diagnostic counters, rejection samples for every operation's bounds, and C21 with `E_RESOURCE_LIMIT` and `NUMERICAL_RANGE_EXCEEDED`. | The C01–C08 numeric cases use the specified outputs and tolerances. The signed local layer path appears in the same C++ runner as C16 coverage for P3. The standalone intermediate sRGB value in C17 belongs to the local-layer fixture TG-F045 and was unmeasured here. |
| Applicable LUT sampling | `lutFixtures` checked C14 across all 4,913 exact vertices of the 17³ grid, including eight corners. The maximum encoded error was 0 and all alpha bits matched. An asymmetric interior RGB product/channel permutation checked red-fastest trilinear sampling. The native bind rejected a wrong vertex count. `ColorTests` checked the artifact digest, vertex count and file domain checks and complete-grade LUT export. | The C ABI proves the applicable P0 sampler cases. File parsing, complete-grade approximation and export belong to P1. |
| T-COLOR-05 | `frameValidation` and `exposureFixture` checked exact straight-alpha preservation, zero-alpha RGB, component and pixel counts for encoded import and final gamut clipping, and rejection of NaN, both infinities, out-of-range alpha and a premultiplied frame descriptor. `StillMediaTests.testTaggedPNGUnassociatesColourAndClearsTransparentRGB` decoded an independent two-sample PNG and matched RGB within 3e-5 with exact alpha for the fixture. | CPU and the selected native PNG decoder path passed. Additional native-format alpha cases and exporter paths remain part of P1. |
| T-DATA-01 | `testGradeAndExactRelinkPreserveReadOnlyAndWritableSourceBytes` checked linked import, grade, exact relink, changed bytes rejection and reopening with SHA-256 and mode checks for 0444 and 0644. `testStillPublicationRefusesSourceAndExistingAliasesInBothFileModes` protected the source path, hard link and symlink and published separate valid PNG bytes. TG-F006 independently observed unchanged source and saved state after reopen. | Cancellation here is exercised at the CPU or coordinator lifecycle boundary. Still export uses a separate final application rename. A single integrated cancel and alias matrix over both file modes remains open. Video cancellation and relink also have P2-specific obligations. |
| T-DATA-02 | The manual grade fixture rejected a pre-commit disk-full injection, kept the prior grade and returned a stable exact-retry receipt. `testCandidateSiblingsAndReceiptAreAtomicAcrossPublicationFailures` reopened after each content-install injection and the transaction commit injection. It found only the prior grade, identical active and accepted pointers, unchanged semantic revision, no examples and a healthy library. Success committed both recipe IDs and a retrievable receipt together, preserving those pointers and revision. TG-F006 checked immutable rows. The comparison path also exercised apply, shot approval and explicit theme example success. | Atomicity was observed at the public publication checkpoints for the two-sibling P0 fixture. A full manual-write-boundary sweep and the P1 approval and example fault matrix were unrun. |
| T-DATA-04 | `ContractTests` and worker `test_canonical_json.py` canonicalized one shared byte-level fixture and matched its prescribed SHA-256. It covers UTF-16 ordering, composed and decomposed Unicode content, negative zero and fixed/exponent formatting. Swift rejects duplicate decoded keys and overflow. Python rejects nonfinite numbers. Swift checked a semantic exposure change produces a different recipe digest and a nonmonotone recipe fails validation. TG-F001/002 supplied invalid IDs, digests and time bindings. | Fixture parity passed for Swift and Python. The fixture checks specific vectors and semantic sensitivity. |
| T-DATA-06 | `LibraryMigrationTests` passed five cases covering synthetic schema-1 and schema-2 backups and forward migration, checked rollback after DDL, missing backup artifact, and byte-preserving rejection of unknown schema 99. | Exact-build coordinator coverage passed. The archived cross-binary upgrade and rollback in [TG-067](tg-067-migration-recovery.md) ran on earlier builds. Its schema-2 to schema-3 report is independently bound below. |

The selected runs produced one CTest pass, 25 XCTest passes and two Python unittest passes. TG-F001–006 passed all six cases and 53 assertions with zero skips in a separate catalogue replay. The prior exact-build [IPC report](p0-ipc-acceptance.md) and [native replay and media evidence](development-evidence.md) retain their own build identities. The integrated Mac checkpoint below records later closure of the phase-applicable G-P0 cases.

## Replay

Run from a clean development checkout with the pinned toolchain and verified SQLite sources. Choose a new directory for the fixture catalogue replay.

```bash
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export MACOSX_DEPLOYMENT_TARGET=14.0
.build/venv/bin/cmake -S native/core -B .build/cmake-p0 -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_SYSROOT="$SDKROOT" -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DCMAKE_CXX_COMPILER="$(xcrun --find clang++)"
.build/venv/bin/cmake --build .build/cmake-p0 --parallel 4
.build/venv/bin/ctest --test-dir .build/cmake-p0 -V
xcrun swift test -c release --jobs 4 --filter 'ContractTests|ColorTests|StillMediaTests|LibraryMigrationTests|CoordinatorTests.test(GradeAndExactRelink|CandidateSiblings|CandidatesComparison|ExactRetryAndWriteFault|CancellationWinsLateCompletion|LinkedProjectBundle|ProjectReopens)'
PYTHONPATH=services/analysis .build/venv/bin/python -m unittest discover -s services/analysis/tests -p test_canonical_json.py -v
.build/venv/bin/python tools/p0-reference-fixtures.py --out .build/evidence/catalogue-replay
```

Original logs and `catalogue-c478299/report.json` were in `.worktrees/colourGrade-p0-p4/.build/evidence/archived-worktrees/p0-colour-durability/`, copied from the retired colour/durability worktree. The archived migration report was in the integration worktree under `.build/evidence/p4-schema3-verified/migration.vYXVqv/`. The integration worktree was removed on 13 December 2026. Both sets of records are in the evidence archive described in [development evidence](development-evidence.md), under the same `.build/` paths.

| Input or result | SHA-256 |
|---|---|
| `tools/dev-requirements.lock` | `3d7312c290f484c058d276e7debdb2a9178e4173a3a7ca0890659b97e6f65580` |
| SQLite 3.51.3 amalgamation archive | `acb1e6f5d832484bf6d32b681e858c38add8b2acdfd42ac5df24b8afb46552b4` |
| `fixtures/canonical-json-vector.json` | `33692b4b89758d2ea5d745b184a6d7ed12d313b2dd68c17569d48f087a66aa78` |
| Historical `independent-migration-report.json` | `c5ea2e599dbf569d829f1e6f47b79c3361666af9726faa266ac0737698b7db8e` |
| `catalogue-c478299/inputs/fixture-inputs.json` | `b8f9311ca9e7b579a0041ed4590d65893d26a93c9659dd14ecd1913db6e1ea73` |
| `catalogue-c478299/report.json` | `e1b00351d0d237138bc9c49c63ee8132212e72036ace937ce4a95a60bd931715` |
| `tg-core-tests` | `75ab55bc4e6c612dcf5e962f6e7a0756860da9a85d3b57745fa66d668c58caa4` |
| `ThemeGradePackageTests.xctest/Contents/MacOS/ThemeGradePackageTests` | `0d9989ac3b9954d2a80ab61fe93fe6daddd3cdabd1cc2425b33f8b4a4d29f75e` |
| `core-tests.log` | `7250662ae7d25b08affa5ffedbcb0d07a9cb7b118639bf6a19e17ac70577cec1` |
| `swift-tests.log` | `b20082d36802a7e515735d7e20a3ce9c734b428c3b252b56efe8b27dbe7d821c` |
| `worker-canonical.log` | `ce1df382a611a075a3fb1043ccfb2918f9da3e0cef4566342f53f7ea06fcbd7d` |

## Integrated Mac checkpoint on 2 December 2026

The clean `a912bef672aa554bbe9cdc2a6b27d14430dd81aa` build passed the
phase-applicable G-P0 checks on the Apple Silicon development Mac. The
release CTest suite, 145 selected non-Final Cut XCTest cases, nine Swift
Testing methods and 45 Python worker tests passed. The executable
TG-F001–006 catalogue passed all six cases and 53 assertions. The native
bundle independently imported and graded its tagged still, verified the
recorded comparison boundary, and reproduced its saved recipe and render
digests offline in a separate process. The packaged IPC replay acknowledged
cooperative cancellation in 0.180 ms, contained a hung worker in 10.018 s
and completed a fresh job after a crash.

| Spec case | Additional result on the integration branch |
|---|---|
| T-DATA-01 | The packaged native still export path refused the original path, hard link and symlink before rendering for each of modes `0444` and `0644`. A symlink introduced after staging was preserved, and final publication was refused. Cancellation after encoding left no export or receipt. A successful PNG16 round trip in each mode had independent peak channel error of `6.7949295e-06`. Exact relink and reopen preserved source SHA-256, inode, file mode and grade. |
| T-DATA-02 | The coordinator reopened the library after 28 public fault checkpoint injections: four manual-grade, three shot approval and 21 explicit Remember cases. Failed transactions preserved the previous pointers, receipts and artifact reachability. Remember retained its completed durable steps and resumed without duplicating approval, examples or version changes. This exercises the public checkpoints. Raw SQLite statement faults, actual process termination and uninstrumented bookkeeping remain outside the injected set. |
| T-DATA-04 / 06 and T-COLOR-01 / 02 / 05 | The refreshed catalogue, release core, Swift and Python tests reran canonical JSON, recipe and media profile rules, alpha/transfer/operation fixtures, immutable versions and migration. The separate packaged admission evidence below the historical media inventory covers a Display P3 still and actual PQ, HLG and Log inputs. |

The app diagnostic enters the production dispatch path after file selection.
It exercises cancellation and the final publication boundary. The desktop
CPU walkthrough independently covers the ordinary chooser and save sheet.
For verification from the bootstrapped integration checkout:

```sh
evidence_dir="$(mktemp -d)"
isolated_home="$(mktemp -d)"
env -i CFFIXED_USER_HOME="$isolated_home" \
  .build/p0-still-export-verified/ThemeGrade.app/Contents/MacOS/ThemeGrade \
  --verify-still-export-safety "$evidence_dir"
xcrun swift test --jobs 2 --filter 'CoordinatorTests|LibraryMigrationTests'
```

The package passed detached verification and static distribution checks.
The catalogue checksum is
`0d01329113c50fd4d6f0b9cab04d0f0ff28b5f89965c84bdd90033a066a6a497`.
Integration evidence is under `.build/evidence/p0-still-export-integrated/`,
including `run.hKiCt3/independent-still-export.json` SHA-256
`1528295e1bcc04b9f790a8b97e7138fc537d026a83a163acd694d7a44d3bd347`
and `catalogue-a912bef/report.json` SHA-256
`321cce860c44c0549b5dbe2c7a4ffac82bfa091d72a8cafee531a80772f39aa3`.
