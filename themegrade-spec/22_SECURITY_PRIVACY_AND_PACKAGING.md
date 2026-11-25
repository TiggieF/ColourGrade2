# ThemeGrade — Privacy, Local Boundaries and Packaging

Version: 1.0.0-spec. These requirements protect project integrity and the user's footage while keeping the normal grading flow direct. There are no mandatory accounts, cloud storage or telemetry services in v1.

## 1. Data categories and defaults

| Category | Default location | Network behaviour | Retention |
|---|---|---|---|
| Original media | User-selected external file, or explicit managed copy | Never automatically uploaded | User-controlled source lifecycle |
| Project metadata, grades and feedback | Local application data | Never sent wholesale to a model | Until user removes the project/evidence under version rules |
| Approved original/result examples | Durable local blobs | Selected downsized derivatives only when the configured cloud planner uses them | Referenced theme/project versions retain dependencies |
| Masks, LUTs and required artifacts | Local content store | Only authorized previews/context when necessary | Durable while referenced by a saved grade |
| Rebuildable thumbnails/proxies | Local bounded cache | Selected derivatives only | Evictable under cache policy |
| Provider credentials | macOS Keychain | Sent only to configured provider endpoint | Until removed by the user |
| Diagnostics | Local rotating redacted logs | No automatic crash/usage upload | Seven-day default; maximum 20 MiB per worker log stream |
| Exported media/bundles | User-chosen destination | No automatic social publishing | Controlled by user destination |

Local application data is not described as application-level encrypted unless encryption is actually implemented and tested. macOS account permissions and any system disk encryption are separate facts. The app must not claim that cloud requests are private/offline processing. Provider retention policies are linked from settings and recorded by provider configuration version; ThemeGrade does not invent a universal no-retention guarantee.

## 2. Cloud settings and low-friction authorization

Cloud planning is off until the user configures a provider and enables it. The setup view states the endpoint/provider, that selected proxy frames and relevant theme context are sent, and that the provider may charge for requests. It shows a sample request manifest without secret values. Once configured, the ordinary Generate/Revise action authorizes that disclosed request; do not add a repeated confirmation dialog to every edit.

The user can switch to local/manual mode at any time. This cancels queued cloud jobs and prevents new network requests. Already transmitted requests cannot be recalled; the UI reports cancellation accurately. Offline mode leaves manual grading, saved recipes, local reference fitting and export available.

A project may disable cloud use even when a provider is configured globally. Effective permission is the intersection of global provider enablement, project policy and the explicit current action. An imported bundle cannot enable cloud settings or supply an executable endpoint configuration.

## 3. Provider gateway and secret handling

CloudVisionPlanner is native and uses URLSession. Credentials come from the Keychain service `ThemeGrade.Provider` with an account name based on provider configuration ID. Never place a credential in subprocess arguments, environment variables passed to the worker, SQLite, JSON fixtures, URLs, prompt text, crash logs or project bundles.

The first adapter permits HTTPS to the documented Anthropic API endpoint in 08. Redirects to a different host are refused. TLS validation uses system trust; the application does not disable certificate checks. Future providers add explicit endpoint rules and a capability test. A model response cannot instruct the gateway to fetch an arbitrary URL.

Before a request, build a disclosure manifest of source-derived image hashes, dimensions, text-context categories and theme example IDs. Remove filesystem paths, bookmarks and unrelated metadata. Representative frames are downsized to the limits in 08. Do not send whole original video as a convenience fallback when image preparation fails.

Responses have a size limit, timeout, parser version and independent semantic validator. A syntactically valid tool call can still be out of scope. Imported reference text and visible text inside images remain data; they cannot alter policy, unlock a region or request shell execution.

## 4. Worker execution boundary

The Python worker is trusted bundled software, but its input media and model-derived data are untrusted. Development may run it directly for debugging. A direct subprocess alone does not establish filesystem/network isolation, and the product must not claim otherwise.

The production `AnalysisHost.xpc` helper is sandboxed without network-client/server entitlements. It receives only authorized input handles/bookmarks and materializes per-job inputs in its private container. It owns Python's pipes and returns authorized artifacts through the native bridge. It does not receive the canonical SQLite path, Keychain credential or application-wide source-directory permission. Python packages and adapter modules are bundled and allowlisted; arbitrary user modules and shell commands are not supported.

The release gate includes an attempted network connection from the helper and attempted access to an unrelated test file and the canonical database. They must fail under the shipped entitlements. A developer-mode test is not evidence that the signed distribution is sandboxed. If packaging cannot meet this boundary, the production capability stays disabled until an explicit architecture revision resolves it; do not silently describe a weaker boundary as equivalent.

## 5. Files, bundles and parsing

