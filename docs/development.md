# Developing ThemeGrade

## Build from source

You need Xcode on an Apple Silicon Mac and [`uv`](https://docs.astral.sh/uv/).

```bash
git clone https://github.com/TiggieF/ColourGrade2.git
cd ColourGrade2
tools/themegrade bootstrap
tools/themegrade package
open dist/ThemeGrade.app
```

## Tests and checks

One command runs every check. It takes about 20 minutes on an M2 Pro.

```sh
tools/themegrade bootstrap
tools/themegrade check
```

| Part | What it checks |
|---|---|
| `tools/themegrade check code` | Links in the documents, the data formats, the C++ engine, the analysis service and the evaluation tools |
| `tools/themegrade package`, `tools/themegrade smoke` | The app builds, and can import, grade, export and reopen a photo |
| `tools/themegrade check app` | Every Swift test, one at a time. It ends with a list of the skipped ones and why |

**GitHub runs the same checks** on a clean Mac after every push. See [the latest runs](https://github.com/TiggieF/ColourGrade2/actions/workflows/check.yml) and [the steps](../.github/workflows/check.yml).

**Some tests are skipped there.** A few need a photo, clip or Apple file that can't be shared here, and the speed tests need a known Mac. They say "skipped" with the reason, never "passed". FFmpeg makes the test clips. Without it, the tests that need them are skipped too.

Bootstrap creates a local Python environment, resolves the locked dependencies and verifies the SQLite amalgamation. The development bundle places its Python and NumPy runtime inside the sandboxed `AnalysisHost.xpc` service. The app passes read-only handles for staged derivatives. The service owns Python's process and pipes. The bundle is locally ad-hoc signed. Production signing, notarization, and shipped-entitlement checks are separate release gates.

For synthetic end-to-end checks:

```sh
tools/themegrade smoke
tools/make-video-fixtures
tools/themegrade smoke-video "$PWD"/.build/video-fixtures/{cfr-h264.mp4,prores-hq.mov,portrait-vfr.mp4}
```

Run `tools/themegrade benchmark-video /path/to/tagged-sdr-clip.mp4` for three ProRes master exports. It retains the verified masters and timing, memory and thermal-state logs under `.build/benchmark-video.*`. Run `tools/themegrade benchmark-video-preview /path/to/tagged-sdr-clip.mp4` to measure warm draft updates and uncached seeks through the native viewer model.

Product stage and acceptance decisions live in [the specification](../themegrade-spec/00_START_HERE.md). The [improvement plan](improvement-plan-2026-12-17.md) says what comes next. Records of finished work are in the [archive](archive/README.md).

## Toolchain notes

The full Xcode app is required to build ThemeGrade. The Command Line Tools alone cannot expand SwiftUI macros, so the app target fails to compile with them. Select Xcode with `sudo xcode-select -s /Applications/Xcode.app`. The Swift test suites and the Python worker tests run with either toolchain.

## Branches and local checkouts

`main` is the published branch. Current development is on `next-stages` in the primary checkout. Fast-forward `main` from it before pushing. Earlier lines of work are kept as `archive/*` tags. The `p0-p4` branch is kept, but its `.worktrees/colourGrade-p0-p4` worktree was removed on 13 December 2026. [Development evidence](archive/development-evidence.md) says where its records went.

## Development and public builds

Development builds keep the exact-package verification modes. `swift build`, `swift test` and `tools/themegrade package` define the `THEMEGRADE_VERIFICATION` compilation condition. `smoke`, `smoke-video`, the benchmarks and the scripts under `tools/` launch the packaged app in these modes.

Public builds set `THEMEGRADE_PUBLIC_BUILD=1`, so `Package.swift` omits the condition. `tools/themegrade package-public` and `package-release` do this. The app then contains no `--verify-*`, `--benchmark-*` or diagnostic modes, and ignores the `THEMEGRADE_VERIFY_*` and `THEMEGRADE_FCPXML_DTD` switches. A former flag, or any long option except `--probe-capabilities`, exits with status 64 instead of opening the window. The probe remains because packaging runs it to seal the bundled capability snapshot. The packager checks that the binary matches its profile. `BuildInfo.json` records `verificationModes`, and the tools refuse a public package. Run the exact-package checks on a development package built from the same commit.

## Publishing a release

1. Set the version and build number in both `Info.plist` files, and commit. Run the tests. If the Mac runs low on memory, some video tests fail because the app drops work on purpose; `xcrun swift test --no-parallel` avoids that.
2. Package with `tools/themegrade package-public` and confirm the bundle in `dist/public/ThemeGrade.app`.
3. Archive it with `ditto -c -k --keepParent dist/public/ThemeGrade.app ThemeGrade-macos-arm64.zip` and write the checksum with `shasum -a 256 ThemeGrade-macos-arm64.zip > ThemeGrade-macos-arm64.zip.sha256`.
4. Attach both files to a GitHub release. `install.sh` always downloads the assets of the latest release under these exact names.
