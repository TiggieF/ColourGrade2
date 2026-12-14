# G-P0 IPC acceptance evidence

The selected IPC checks passed on the clean Apple Silicon checkout at commit
`18ecbdb577cc1cdd50eeb9638221e29934de0f5c` (tree
`ffb272daf693bae92f6c8a891d2fe3c8cf476dbf`). The run used a Mac14,9
on arm64 macOS 27.0.1 (26A434), Xcode 26.2 (17C52), Apple Swift 6.2.3,
macOS SDK 26.2, CPython 3.11.18 and SQLite 3.51.3. The library schema is 2.
The native and Python services use `tg-color-1` and domain schema `1.0.0`.
The worker identified itself as `tg-analysis-p0p1-1` and negotiated protocol
`1.0.0`. The native binary is a SwiftPM debug XCTest bundle. The Python tests
ran the private subprocess entry point from the checkout in the local
pinned development environment.

| Test-plan ID | Executed assertions and observed result |
|---|---|
| T-IPC-01 | Python decoded a multibyte UTF-8 message at every byte split, including the header/body boundary, and decoded coalesced frames. Duplicate lengths, oversized headers/bodies and EOF inside a body produced native `protocolFailure` and Python framing failure. The worker subprocess exited with code 2, issued a bounded diagnostic and dispatched no trailing hello. A new connection negotiated successfully. The native test for one separator byte after an 8,192-byte header reproduced an early failure before the change and waited for the remainder after it. |
| T-IPC-02 | The Python worker returned -32601 for `CommitManualGrade`. It rejected the unknown schema version, extra field, invalid candidate ID, foreign theme and unavailable job artifacts. The valid recorded-proposal control still completed. The native coordinator rejected the unsupported method before recording its input and reopened at revision 2 with the original recipe and current grade intact. The separate in-memory provider fixtures rejected the unknown edit path and invented mask identity, and accepted the corresponding authorized controls. |
| T-IPC-03 | An exact retry returned the committed receipt and a changed payload using the same ID returned `IDEMPOTENCY_MISMATCH`. Two different commands with different recipes and the same expected revision ran against independent connections to the same library. One receipt advanced revision 2 to 3, and the other command returned stale with actual revision 3. Reopen showed only the original and winning grade, with the winner active. Retrying the winner returned its original receipt. |
| T-IPC-05 | Cancelling a queued attempt prevented it from starting. In a running attempt, committed cancellation intent discarded a later successful result, including its blob. The recorded worker returned `E_CANCELLED` for a submitted slow fixture. After a successful worker response, another cancellation acknowledged the same attempt as already terminal. Native cancellation after success preserved the committed result across reopen, and cancellation of a completed export preserved its destination bytes. The original grade and project revision survived. |

The selected results total 15 Swift XCTest methods and 10 Python unittest
methods with zero failures and zero skips. Fixtures use inline wire data,
temporary libraries, a generated 2×2 sRGB still, recorded proposals and
synthetic export bytes. The provider transport in the two Swift planning
fixtures is in-memory. The coalesced slow-worker test observes cancellation
after request submission. The separate coordinator test establishes the
durable running-state race. Application launch, the packaged XPC route,
Final Cut Pro, live provider calls and end-to-end cancellation timing are
outside this run.

## Fixture and build hashes

| Input or result | SHA-256 |
|---|---|
| `services/analysis/tests/test_protocol.py` | `309ebd69bb2414df042049d600ab8626fe7e11bbcfda80c9dca53c5eab3dc3b0` |
| `services/analysis/tests/test_worker_subprocess.py` | `f5f1d7dea3b69883eb70126cdfb5968a0d9e3c32aa37695374f3eba4b9452484` |
| `services/analysis/tests/test_preference.py` | `0d15a2e7a29f6f6128e5346b1a25ad618193659b2d785e88afa136f345c70d18` |
| `services/analysis/tests/test_reference.py` | `d2b30125a0086c8e6dd4aaf9165af94c50da396b24e261ca323957e825e3b0c9` |
| `WorkerTransportTests.swift` | `b98e87c6a34aa23d124837ede954f10eb110a6c251d4624cfdab9367f0d0d0c5` |
| `CoordinatorTests.swift` | `f52ff50a7249f1cddbd6063d2dcc48ca78e7b8773581ebffe4537de57b13fc35` |
| `VideoExportRecoveryTests.swift` | `2b4b2f3cdb37ac841a0bff947ce15afe43025b737fce5efe993b64a3b7e87ed6` |
| `CloudPlannerTests.swift` | `1d3c952d00bc9051526ed63eb0e468fc9cd723ab2787e3222c44dbff762001c6` |
| `tools/dev-requirements.lock` | `3d7312c290f484c058d276e7debdb2a9178e4173a3a7ca0890659b97e6f65580` |
| `vendor/CSQLite/sqlite3.c` | `9512509b1bccb7461f79bea8aad6280ae4699e925fa4804381b71f59e7efb0c5` |
| Python interpreter | `2dbdd6e2fd14df61c675551e8409243fbfbf3910d48cc5c1617a697c81ff6b9a` |
| `ThemeGradePackageTests.xctest/Contents/MacOS/ThemeGradePackageTests` | `e80b1759c350280d5dac7e1b8d0c9e4061e634418caf732c16130a8aeee7f4e4` |
| `swift.log` | `368c7760aba4e7f24465334f0e92a4a49ddb7ec607c12a76141e918bfe940e1b` |
| `python-protocol.log` | `b86f8465dc84a7dcfe0cd54e875f8ff6dc4881689c33500ac2d6640936fed72a` |
| `python-worker.log` | `c4f25909e1923237325c23326780872ca48f0ba363452f42f76bbddc4046ee55` |
| `native-header-red.log` | `f9125daa6d9f6280d24ba8ac301f6a7ad43ff27fe4b9bc39cf5dd6d39977752f` |