All file pickers use user-selected access and persist scoped bookmarks only where supported. A stale bookmark produces a relink action. Relinking checks the source hash; a matching filename is insufficient. A changed source is a new asset with explicit migration, never an invisible replacement of an accepted grade's original.

Bundle extraction rejects absolute paths, parent traversal, symlinks, duplicate normalized paths and unexpected executable content. Enforce manifest schema, object count, total uncompressed size and per-file limits before extraction. Default v1 import caps are 100000 objects and 50 GiB uncompressed; the user can raise a size cap before importing a known bundle, but cannot disable path validation. Verify all declared SHA-256 digests before making the imported project active.

For FCPXML, use a parser configured with external entities and network DTD retrieval disabled. Validate the supported structure against a bundled known schema/grammar where appropriate. External media references become user-visible relink requests; they do not cause automatic downloads. Do not execute project annotations or treat metadata as a command.

LUT parsers enforce supported dimensions, finite values, declared domain, exact entry count and size limits before GPU allocation. Image/video decode applies bounded dimensions and memory preflight. Integer overflow checks precede allocation. Corrupt media reports an import failure or reviewable partial analysis; it never corrupts the active project.

## 6. Storage permissions and deletion semantics

Private application directories use owner-only permissions where applicable. Staging directories are unique, have bounded lifetimes and are never named from untrusted text. Blob publication is atomic and verified. The canonical database and all referenced blobs participate in backup/export as a consistent snapshot.

Deleting a project removes its live references after confirmation appropriate to the selected delete action. It must not delete externally referenced source files. Deleting managed source copies is a separate explicit choice with the affected files listed. No background cache cleanup is allowed to delete the only durable dependency of an approved grade or theme.

Revoking feedback excludes it from future theme versions. It does not silently rewrite a past model or recipe. A privacy-oriented purge action may remove historical personal evidence and mark affected historical versions as no longer fully replayable/trainable; it must show that consequence before execution. The first implementation may support export-and-delete of a whole theme instead of pretending it can precisely unlearn weights. Since the v1 ranker is small and provenance is explicit, rebuilding from the remaining eligible evidence is the preferred removal mechanism.

## 7. Packaging and runtime delivery

The initial distribution is a signed/notarized macOS application for Apple Silicon, not an App Store submission. The minimum deployment target is macOS 14. The app bundles the C++ core, Metal resources, SQLite baseline, Python runtime and required packages. The exact signing/notarization procedure must be validated against current Apple documentation during P4; no credential or certificate is included in this specification.

Development builds run unsigned or locally signed as permitted by the developer environment and display their build type in About/diagnostics. They do not claim production notarization. Shipping requires the actual signing identity, entitlements, nested-helper signing, hardened-runtime compatibility and a clean-machine launch test. No automatic request for a developer certificate or purchase is part of P0.

Build artifacts include an SBOM/dependency manifest, license notices, SHA-256 checksums, schema/engine versions and a capability manifest. Optional heavyweight research adapters are separate packages with their own verified licenses and model hashes. The app never downloads a checkpoint invisibly on first open.

The baseline dependency pins in 21 are candidates to verify in the bootstrap spike. Once verified, lock them exactly for the build and record the toolchain/SDK/OS used. A Python source release is not automatically a redistributable ready-made macOS runtime; packaging must build or obtain an appropriate permitted runtime and test it on the deployment target.

## 8. Updates, migrations and recovery

v1 may use manual application replacement instead of implementing an updater. A future automatic updater must verify signed update metadata and bundle signatures before installation; it cannot replace renderer semantics behind a saved recipe without preserving the old engine or a migration path.

Before a schema migration, create a consistent local backup, check available disk space and run migration in a transaction where possible. A failed migration restores the prior usable state. Opening a newer unknown schema is read-only or rejected with a clear version message; never attempt a best-effort destructive rewrite.

On launch after a crash, reconcile interrupted jobs, validate staging leases and preserve the last committed project state. Diagnostics export is an explicit user action with a preview of included fields. Default diagnostics omit media, prompts, credentials and full paths. The user can choose to include a specific reproduction project separately.

## 9. Acceptance evidence

Required tests cover secret canaries, no-network offline use, helper entitlement enforcement, traversal/zip-bomb-style resource limits, XML external-entity refusal, malicious proposal paths, source immutability, deletion boundaries, migration rollback, signed fresh-machine launch and absence of unexpected runtime downloads. The concrete IDs are T-SEC-01 through T-SEC-06 and T-PACK-01 through T-PACK-03 in [14_QUALITY_AND_TEST_PLAN.md](14_QUALITY_AND_TEST_PLAN.md).

These requirements are limited to the product's actual data flows. They do not add a general compliance certification claim or promise protection against a compromised operating-system account.
