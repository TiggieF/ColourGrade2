# TG-069 macOS distribution preparation

The local Apple Silicon bundle uses a development signature. Production distribution requires the release configuration, Developer ID Application signing, notarization, and a launch on a clean supported Mac. The current signing inventory has no Developer ID Application identity.

## Reproduce the local package audit

Run this in the bootstrapped P0–P4 integration checkout. Use the detached checksum catalogue printed when that specific app was packaged.

```sh
export THEMEGRADE_APP_BUNDLE="$PWD/.build/p4-managed-controls-verified/ThemeGrade.app"
tools/themegrade audit-distribution \
  .build/evidence/package-checksums-9e5ba00a0d483632ef5c3b3c8de7ab24bdf59817109ce48f5d87edac4e87c622.json \
  .build/evidence/p4-distribution-preflight/static-audit.json
```

The command verifies the sealed app inventory, detached catalogue, strict recursive signature, helper and interpreter entitlements, manifest deployment target, and the arm64 load commands of the inventoried native code. It checks the strict signature of each native file across all of its architectures and records the result by path. Packages created by the current packager require every file to pass. Reports for earlier packages display the individual results.

For `8535b95`, the command passed and reproduced the same report bytes across two runs. The JSON SHA-256 is `f045be60adbf1b9c9bc223aa53571f4757cf71c3d8eb77fb008edf29c18b7c52`. All 103 inventoried native files declare macOS 11.0 or 14.0. The audited app, helper, and interpreter were ad hoc signed. The helper carried only the application sandbox entitlement. The interpreter carried sandbox and inheritance entitlements. Redistribution review is pending for ten component records. The deployment-target result covers load commands. Actual macOS 14 execution remains open.

The development packager validates the original wheel RECORD before signing. It keeps valid native wheel files byte for byte, signs a wheel file only when its individual verification fails, and records its input and packaged SHA-256 digests. It then signs the interpreter and enclosing XPC helper with their existing entitlements, inventories the signed contents and signs the app. [Apple distribution signing guide](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)

## Reproduce the development SBOM

Use the ad hoc development app and its detached checksum catalogue. The generator and verifier run the same static checks as the distribution audit and require the ad hoc signatures on the app, helper and interpreter. Both commands work offline with the existing package tooling.

```sh
.build/venv/bin/python tools/package-provenance.py sbom \
  "$THEMEGRADE_APP_BUNDLE" "$CHECKSUMS_PATH" .build/themegrade.cdx.json
.build/venv/bin/python tools/package-provenance.py verify-sbom \
  "$THEMEGRADE_APP_BUNDLE" "$CHECKSUMS_PATH" .build/themegrade.cdx.json
```

The CycloneDX 1.6 document binds the detached catalogue and sealed manifest and capability snapshot by SHA-256. It records component versions, known PyPI identities, pinned archive digests, notice paths and digests, and each bundled arm64 Mach-O file's digest, deployment target and verified bundled load targets. Package and notice locations are bundle-relative. The output omits local account and machine details. Its `incomplete` composition marks the remaining inventory of vendored and other transitive constituents. Licence descriptions and review status come from the sealed manifest. Redistribution approval remains a separate release requirement. [CycloneDX 1.6 JSON reference](https://cyclonedx.org/docs/1.6/json/)

Verification regenerates the document and compares the exact JSON bytes. Keep it alongside the catalogue for the exact package that produced it. The development SBOM covers both package profiles, including the presence of OpenCV only when tracking is staged.

## Build a Developer ID candidate locally

On a clean checkout with an installed Developer ID Application identity, pass its certificate SHA-1 and Team ID to the release packager. It uses the release configuration, compiles out the verification modes and writes to `dist/release/ThemeGrade.app` by default. Set `THEMEGRADE_PACKAGE_TRACKING=1` when preparing the tracking profile.

```sh
tools/themegrade package-release "$DEVELOPER_ID_CERTIFICATE_SHA1" "$APPLE_TEAM_ID"
```

The preflight checks the explicit identity before staging. The packager validates pinned inputs, signs native code from its dependencies to the enclosing app, and requests secure timestamps. It uses Hardened Runtime for the app, XPC helper and interpreter. Before replacing the destination it verifies the sealed inventory, certificate and Team ID, sandbox entitlements and each native signature. It emits a detached checksum catalogue, signing audit and CycloneDX inventory for that candidate. [Apple distribution signing guide](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)