## Replay

After the standard development bootstrap, run from the repository root.
Original logs were under `.worktrees/colourGrade-p0-p4/.build/evidence/p0-ipc/`,
copied from the retired IPC acceptance worktree. The `p0-p4` worktree was
removed on 13 December 2026. The logs are in the evidence archive described
in [development evidence](development-evidence.md), under the same `.build/`
paths.

```bash
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swift test --jobs 5 --filter 'CoordinatorTests/(testConcurrentGradeCommandsAtOneRevisionCommitExactlyOneReceipt|testUnknownWorkerMethodLeavesNoJobInputOrGradeChange|testCancellationWinsLateCompletionAndReopenInterruptsRunningAttempt|testExactRetryAndWriteFaultLeaveOneGradeAndOriginalUntouched|testArtifactAuthorizationRejectsTraversalSymlinkAndDigestMismatch)|WorkerTransportTests|VideoExportRecoveryTests/testReopenRemovesInterruptedStageAndRetryKeepsTheSameFrozenJob|CloudPlannerTests/(testDisabledAndUnauthorizedProposalsDoNotBecomeApplicableEdits|testRegionProposalRequiresTheExactReviewedTargetAndRejectsScopeEscalation)'
export PYTHONPATH="$PWD/services/analysis"
.build/venv/bin/python -m unittest discover -s services/analysis/tests -p test_protocol.py -v
.build/venv/bin/python -m unittest discover -s services/analysis/tests -p test_worker_subprocess.py -v
```

## Packaged cancellation and worker recovery

The clean `777c56df7924627bd5fc310b1da576ac325e8c50` Mac bundle passed strict
and detached integrity checks and ran the signed AnalysisHost XPC service
and its bundled worker. Build ID is
`db88d614da1834ac2c9e407dacc47ac607c4cb04d5e2e25a537b4ddb9f7d298c`
and the detached catalogue SHA-256 is
`89d4e7d397d7793449bc0186359e3a3710120d453db35d035210515ca8647760`.
Three isolated runs used the generated tagged sRGB fixture and the
recorded `slow_cancel` computation on a Mac14,9 running arm64
macOS 27.0.1 (26A434).

| Scenario | Observed result |
|---|---|
| Cancel during computation | The native coordinator committed cancellation intent after receiving the attempt's compute-start notification. The matching worker acknowledgement arrived in 0.173–0.185 ms, meeting the 2 s target. The real worker returned `E_CANCELLED` and closed in 94–103 ms after cancellation. |
| Worker suspended during computation | No acknowledgement or cancellation result arrived. The ten-second response and grace window elapsed, and separate XPC teardown reaped the worker. Total observed closure was 10.021–10.024 s. |
| Worker killed during computation | Transport reported failure and closed the attempt in 0.005–0.075 s. The job was recorded as failed. |
| Recovery and cancel after success | A new logical job on a fresh worker completed and retained its output when cancellation was requested after success. None of the proposal jobs materialized a candidate, changed the active grade or created theme evidence. Reopen preserved the terminal states, and a later manual grade committed. |

An independent read-only SQLite check verified both cancelled attempts
recorded intent before reaching their terminal state, the two cancelled
jobs and the crash produced no output, and the successful output matched
its content hash. The three libraries passed integrity and foreign-key
checks and contained two grade versions each, from import and the later
manual save. These timings cover the headless packaged path and its
synthetic computation. Malformed and fragmented replies were tested
separately at the native transport boundary. Recovery above exercised a
new job and a fresh worker process.

The focused regression failed before the change when the client exited
without observing the matching acknowledgement. The fixed client handles
cancellation across a fragmented original response and discards its late
result. The integrated non-Final Cut Swift suite passed 143 selected
XCTest cases and nine Swift Testing methods. All 45 Python worker tests
passed on the implementation commit.

The tested bundle is `.build/p0-ipc-verified/ThemeGrade.app` in the
integration checkout. To replay from that checkout, run:

```sh
trial="$(mktemp -d)"
isolated="$(mktemp -d)"
env -i CFFIXED_USER_HOME="$isolated" \
  .build/p0-ipc-verified/ThemeGrade.app/Contents/MacOS/ThemeGrade \
  --verify-analysis-ipc "$trial"
```

The diagnostic writes an isolated library inside the supplied empty
directory. Logs and the independent report are under integration
`.build/evidence/p0-packaged-ipc/`. The report SHA-256 is
`5de7fd3d99dadaf7ed1247b64ee5c8af9d719fe104c081fa1c439374408dc67d`.
