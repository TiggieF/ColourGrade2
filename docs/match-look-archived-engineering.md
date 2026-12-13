# Match Look on archived real media

The clean development package from `d4658a2` completed all four source and reference pairings with both fitters. The source photo was the archived MODIS Blue Marble. The source video was the 66-frame Ingenuity excerpt from the previously recorded engineering run. Its stream-copy tags assume limited-range BT.709 because the archived original carries no declared matrix, transfer or primaries. The references were the archived Apollo Blue Marble photo and the synthetic portrait VFR clip. [Source provenance and earlier evidence](development-evidence.md#native-reviewed-tracking-on-the-archived-ingenuity-excerpt)

Independent FFprobe and macOS profile checks verified four 800 × 800, 16-bit PNGs with embedded sRGB and five 1280 × 720 ProRes exports with limited-range BT.709 tags. The video count includes the enhanced selected-shots result. All five retained 66 exact source-relative presentation intervals and had zero audio streams, consistent with the source. The pair preparation tool verified the original files, reference identities, recipes and exact exports for all four V1/V2 pairs. The local artifacts are `.build/evidence/match-look/living-content.WWrk4j/independent-native.json` and `.build/evidence/match-look/living-content.WWrk4j/native-pair-preparation/private-audit.json`.

## Known-exposure check

The offline comparison used two archived photos and frames 0, 22, 43 and 65 from the same Mars clip. It produced each paired reference by applying a known −0.50 EV change in linear light. A second condition replaced the upper quarter of the reference with unrelated bright colour. Both versions used the exposure facet alone. The engineering tolerance was 0.15 EV.

| Source and reference condition | Baseline matches within tolerance | Enhanced matches within tolerance |
|---|---:|---:|
| Photo, aligned exposure reference | 2 of 2 | 2 of 2 |
| Photo, unrelated bright band | 0 of 2 | 0 of 2 |
| Mars video frames, aligned exposure reference | 4 of 4 | 4 of 4 |
| Mars video frames, unrelated bright band | 0 of 4 | 4 of 4 |

On the aligned MODIS photo the baseline recovered −0.50 EV and the enhanced fitter chose −0.375 EV. With the bright band, both fitters chose the wrong magnitude or direction on the two photos. On all four perturbed Mars frames the baseline chose −0.125 EV and the enhanced fitter retained −0.50 EV. The video measurements come from one source group and one controlled perturbation. There were zero customer judgments. Perceptual preference, indoor and portrait performance, and generalisation to new creators remain unmeasured.

```sh
PYTHONPATH=services/analysis .build/venv/bin/python tools/evaluation/match_look_exposure.py \
  --photo ../../.build/acceptance/apollo17-blue-marble.jpg \
  --photo ../../.build/acceptance/modis-blue-marble-2002.jpg \
  --video .build/evidence/p3-real-motion-native.DrvEGM/ingenuity-assumed-bt709.mp4 \
  --out .build/match-look-exposure-new
```

The tool retains scoped derivative bytes and worker results with their digests. It uses FFmpeg to decode 160-pixel-wide proxies for the analytical comparison. The independent native export checks above use the packaged app's full-resolution output. Two fresh exposure runs produced identical reports, SHA-256 `7975c8ef059b11d81bbc452fb642a300eabe91e099a333ce1d564b886ccc40d8`. The first report is at `.build/evidence/match-look/living-content.WWrk4j/exposure-comparison-final/report.json`.

## When the source and reference share a region

The `--paired-regions` mode runs the same −0.50 EV test and adds the enhanced fitter with both selections set to the lower three quarters. The fixture determines this selection before fitting. It also adds three synthetic linear-RGB stills with interior, portrait and outdoor tonal distributions. Every route analyses the same inputs and selects the exposure facet alone.

| Input with an unrelated bright band in the reference | Whole-image baseline within 0.15 EV | Whole-image enhanced within 0.15 EV | Paired regions within 0.15 EV |
|---|---:|---:|---:|
| Two archived photos | 0 of 2 | 0 of 2 | 2 of 2 |
| Three synthetic stills | 0 of 3 | 1 of 3 | 3 of 3 |
| Four frames from one Mars clip | 0 of 4 | 4 of 4 | 4 of 4 |

All nine paired fits produced identical exposure and clipping measurements with and without the outside bright band. The second archived still retained a 0.125 EV error. The checks verified the exact region identity returned by the worker and exact preservation of unselected operations. This measures known corresponding content on proxies and analytical stills. Customer quality on real portraits, interiors and outdoor captures remains unmeasured.

Run the command above with `--paired-regions` and a fresh output path. Two runs with FFmpeg 9.0.2 gave byte-identical reports with SHA-256 `1f2e10d35637cb42bd3ebeebf9756228fb661a968188374285d7fe70a2180a9e`. The report is at `.build/evidence/match-look/paired-exposure.ZCdkud/first/report.json`.

On 12 December 2026 the same check on the modified `f66f16a` tree reproduced all nine measurements and worker result digests. Only the recorded worker commit changed. The new report is at `.build/evidence/match-look/plan-check.r2cIRw/run/report.json` with SHA-256 `971b2ce324113acb6f5e4e11ec82ba57aacba50232d48d92a98a4d983efcf2f3`. This check covers exposure on individual samples. It does not test continuous video correction or customer preference.
