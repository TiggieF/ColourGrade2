# ThemeGrade — Coding-Agent Handoff

Planning revision 1.1.0. This is the canonical handoff. The workspace currently contains the specification pack. The task-runner commands below are deliverables for TG-001.

## Current checkpoint

| Item | State on 25 November 2026 |
|---|---|
| Objective | Build a standalone Mac-first colourist that replays pinned grades and reuses explicit theme evidence. The first executable milestone is the G-P0 offline native replay. |
| Work completed in this planning revision | Updated the [PRD](01_PRD.md), clarified dependencies/evidence in [the backlog](16_IMPLEMENTATION_BACKLOG.md), added [stage plans](27_STAGE_PLANS.md) and [settings ownership/defaults](28_SETTINGS_CATALOGUE.md), and refreshed the reading order, consolidated edition and [specification validation report](26_SPEC_VALIDATION.md). |
| Source and Git state | `colourGrade/` and `themegrade-spec/` are outside Git. There is no implementation checkout, commit, branch or worktree to resume. Check again before scaffolding. |
| Verified evidence | Planning revisions are checked in 26. No toolchain lock or native build exists in this pack. There is no running task or benchmark recorded. |
| Decisions | Current ADRs govern the implementation. Presentation and product defaults added during planning are marked **Proposed** in 28. Offline P0 comes first. Provider, footage, host access and signing have their own later gates. |
| Next eligible action | Start **TG-000**. Inventory the actual host and resolve candidate pins against the target profile. Save OS/architecture/SDK/toolchain versions, lock/provenance results and a platform matrix showing what can run where. Advance TG-001 once the bootstrap record and lock resolution satisfy the TG-000 row. If a pin or platform fails, retain the exact failure, resolve the affected dependency or record the missing environment, and continue the portable checks that can run. |

**Read first for TG-000.** Read the P0 entry and P0-A in 27, the TG-000 row in 16, sections 1–3 of [21_DEPENDENCIES_AND_LICENSES.md](21_DEPENDENCIES_AND_LICENSES.md), the repository layout in [04_SYSTEM_ARCHITECTURE.md](04_SYSTEM_ARCHITECTURE.md), and G-P0 in [23_RELEASE_GATES.md](23_RELEASE_GATES.md). If source exists when resuming, inspect its build wrappers, lock/manifest files and CI before creating replacements. No application acceptance, performance evaluation, paid inference or host/packaging gate has run in this workspace.

## 1. What to give a coding agent

Place the Markdown pack at `docs/spec/` in a new repository. Keep the original files and source register so decisions remain traceable. Start with P0 and P1 from the backlog. The first useful output is a real standalone still-grading application with saved recipes and theme memory. Video, language, local masks and editor exchange follow in dependency order.

The first implementation does not need the user's camera, private footage, API key, Final Cut installation or a downloaded research model. It does need an appropriate development environment to build the Mac UI; portable core/worker/contract work can proceed elsewhere. Actual Mac/Metal/FCP gates must run on a Mac before being marked complete.

## 2. Copy-and-paste implementation prompt

The text below is an ordinary project instruction for the coding agent. It does not override the developer environment's permissions or safety controls.

~~~text
Implement ThemeGrade from the Markdown specification pack in docs/spec/.

Goal: a standalone Mac-first AI colourist for stills and short cinematic
videos, with theme-specific feedback/memory, reproducible immutable grades,
bounded optional vision-language planning, and staged Final Cut/Resolve
interoperability.

Read the current checkpoint in 17_CODEX_HANDOFF.md, then recheck the
workspace and Git state. Read 01_PRD.md, 02_SCOPE_AND_DECISIONS.md,
04_SYSTEM_ARCHITECTURE.md, 16_IMPLEMENTATION_BACKLOG.md and P0 in
27_STAGE_PLANS.md. Use 28_SETTINGS_CATALOGUE.md for setting ownership.
Before implementing a subsystem, read its authoritative domain document,
the relevant 09 data contracts, 13 protocol, 14 tests and 19 fixtures.

Begin TG-000. Inspect the actual host and tools. Record installed versions,
baseline lock resolution and unavailable platform checks. After that gate,
create or reuse the implementation repository and build commands in TG-001.
Implement the P0 vertical slice with a generated sRGB fixture, CPU renderer, durable recipe,
native viewer where supported, and close/reopen replay.

Continue in dependency order through P1. Preserve the contracts and do not
replace the renderer with generative image editing. Source bytes are
immutable. Every candidate must become an immutable unapproved GradeVersion
before pairwise feedback. Choosing, approving and teaching are distinct.
Filter by theme before retrieval/training. Project semantic revision guards
must reject stale mutations while append-only candidate/evidence/job writes
do not invalidate sibling comparisons.

Use the recorded planner only for its explicitly labelled test/demo path.
Manual grading, reference fitting, memory and replay must work without a
provider. The optional real cloud adapter is a later P2 capability with
native credential handling; never put a key in the worker or repository.
Do not download unverified research weights or introduce a cloud backend.

Implement real source files and meaningful tests; do not stop at a mock UI,
empty function stubs or a plan. Keep each task reviewable. Record task ID,
changed modules, commands actually run, results and unrun platform gates.
Update the task log only after evidence exists.

When a routine detail is unspecified, choose a conservative implementation
consistent with the contracts and record it. If documents conflict on
mathematics, hashes, time mapping, scope or serialization, stop only that
dependent path, report the conflict and create an ADR/fixture resolution.
Continue independent work. Do not invent capabilities, measurements or
approval to publish externally.

At each phase gate, run the required checks and provide the executable
artifact, limitations and exact next tasks. Continue the authorized backlog
when the environment permits; keep unavailable optional capabilities visibly
disabled. Do not mark Mac/Metal/host tests passed on a non-Mac host.
~~~

