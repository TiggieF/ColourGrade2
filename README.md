# ThemeGrade

ThemeGrade is a native Apple Silicon Mac app for offline still and SDR video grading. The development build targets macOS 14 or later.

Open `dist/ThemeGrade.app` after packaging. Choose **Open Sample** to try the still workflow. Use **Import** for stills or videos and select clips in the project sidebar. Still grading, video grading and Settings share the same window. Choose **Help → ThemeGrade Guide** for grade, mask, bundle and export instructions in Settings. The project library saves immutable grade versions, their source bindings and explicitly approved theme evidence.

In Video Grading, **Fit** identifies when the viewer uses a proxy. Choose **100%** while paused to inspect the source at native pixel size. Playback switches back to Fit. Exposure and saturation update the preview as a draft. **Save Scoped Grade** commits the draft.

## Develop on macOS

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

Product stage and acceptance decisions live in [the specification](docs/spec/00_START_HERE.md). Use [the handoff](themegrade-spec/17_CODEX_HANDOFF.md) for the active checkpoint and [development evidence](docs/development-evidence.md) for verified results.


## Local macOS checkouts

The repository and the archived P2 build live in this folder. On the development Mac, the current P0–P4 integration checkout is under `.worktrees/colourGrade-p0-p4`. Run current build commands from that checkout. The handoff identifies the verified app bundle and any in-progress worktrees.
