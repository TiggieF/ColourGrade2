# Development package provenance

Run `tools/bootstrap` before packaging. This example keeps the bundle in the checkout’s build directory.

```sh
export THEMEGRADE_APP_BUNDLE="$PWD/.build/package/ThemeGrade.app"
tools/themegrade package
tools/themegrade verify-package
```

Packaging first compares every Python and numpy file with its pinned archive. Then
`tools/package_payload.py` removes what the worker never loads, such as Python's
installers and numpy's tests, and ships the Python library compiled. It also replaces
numpy's own copy of OpenBLAS with a small library that forwards to Apple's
Accelerate. The manifest records each of these changes. Mask tracking needs no extra
package, so every build has it.
`tools/themegrade package-public` builds the same ad hoc package without verification
modes, in `dist/public/ThemeGrade.app` by default. `BuildInfo.json` records the choice
as `verificationModes`.

The app contains `Contents/Resources/third_party_manifest.json`, sealed by the
development signature. It records the native app and XPC helper, the Python runtime
and worker, SQLite, the staged wheels, the generated sample, embedded notices,
the build environment, and Mach-O linkage. The bundled native capability snapshot
supplies its supported schema and engine versions.

The package command prints two paths under `.build/evidence/`. The
`package-checksums-*.json` file records the final signed bytes, including the
outer app executable, its signature resources, and the manifest itself. Keep
that record with the bundle. To verify the exact build, set `CHECKSUMS_PATH` to the emitted path.

```sh
tools/themegrade verify-package "$CHECKSUMS_PATH"
```

The checksum record covers regular file data and modes, directory modes, and
symlink targets. Verification also checks the sealed in-app inventory and runs
strict recursive signature verification. The separate `package-development-*.json`
file maps the developer lock to the installed environment and identifies the
wheels copied from it into this package.

The SQLite archive is rehashed and its build inputs are compared with the three
archive members. The NumPy wheel hash came from uv's local download cache and is
present in the developer lock. Before trimming, the staged wheel files are
independently checked against the cached archives’ extracted RECORD fingerprints.
If the wheel file is retained under `.build/downloads/` with its original
filename, packaging rehashes it directly too.

Bootstrap retains the pinned Python Build Standalone archive under
`.build/downloads/`. Packaging verifies its SHA-256 before extracting the
runtime into private staging. The manifest records the archive, original
interpreter and library hashes, then records the packaged interpreter separately
after signing. Development tools still use the uv-managed Python environment.
[Astral release](https://github.com/astral-sh/python-build-standalone/releases/tag/20261026)

Run the distribution audit with the checksum file for the same package.

```sh
tools/themegrade audit-distribution "$CHECKSUMS_PATH" "$PWD/.build/distribution-audit.json"
```

The audit discovers Mach-O files by their headers and compares their arm64 load
records with the in-app manifest. It resolves bundled `@loader_path` dependencies
and image-local `@rpath` dependencies to exact checked bytes. It also records
each declared notice's size and SHA-256 alongside the component's recorded
redistribution status. Python source found inside a notice directory remains
visible as supporting source. The linkage check covers static load commands
and image-local runpaths. Runtime loading and licence clearance each require
separate evidence.

The `capabilitySnapshot` section binds the sealed native capability report to
the build, deployment target, schema versions and inventoried Python worker.
The audit hashes each probe in its canonical form and derives the codec,
profile and export-preset declarations from the passing probes. It rejects
claims of release support, verified editor hosts or verified optional models
in the development snapshot. The report preserves the machine and OS recorded
by the packaged probe.

The package is ad-hoc signed for local development. Distribution identity,
notarization, clean-machine installation, minimum-target runtime, release
migration/rollback, and release redistribution decisions remain pending.