## 3. Reading order by implementation task

| Work | Read first | Why |
|---|---|---|
| Bootstrap/vertical slice | 02,04,05,09,13,19,21,27 P0 | Fix runtime, recipe and storage semantics before UI grows |
| Still workflow | 01,03,05,07,10,14,27 P1,28 | User actions, reference fitting, approvals and export |
| Planner/agent | 07,08,09,13,22 | Bounded proposals, frozen context, credentials and scope |
| Video/masks | 05,06,10,12,19 | Exact time, pixels, mask revisions and resource limits |
| Learning | 07,09,15,19 | Eligibility, reproducible solver, validation and evidence |
| Editor exchange | 10,11,13,14 | Representability, exact supported subset and host gates |
| Release | 14,18,21,22,23,24 | Integrity, packaging, limitations and traceability |

Read 20 to understand precedent and dependency availability. Its research descriptions are not executable contracts and must not replace the explicit baseline algorithms. Read 25 only when starting an approved extension; it must not cause P0 scope expansion.

## 4. First vertical slice in exact order

Start after TG-000/TG-001. Use the TG-002 contracts and dependency graph in 16 to identify which work can proceed concurrently.

1. Create shared types for UUIDv7, RationalTime, profiles, OpsV1 and RecipeV1. Validate the identity fixture and reject unknown fields/operations.
2. Extract and run the fixture generator from 19. Record its actual generated hashes. The raw float fixture is a test input, not an advertised end-user format.
3. Implement CPU decode → fixed operations → encode. Verify +1 EV on linear 0.125 gives 0.25; verify the two output encodings in 05.
4. Expose the checked C ABI. Add a render command that reads a recipe and fixture and writes a lossless test output with diagnostics.
5. Implement ContentStore and SQLite tables/migrations. Install both the main DDL and the generated immutability triggers described in 09.
6. Implement commands/revisions/idempotency and persist a GradeVersion. Close/reopen, reconstruct dependencies and reproduce the render without inference.
7. Implement framed transport and durable job lifecycle. Add the labelled recorded planner and materialize two immutable siblings with unchanged active state. Verify P0 comparison prerequisites through the coordinator.
8. Build the smallest native viewer around the real renderer. Commit an exposure adjustment, close the app, reopen the grade offline and check the exact fixture result and original digest. Consolidate G-P0 at TG-013.

P1 adds full gesture drafts and history, comparison judgments, theme-scoped approval and reuse on a second still. P1 verifies that a separate theme cannot retrieve approved evidence from the first theme.

This sequence intentionally exposes storage, colour and state defects while the UI is still small. Do not begin with a many-screen design that cannot reproduce a grade.

## 5. Required repository commands

TG-001 must provide these command names through a documented root script or task runner:

| Command | Expected behaviour |
|---|---|
| bootstrap | Check toolchain, create isolated dependencies, produce exact version/lock report |
| contracts | Validate schemas, parse golden payloads, check cross-language hash/time/profile fixtures |
| fixtures | Generate deterministic synthetic media/manifests into a build directory |
| test-core | Run CPU maths/ABI tests; run Metal parity only on supported Mac configuration |
| test-worker | Run deterministic analysis, solver, transport and failure fixtures |
| test-native | Run persistence/coordinator/media/UI tests appropriate to the host |
| benchmark | Run selected named benchmark suite and write a reproducible report |
| package | Build a development or production app bundle with explicit build type |
| check-spec-links | Verify local Markdown references, contract IDs and documentation integrity |

Do not use a successful command exit to hide skipped mandatory tests. Machine-readable output must distinguish pass/fail/skipped_with_reason. No command should require a provider key merely to run the deterministic baseline.

## 6. Concrete defaults and what can be decided locally

The core stack, schemas, colour math, operation order, time representation, scope rules, feedback kinds, job lifecycle and export strategy are already decided. They are not questions to send back to the user at the start of coding. The user can later choose a provider/model and supply real footage for evaluation.

The coding agent may choose Swift type names, internal view decomposition, test-framework wrappers, UI spacing and efficient buffer allocation, provided the observable contracts stay intact. It may simplify a nonessential animation or postpone a cosmetic panel without changing phase acceptance.

The agent must not silently choose a different colour space, invert a different transfer function, replace full-RGB locks with a soft prompt, treat “selected” as “liked,” mix themes in an index, remove unsupported operations on import, or call a model during rendering. Those change product meaning and require a versioned decision.

## 7. Handling a non-Mac development host

A Linux/Windows coding environment can implement and run portable C++ CPU rendering, Python analysis, JSON contracts, SQL fixtures and bundle logic. It cannot validate SwiftUI/AVFoundation/Metal/FxPlug behaviour by inspection. Keep native interfaces real and buildable; report platform tests as pending and provide exact commands to run on the Mac.

Do not substitute a browser demo for the native application without an explicit scope change. A browser prototype could illustrate the workflow but would not satisfy the native media/export/plugin requirements. The user's M2 Pro is a target for later actual measurements; no benchmark should be inferred from its name. The RTX machine is optional research capacity, not a required service.

## 8. Handoff report after each coding session

Report the most important outcome first, followed by implemented task IDs, changes affecting behaviour, actual test evidence, known limitations and the next dependency-unblocked tasks. Link the real files/build artifacts. Include failures and unrun gates. A good checkpoint says “P1 still import/replay works; these numerical and persistence tests pass; video export has not been implemented,” rather than “the AI colourist is ready.”

If a future implementation needs a signing identity, provider credentials or actual editor access, finish all safe code/fixture work first and request only the specific missing input at that gate. Do not ask for those inputs before the deterministic first build is useful.