The current host has no Developer ID Application identity. Automated checks verified refusal before staging with the existing destination intact, the signing order on both native dependency layouts, and continued ad hoc packaging. Actual Developer ID signing, notarization and runtime acceptance remain due.

## Verify the stapled candidate

Keep the detached checksum catalogue from the signed candidate. After an authorized operator staples the app, verify it against that catalogue and write a fresh evidence directory. The verifier requires a Developer ID release and allows exactly one added file at `Contents/CodeResources`. It checks that the signed package contents still match, then includes the ticket in the final detached checksum, audit and software inventory.

```sh
THEMEGRADE_APP_BUNDLE=/path/to/stapled/ThemeGrade.app \
  tools/themegrade verify-stapled-release "$SIGNED_CATALOGUE" "$NEW_EVIDENCE_DIRECTORY"
```

The command records whether Apple ticket validation ran. Add `--validate-ticket` to invoke Apple's validator explicitly. That operation can contact Apple. For ZIP distribution, staple the app and then recreate the ZIP containing it. [Apple notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## Open owner decisions

**Project licence.** The owner has not chosen a licence. The public repository has no licence file, so all rights are reserved by default. The package manifest records the licence of each first-party component and the generated sample as `pending`. This record does not choose a licence.

**Component redistribution.** The tracking package manifest records ten components whose redistribution status is `pending`. The core package has the same records without OpenCV. Each needs an owner decision before public distribution.

| Component | Upstream owner | Declared licence | Open review |
|---|---|---|---|
| `themegrade` | ThemeGrade | Pending | Project owner release terms. |
| `analysis-host` | ThemeGrade | Pending | Project owner release terms. |
| `themegrade-worker` | ThemeGrade | Pending | Project owner release terms. |
| `tagged-srgb-sample` | ThemeGrade | Pending | Owner permission to redistribute the generated sample. |
| `sqlite` | SQLite project | Public domain dedication | Release verification of the pinned SQLite build. |
| `cpython` | Python Software Foundation / Astral | PSF-2.0 with additional component terms | Full runtime component terms. |
| `cpython-pip` | Python Packaging Authority | MIT | Bundled installer and vendored components. |
| `cpython-setuptools` | Python Packaging Authority | MIT | Bundled installer and vendored components. |
| `numpy` | NumPy developers | BSD-3-Clause with embedded library terms | Bundled OpenBLAS and compiler runtime terms. |
| `opencv-python-headless` | opencv-python maintainers / OpenCV team | MIT packaging and Apache-2.0 OpenCV with third-party terms | Bundled FFmpeg build, codec libraries and other wheel components. Tracking profile only. |

## Distribution acceptance sequence

1. Freeze the release build, capability manifest, dependencies and notices. Inventory each dynamic library and executable. Use the same Developer ID Application team for the shipping code. Sign nested code before its enclosing helper and app, with secure timestamps and Hardened Runtime where required. Apply only the reviewed entitlements. Rebuild any sealed inventory that covers nested bytes after those nested signatures are applied. [Apple distribution signing guide](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)
2. Verify the final candidate's signature and content inventory. Exercise the actual signed helper and inherited interpreter access limits and verify supported offline replay, media import and export. Confirm that bundled native extensions load under the shipping runtime and signing identity. Record exact hashes and outcomes.
3. Submit the Developer ID-signed archive to the Apple notary service with an authorized identity and review the returned log. Staple the ticket where applicable, validate it and regenerate the checksums for the artifact actually delivered. [Apple notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) · [Apple custom notarization workflow](https://developer.apple.com/documentation/Security/customizing-the-notarization-workflow)
4. Launch the delivered bundle on a clean supported Apple Silicon Mac, including the declared macOS 14 floor. Run the offline still and approved tracking workflows, restore and migrate the archived library, and verify rollback using the corresponding older build. Retain the package checksum, signed dependency manifest, entitlement evidence and the named-machine results.

This preparation used the existing local ad hoc bundle. Signing with a distribution identity, notarization, and install on a second Mac remain open.
