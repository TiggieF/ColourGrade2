# Matching and steadying colour: research notes

15 December 2026. Background for stages [N14–N16](../next-stage-plans.md#n14--match-the-look-not-the-scene). It covers what recent papers show, what the app does today, and what three quick checks on this Mac found.

## What changed our minds

1. **The main problem is telling the look from the scene, not the optimiser.** Given a reference of a different scene, today's match ended up about as far from the true look as leaving the photo alone. A better optimiser on the same objective did no better.
2. **Plain optimal transport is a bad default for matching.** It copies the reference's colours, including the ones that belong to its subject. In our check it was worse than no edit in 23 of 24 cases.
3. **Constraints on a lookup table are worth having for protection and for keeping tones in order, not for accuracy.** Today's table solver is already close to converged.
4. **Steadying video light as one problem over the whole shot looks clearly better than today's filter,** at least on made-up signals. The recent video papers we read don't address light that changes within a shot.

The first suggestion in chat was transport plus a constrained table, as the biggest accuracy gain. These results don't support that, so the plan is reordered.

## What the app does today

| Part | Method | Where |
|---|---|---|
| Match | Moves up to ten slider values one at a time on grids of 5, 9 and 17 points to bring tone, palette and saturation statistics closer. The result is ordinary slider values. | `services/analysis/themegrade_worker/reference.py`, [spec 05 §7](../../themegrade-spec/05_COLOR_ENGINE.md) |
| Calibrate Look, same scene | Fits a 33³ table to matching pixels: robust least squares, smoothness and a pull towards no change, in 16 passes. | `packages/ThemeGradeCore/Sources/CalibratedLUT.swift` |
| Calibrate Look, other scenes | Matches tone ranks and the typical colour of each tone band, with limits on slope and shift. | `packages/ThemeGradeCore/Sources/TonalPaletteLUT.swift` |
| Protected areas | Restored after the match by area. The match itself doesn't know about them. | [spec 06 §7](../../themegrade-spec/06_VIDEO_AND_MASKS.md) |
| Video light | A 125 ms weighted average of a metered patch, with limits on size and speed, saved as a held key on each frame that changes. | `apps/macos/ThemeGrade/Sources/AdaptiveLighting.swift` |

## Checks on this Mac

These were scratch scripts, not product code. Photo checks used the two sample photos in the repository at 64 × 64, with the worker's real renderer and Match Look objective. **Both samples are pictures of Earth from space, so these results are a warning sign, not a measurement of how the app does on ordinary photos.** N14 starts by building a proper test.

### Matching

Random looks were applied to a reference. The right answer is the same look applied to the photo. Numbers are mean CIEDE2000 to that answer; lower is better. Each row is the median of 24 looks, 12 in each direction.

| Reference | No edit | Today | All sliders together | Plain transport (MKL) |
|---|---|---|---|---|
| Same photo | 5.43 | 2.34 | **1.83** | 2.07 |
| The other photo | **5.43** | 5.49 | 5.63 | 9.54 |

* With the other photo, today's match beat no edit in 10 of 24 cases, all sliders together in 8, and plain transport in 1.
* Moving all sliders together did find better scores than today's search: 22% lower on the sample pair.

A second run of 40 looks in each direction looked for the cause:

| Photo ← reference | No edit | Today at 50% | Today at 100% | Today, minus the move it makes with no look applied |
|---|---|---|---|---|
| Sample photo ← reference | 6.09 | 4.62 | 6.06 | **3.22** |
| Reference ← sample photo | 4.86 | 3.96 | 4.26 | **3.52** |

* **With no look applied to either photo, the match still moved several sliders by half their range or more,** adding 6.9 and 4.0 CIEDE2000. It reads the scene as a grade.
* Taking that false move away beat no edit in 39 of 40 and 32 of 40 cases. In real use nobody knows the reference's ungraded version, so the app would have to estimate it. Whether it can is the question N14 answers.

### Lookup tables

A known look plus noise and 5% wrong pairs, fitted from 45,000 pixels of the sample photo.

| Check | Result |
|---|---|
| Is 16 passes enough? | Nearly: 0.446 held-out CIEDE2000 against 0.434 after 400 passes. |
| Does the table reverse tones? | Yes, with a strong look: 1,009 of 104,544 neighbouring steps get darker where the input gets brighter. With order constraints: none. |
| Can protection go inside the fit? | Yes: protected colours moved 0.51 instead of 22.74. The rest of the match went from 0.15 to 1.79, which is the price of protecting them. |
| Are the shadow prices right? | Multipliers of 635, 304 and 286 for red, green and blue, against 632, 313 and 266 measured by nudging the limit. |
| Is it fast enough? | **Not yet.** The simple dense solver took 41 s for a 17³ table. |

### Steadying video light

Ten-second shots at 24 fps with four kinds of light change, at three noise levels, ten random seeds each. The two weights were chosen on two other seeds of the same four shapes, so the gain may be a little flattering.

| Noise | Error, today → whole-shot (EV) | Wobble, today → whole-shot (EV/s) | Slope changes, today → whole-shot |
|---|---|---|---|
| 0.01 EV | 0.0049–0.0053 → 0.0008–0.0051 | 0.052–0.059 → 0.000–0.015 | 224–225 → 0–9 |
| 0.03 EV | 0.0147–0.0149 → 0.0037–0.0083 | 0.156–0.158 → 0.003–0.022 | 231–233 → 1–10 |
| 0.06 EV | 0.0290–0.0294 → 0.0095–0.0147 | 0.302–0.312 → 0.012–0.040 | 225–234 → 10–16 |

The ranges run across the four kinds of light change. The hardest is a passing cloud. The test solver stopped at its iteration limit and took 1.5 s a shot, so the real one needs a banded solve.

## What the papers show

### Telling the look from the scene

* **[RefGrade](https://github.com/Sherneys/RefGrade)** (student project, December 2026, MIT) scores no edit beside every method, which most papers don't. Optimising sliders on a colour histogram was worse than no edit when the scene differed: 14.28 against 8.44 CIEDE2000. A small network trained on known looks applied to other photos reached 6.43. On real expert edits, nothing beat no edit (13.12).
* **[PREEN](https://arxiv.org/html/2610.36896)** (October 2026) predicts 29 editor settings from a photo and a reference. On the PST50 benchmark it reports ΔE 9.07, against 12.32 for no edit and 9.63 for SA-LUT. It keeps settings at zero when they have little effect.
* **[SlideIt](https://arxiv.org/html/2612.09990)** (December 2026) predicts 40 settings and favours few, small changes with an L1 penalty, because different settings can give the same picture. Its strength control simply scales the settings, as ours does.
* **[StatLUT](https://arxiv.org/html/2607.08227v1)** (July 2026) uses colour statistics alone, close to our approach, but learns the mapping from 10,000 looks. It still struggles with very different scenes, warns that skin can shift, and recommends skin protection.

### Transport

* **[Regularized Discrete Optimal Transport](https://arxiv.org/abs/1307.5551)** (2013) explains the artefacts: an exact transport map is irregular and amplifies noise. Letting colours go partly unmatched and penalising roughness fixes both. With the quadratic penalty it's a quadratic program. They worked with about 400 colour clusters.
* **[ModFlows](https://arxiv.org/abs/2503.19062)** (AAAI 2025) found the closed-form linear transport (MKL) still a strong baseline when scored on matching the reference's colours. That score rewards copying the scene, which is why it looks better there than in our check. The authors say their method has no control over individual objects.
* **[ColorFM](https://arxiv.org/html/2607.07119)** (July 2026) pairs colours by what they belong to (sky with sky, and so on) and falls back to the whole picture for the rest. Plain mini-batch transport distorted colours in their tests.

### Constrained tables

* **[Lattice Regression](https://proceedings.neurips.cc/paper_files/paper/2009/file/4b0250793549726d5c1ea3906726ebfe-Paper.pdf)** (NeurIPS 2009) is the basis for our table fit: data error, smoothness between neighbours and a pull towards a simple function, with one closed-form answer. It handled about 10,000 nodes and ran out of memory near 100,000, which is why N15 solves at 17³ (4,913) and not 33³ (35,937).
* **[Monotonic Calibrated Interpolated Look-Up Tables](https://jmlr.org/papers/v17/15-243.html)** (JMLR 2016) proves that order between neighbouring nodes is both necessary and enough for the whole interpolated table to keep order, and that the problem stays convex.
* **[Deep Analog](https://arxiv.org/html/2608.14702)** (August 2026) predicts a 17³ table and upsamples it to 33³. It also warns that too much smoothing pulls the result back to no change.
* **[SA-LUT](https://arxiv.org/html/2506.13465v1)** (ICCV 2025), StatLUT, Deep Analog and **[LoopLUT](https://arxiv.org/html/2609.33593)** (September 2026) all add penalties against tone reversal. We found no test of how much those penalties help.
* **[C2LUT](https://arxiv.org/html/2607.11681)** (July 2026) uses smoothness only, for camera colour.

### Steady video

* **[L1 Optimal Camera Paths](https://research.google/pubs/auto-directed-video-stabilization-with-robust-l1-optimal-camera-paths/)** (CVPR 2011) is the model for N16. Penalising absolute changes gives paths that are exactly still or exactly straight; penalising squares leaves small constant drift. We found no paper applying it to colour.
* **[Scalable Color Modernization](https://arxiv.org/html/2610.26391)** (October 2026) and **[Video Color Grading via LUT Generation](https://arxiv.org/html/2508.00548)** (ICCV 2025) keep video steady by using one fixed map per shot or per video. Neither text we read covers light that changes within a shot. The first also measures consistency between shots, which is worth borrowing later.

### Measuring

CIEDE2000 is built for small differences and is less reliable for large ones; [HyAB](https://colour.readthedocs.io/en/master/generated/colour.difference.delta_E_HyAB.html) is meant for differences of about 10 or more. The stages report CIEDE2000, and keep ΔE76 beside it so results compare with earlier evidence.

## Ideas not planned yet

| Idea | Why it waits |
|---|---|
| Type a look in words | Needs a model download of several gigabytes and licence checks. N14's test set would be needed to judge it anyway. |
| Learn your taste from Keep and Discard | Worth doing once matches are right more often; otherwise it learns from poor options. |
| Consistent look across a set of photos | Builds on whichever match wins N14. |
| A small neural match | Only if N14's simple estimate helps but leaves clear room to improve. |

## Benchmarks and licences

* **PST50**, from SA-LUT, has 50 pairs with professional ground truth. StatLUT says it is CC BY 4.0; the SA-LUT paper doesn't state a licence. It has not been downloaded. Check the repository's own licence first.
* **MIT-Adobe FiveK** is used by RefGrade, which says to read its licence files first. Not downloaded.
* **[OSQP](https://github.com/osqp/osqp)**, a solver for this kind of constrained problem, is Apache 2.0 and returns the multipliers. N15 uses it only to check our own solver, and only if approved.

## How far each source was read

* **Key passages checked in the paper's own text:** Lattice Regression, Monotonic Look-Up Tables, L1 Optimal Camera Paths, Regularized Discrete Optimal Transport.
* **Read in full through a reading tool:** ColorFM, ModFlows, StatLUT, SA-LUT, the RefGrade page.
* **Read in part, with the rest summarised by the tool:** PREEN, SlideIt, LoopLUT, C2LUT, Deep Analog, Scalable Color Modernization, Video Color Grading via LUT Generation.
* **Could not be opened:** Bonneel et al., *Example-Based Video Color Grading* (2013), and Rabin et al., *Adaptive Color Transfer With Relaxed Optimal Transport* (2014). Nothing here relies on them.

Most of the 2026 papers are preprints that haven't been peer reviewed, and they use different test sets and scores, so their numbers can't be compared with each other or with ours.
