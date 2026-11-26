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

The command verifies the sealed app inventory, detached catalogue, strict recursive signature, helper and interpreter entitlements, manifest deployment target, and the arm64 load commands of the inventoried native code. It records signing metadata and component review status using the verified build identity.

For `8535b95`, the command passed and reproduced the same report bytes across two runs. The JSON SHA-256 is `f045be60adbf1b9c9bc223aa53571f4757cf71c3d8eb77fb008edf29c18b7c52`. All 103 inventoried native files declare macOS 11.0 or 14.0. The audited app, helper, and interpreter were ad hoc signed. The helper carried only the application sandbox entitlement. The interpreter carried sandbox and inheritance entitlements. Redistribution review is pending for ten component records. The deployment-target result covers load commands. Actual macOS 14 execution remains open.

## Distribution acceptance sequence

1. Freeze the release build, capability manifest, dependencies and notices. Inventory each dynamic library and executable. Use the same Developer ID Application team for the shipping code. Sign nested code before its enclosing helper and app, with secure timestamps and Hardened Runtime where required. Apply only the reviewed entitlements. Rebuild any sealed inventory that covers nested bytes after those nested signatures are applied. [Apple distribution signing guide](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)
2. Verify the final candidate's signature and content inventory. Exercise the actual signed helper and inherited interpreter access limits and verify supported offline replay, media import and export. Confirm that bundled native extensions load under the shipping runtime and signing identity. Record exact hashes and outcomes.
3. Submit the Developer ID-signed archive to the Apple notary service with an authorized identity and review the returned log. Staple the ticket where applicable, validate it and regenerate the checksums for the artifact actually delivered. [Apple notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) · [Apple custom notarization workflow](https://developer.apple.com/documentation/Security/customizing-the-notarization-workflow)
4. Launch the delivered bundle on a clean supported Apple Silicon Mac, including the declared macOS 14 floor. Run the offline still and approved tracking workflows, restore and migrate the archived library, and verify rollback using the corresponding older build. Retain the package checksum, signed dependency manifest, entitlement evidence and the named-machine results.

This preparation used the existing local ad hoc bundle. Signing with a distribution identity, notarization, and install on a second Mac remain open.
