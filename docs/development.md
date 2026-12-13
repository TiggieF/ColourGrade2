# Developing ThemeGrade

Use the Apple Silicon Xcode toolchain and `uv`. Optional video fixture generation and independent file checks use FFmpeg and FFprobe.

```sh
tools/themegrade bootstrap
tools/themegrade contracts
tools/themegrade test-core
tools/themegrade test-worker
tools/themegrade test-native
tools/themegrade package
open dist/ThemeGrade.app
```

Bootstrap creates a local Python environment, resolves the locked dependencies and verifies the SQLite amalgamation. The development bundle places its Python and NumPy runtime inside the sandboxed `AnalysisHost.xpc` service. The app passes read-only handles for staged derivatives. The service owns Python's process and pipes. The bundle is locally ad-hoc signed. Production signing, notarization, and shipped-entitlement checks are separate release gates.

For synthetic end-to-end checks:

```sh
tools/themegrade smoke
tools/make-video-fixtures
tools/themegrade smoke-video "$PWD"/.build/video-fixtures/{cfr-h264.mp4,prores-hq.mov,portrait-vfr.mp4}
```

Run `tools/themegrade benchmark-video /path/to/tagged-sdr-clip.mp4` for three ProRes master exports. It retains the verified masters and timing, memory and thermal-state logs under `.build/benchmark-video.*`. Run `tools/themegrade benchmark-video-preview /path/to/tagged-sdr-clip.mp4` to measure warm draft updates and uncached seeks through the native viewer model.

Product stage and acceptance decisions live in [the specification](../themegrade-spec/00_START_HERE.md). Use [the handoff](../themegrade-spec/17_CODEX_HANDOFF.md) for the active checkpoint and [development evidence](development-evidence.md) for verified results.

## Toolchain notes

The full Xcode app is required to build ThemeGrade. The Command Line Tools alone cannot expand SwiftUI macros, so the app target fails to compile with them. Select Xcode with `sudo xcode-select -s /Applications/Xcode.app`. The Swift test suites and the Python worker tests run with either toolchain.

## Branches and local checkouts

`main` is the published branch. Day-to-day development happens on `p0-p4` in the `.worktrees/colourGrade-p0-p4` worktree, where the build environment and retained evidence live. Fast-forward `main` from `p0-p4` before pushing. Earlier lines of work are kept as `archive/*` tags.

## Publishing a release

1. Package with `tools/themegrade package` and confirm the bundle in `dist/ThemeGrade.app`.
2. Archive it with `ditto -c -k --keepParent dist/ThemeGrade.app ThemeGrade-macos-arm64.zip` and write the checksum with `shasum -a 256 ThemeGrade-macos-arm64.zip > ThemeGrade-macos-arm64.zip.sha256`.
3. Attach both files to a GitHub release. `install.sh` always downloads the assets of the latest release under these exact names.
