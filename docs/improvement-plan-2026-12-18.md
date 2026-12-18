# Improvement plan, 18 December 2026

**The request.** An outside review of `main` at `fdfc394` rated ThemeGrade 7.5 out of 10. Fix what it found, aim for 10 in every row, and plan only what can be done here, without notarisation, outside testers or new apps to install. Then go further than DaVinci Resolve where ThemeGrade can win: how quickly it is learned, and grading a whole shoot automatically, using optimisation and operational research ([N44](#n44--grade-a-few-and-the-rest-follow) to [N48](#n48--exports-planned-under-a-memory-limit)). Colour power is not chased: node trees, ACES and HDR mastering would cost the easy start that sets ThemeGrade apart.

**How the review was checked.** Every claim about the code was read in the source, and all four hold:

* **Even Out can move a cluster that has no chosen photo.** A photo counts as *reached* when it shares any match with another photo ([`EvenOut.swift`](../packages/ThemeGradeCore/Sources/EvenOut.swift), lines 134–135 and 150–151), not when a chain of matches leads to a photo you chose. Two clusters with no match between them get an offset that only the small ridge decides.
* **Even Out's trend line keeps every pair of photos.** The Theil–Sen line stores all n(n−1)/2 slopes (line 161): 12.5 million for 5,000 photos in one group.
* **Noise reduction estimates one noise level for the whole photo** and filters up to 49 neighbours a pixel on the processor ([`PhotoFinish.swift`](../packages/ThemeGradeCore/Sources/PhotoFinish.swift), lines 11–50). Fine texture raises the estimate.
* **Grain on a smaller export is a different pattern**, because its seed includes the width (line 188).

**What the review missed.** It read the code but didn't run the app. On the same day, a click-through of the running app found nine faults that 598 passing tests had not, from blank tiles to a sheet taller than the window. They are fixed on `click-through-fixes`. So every stage below ends with a click-through of the running app ([N43](#n43--every-stage-checked-in-the-running-app)), not only tests.

## Targets

The review's scores are its own opinion, so each row gets a test that can be measured instead. Every row is measured here, with no outside people or paid services.

**What 10 means for matching.** No method can recover an edit exactly from one unpaired finished photo, because warm light and a warm grade can look the same. A 10 for matching therefore means it never makes a photo worse on average, it makes most photos better on a sealed test, and it says when it can't tell.

| Row | Now | Target, and how it is measured | Stage |
|---|---:|---|---|
| Colour-matching effectiveness | 5.5 | Sealed test: improves ≥ 70% of photos at the default, never worse on average, ≤ 5% more than 10% worse, holds back when unsure. Hard test at full strength no worse than no edit | N38 |
| Benchmark credibility | 7.5 | New sealed photos and photographers, opened once; results by group with the worst tenth; every claim linked to a commit and a test | N38, N41 |
| Commercial competitiveness | 5 | Beats the published open methods (Reinhard, histogram matching, sliced optimal transport) on the same sealed test; LUTs match in ffmpeg and Final Cut Pro | N37, N38 |
| Professional usability | 7 | Each core task timed and counted in steps in the running app; no fault found in the N43 click-through; VoiceOver can do every core task | N43 |
| Production readiness | 5.5 | CI green on `main`; survives a full disk, two copies open and an unplugged drive; batch changes are all-or-nothing | N35, N39, N41 |
| Architecture | 8.5 | Even Out solved per connected part; one undo per action; no solver depends on an arbitrary offset | N34, N35 |
| Testing infrastructure | 9 | A regression test for every finding here, fault-injection tests, and the running-app check | all |
| Efficiency | 8.5 | 24 MP noise reduction < 1 s and < 600 MB; 1,000-tile scrolling at 60 frames a second; Even Out on 5,000 photos < 2 s | N34, N36, N40 |
| Mathematical sophistication | 9 | Each solver states what it minimises, whether it is convex, and checks its residuals | N34, N38 |
| Innovation | 8 | A match that separates light from look and says how sure it is; a shoot graded from a few photos | N38, N44 |
| Automation (new) | — | 3 graded photos bring the other 97 within ΔE 2 of a hand grade; a shoot's far end drifts 30% less | N44, N46 |
| Learning curve (new) | — | Every match and style shown as at most 5 sliders within ΔE 1; Four Choices needs fewer picks | N45, N47 |
| Technical ambition | 9 | Kept: no new editing features until N34–N40 pass | — |

## Stages

Each task has an ID. A task is done when its check passes and is recorded in **Results** under its stage.

### N34 · Even Out that is right on any graph

| ID | Task | Check |
|---|---|---|
| N34-T01 | Split the match graph into connected parts (union–find over edges with weight > 0). A part with a chosen photo is solved towards it. A part without one is left alone and named in the bar: "3 photos share nothing with the ones you chose". | Two separate clusters, one with no chosen photo: that cluster moves 0. |
| N34-T02 | Keep the convex fit inside each part: weighted Huber residuals plus a ridge of 10⁻³. Return each photo's leftover residual. | The objective never rises between iterations; residuals are reported. |
| N34-T03 | Check cycles: in each short cycle the gaps should add up to zero. Drop the edge that breaks the most cycles and refit. | One corrupted bridge edge moves no photo more than 0.05 stops. |
| N34-T04 | Bounded trend line: exact Theil–Sen up to 2,000 photos, then a seeded sample of 200,000 pairs. | Same slope within 1% of the exact line on 2,000 photos; flat memory at 5,000. |
| N34-T05 | Conjugate gradient on the graph Laplacian above 500 photos. Keep the graph between edits. | 5,000 photos in one group: < 2 s, < 200 MB. |
| N34-T06 | Rerun the N25 tests. | Results within 1% of the 18 December figures. |

### N35 · One undo for one action

| ID | Task | Check |
|---|---|---|
| N35-T01 | Apply to Selected, Adjust Together, Even Out, Use on Selected and Paste on many photos become one undo step, written in one database transaction. | Undo after a 50-photo batch restores all 50; Redo puts them back. |
| N35-T02 | If any photo fails, none change. | A failure injected at photo 30 leaves all 50 as they were. |
| N35-T03 | A crash mid-batch recovers to before or after, never a mix. | Process killed at three points; reopened library checked. |
| N35-T04 | History shows a batch as one entry naming the action and the count. | Seen in the click-through. |

### N36 · Noise and finishing done properly

| ID | Task | Check |
|---|---|---|
| N36-T01 | Estimate noise from flat patches: blocks of 16 pixels, keep the flattest tenth, fit σ² = a·level + b. The result is a noise map. | Within 15% on textured test patches with known noise; today's estimate is checked on the same patches first. |
| N36-T02 | Bilateral filter in Metal, in tiles of 1,024 pixels with an overlap, under a memory budget. The processor version stays only as the reference. | 24 MP: < 1 s and < 600 MB peak; Metal result within 1 level of the reference. |
| N36-T03 | One grain field in coordinates relative to the photo, the same at every size. | Grain at half size matches full size, scaled down, within 5%. |
| N36-T04 | Soft highlights on scene-linear brightness, keeping each pixel's hue. | Hue shift < 1 ΔE2000 on saturated highlights. |
| N36-T05 | Test on 20 free CC0 high-ISO photos as well as made-up noise. | Before and after shown; noise falls and edge sharpness drops < 5%. |

### N37 · LUTs checked in other apps

| ID | Task | Check |
|---|---|---|
| N37-T01 | ffmpeg (installed) reads each exported `.cube` with its own code, trilinear and tetrahedral, for 33 and 65 grids. 10,000 test colours: dark, near-grey, near the gamut edge and outside it. | Median < 1 ΔE2000, worst 1% < 3, against ThemeGrade's render. |
| N37-T02 | An independent `.cube` reader in Python gives a second opinion on the same colours. | Agrees with ffmpeg within 0.5 ΔE2000. |
| N37-T03 | Final Cut Pro (installed) applies the LUT to a clip of colour patches and exports it, driven through computer use. | Same limits as T01, patch by patch. |
| N37-T04 | Values outside 0–1: record what each app does. Clip, or warn in the export sheet, where they differ. | Written in the guide with the reason. |

### N38 · A match that knows when it can't tell

The largest stage. The first task decides how far the rest can go.

| ID | Task | Check |
|---|---|---|
| N38-T01 | **The ceiling.** On the hard test, fit each edit on its own photo with (a) sliders only, today 22% of the error removed; (b) plus an 8-point curve per channel; (c) plus six hue-band controls; (d) plus a smooth leftover 17³ LUT with monotone tone, solved as constrained least squares (convex). | A table of the share each level can remove. Only levels that add at least 10 points go into the app. |
| N38-T02 | **Light apart from look.** Estimate each photo's light from near-greys and bright surfaces. Compare like with like: sky with sky (existing sky finder), skin with skin (macOS person segmentation), near-greys with near-greys. Only the difference left after the light counts as the grade. | On the hard test, the region match beats today's on the same photos. |
| N38-T03 | **How sure it is.** A confidence for each control, from how much the regions agree. The default strength follows it; at low confidence: "This reference may differ in light, not look". | A curve of strength against the share made worse; the chosen point meets the targets. |
| N38-T04 | **A hint when it helps.** A second reference, a point marked as neutral, or a "this warmth is the light" switch. | Each measured on its own: how much the hint closes the gap. |
| N38-T05 | **Open baselines.** Reinhard (mean and spread in Lab), histogram matching per channel and sliced optimal transport, implemented in the evaluation tools. | Run on every test with the same photos. |
| N38-T06 | **A new sealed test.** 120 new CC0 photos by photographers in no earlier set. They are chosen, hashed and locked before T01 starts, and opened once at the end. Results by scene type and photographer, with the worst tenth. Compare no edit, today's ridge, Copy the Mood, the region match, the LUT levels and the baselines. Copy the Mood is reported only against its own goal, never as edit recovery. | The targets in the table above. Misses are published like passes. |

### N39 · Survives what real Macs do

| ID | Task | Check |
|---|---|---|
| N39-T01 | Full disk during save, import and export (a small disk image as the library). | No original lost, no half-written version, a clear message. |
| N39-T02 | Two copies of the app open one library. | The second is refused with a clear message. |
| N39-T03 | The drive holding originals or the library is unplugged mid-batch (a disk image detached). | The batch stops cleanly and resumes after reconnecting. |
| N39-T04 | Back Up Library, then restore into a clean home folder. | Every project, version and style comes back. |

### N40 · Overview at a thousand photos

| ID | Task | Check |
|---|---|---|
| N40-T01 | Measure real scrolling over 1,000 mixed items with signposts, worst frame included. | A number for today, before changing anything. |
| N40-T02 | Draw tiles in screen order and cancel tiles that scrolled away. | 60 frames a second at the 95th percentile; worst 30-tile update < 100 ms. |
| N40-T03 | The colour strip and the groups update without waiting for every tile. | No empty strip while the first screen of tiles draws. |

### N41 · Claims anyone can check

| ID | Task | Check |
|---|---|---|
| N41-T01 | Every number in the README and the guide links to the test that measured it and the commit. | A script lists any number without a link. |
| N41-T02 | CI runs the fast tests on every push and the whole check nightly. | Green on `main` before any release. |
| N41-T03 | Release notes name the commit they were built from and the checks it passed. | Checked before publishing. |

### N43 · Every stage checked in the running app

| ID | Task | Check |
|---|---|---|
| N43-T01 | At the end of each stage, package the app and click through every screen it touched, with free photos in a fresh test library. | Faults found are fixed before the stage counts as done. |
| N43-T02 | Time and count the steps for six core tasks: open photos, match a reference, grade 20 photos, even out a set, export, and undo a batch. | Recorded each stage; no task gets slower or longer. |
| N43-T03 | VoiceOver can do each of the six tasks. | Passed in the running app. |

### N44 · Grade a few, and the rest follow

Pick the few photos whose grades say the most about a shoot. You grade only those, and the rest follow through Even Out and the style.

| ID | Task | Check |
|---|---|---|
| N44-T01 | **Test shoots.** Find 20 shoots of 8 to 40 CC0 photos each on Wikimedia Commons, one photographer and event per shoot, with photographers in no other set. Each gets a hidden grade plus a small light drift per photo, so the right answer is known. | Chosen and hashed before T02. |
| N44-T02 | **Choose k photos.** Facility location on the shoot's match graph: cover every photo with a chosen one that is close in light and content. The score is submodular, so the greedy choice is within 63% of the best, and lazy evaluation skips candidates whose gain can't beat the current best. | Compared with picking evenly spaced photos and with picking at random. |
| N44-T03 | **Carry the grade.** The chosen photos get the hidden grade (as if graded by hand). The rest get it from their nearest chosen photo, adjusted by Even Out. | With 3 chosen out of 100: median ΔE2000 ≤ 2 to the hidden grade, worst tenth ≤ 4. |
| N44-T04 | **In the Overview.** **Suggest Photos to Grade** marks the k photos; **Carry to the Rest** applies the grade as one undo step (N35). Nothing is saved until Keep. | Click-through (N43). |

### N45 · The simplest recipe for any look

After a match, a learned style or a mix, show the fewest sliders that make the same look.

| ID | Task | Check |
|---|---|---|
| N45-T01 | **Fewest sliders.** Choose which of the 12 controls to use, and their values, to bring the look within ΔE 1 using as few as possible. Solved exactly by branch and bound: a set of controls is skipped when the least-squares error of every larger set containing it (a lower bound) can't beat the best found. | Same answer as trying all 4,096 sets, on 200 looks; under 200 ms. |
| N45-T02 | **Show it.** "This look is Warmth +12, Contrast +8, Saturation −5", with **Use These Sliders**, which replaces the LUT with plain sliders when they are within ΔE 1. | On the sealed test: the median look needs at most 5 sliders. |
| N45-T03 | **Say when it can't.** If no set within ΔE 1 uses 5 or fewer sliders, say how close the best 5 come. | Shown, never hidden. |

### N46 · Match a shoot along the cheapest paths

Matching every photo to one reference makes errors pile up on the photos least like it.

| ID | Task | Check |
|---|---|---|
| N46-T01 | Build a minimum spanning tree over the shoot's match costs (Kruskal). Carry the grade from the reference along the tree, so each step is between two photos that look alike. | On the N44 shoots: the worst tenth of photos is at least 30% closer than when each is matched straight to the reference. |
| N46-T02 | Cut edges whose cost is over a limit. A photo cut off is left as it is and named. | No cut photo is changed. |
| N46-T03 | Even Out then evens the whole shoot along the same tree. | Error doesn't grow with the number of steps from the reference. |

### N47 · Four Choices with fewer picks

Four Choices is already a Bayesian search (after Koyama, Sato and Goto's Sequential Gallery, 2020). A simulated person reaches ΔE 2.5 in a median of 6 picks. A pick from four tells at most 2 bits and four controls need about 12, so 6 is close to the limit. Fewer picks have to come from a better start or from more choice per pick.

| ID | Task | Check |
|---|---|---|
| N47-T01 | **Start from the matcher.** When a reference or style is open, its prediction and confidence (N38) become the starting guess, so fewer bits are needed. | Median picks to ΔE 2.5: 4 or fewer with a reference, unchanged without. |
| N47-T02 | **Choose the four by expected information.** Pick the four versions that split the remaining guesses most evenly, and drop guesses whose weight is negligible, then resample. | At least as good as today in every simulated trial. |
| N47-T03 | **Six choices when there is room.** A pick from six tells up to 2.6 bits. | Fewer picks than with four, and the sheet still fits a 1,280-point window. |
| N47-T04 | **Wrong picks.** A simulated person who picks wrongly 1 time in 10. | 9 of 10 trials still reach ΔE 2.5 within 10 picks. |

### N48 · Exports planned under a memory limit

| ID | Task | Check |
|---|---|---|
| N48-T01 | Measure today's export of 2,000 mixed photos, 12 to 48 megapixels: time and peak memory. | Numbers recorded first. |
| N48-T02 | Plan the jobs as bin packing: as many photos at once as fit a memory budget, largest first, so the slowest ones don't finish last (longest processing time first). | At least 20% faster at the same memory, or the same speed in less. |
| N48-T03 | Never run out of memory. | 2,000 photos with the budget set to 2 GB finish, and peak memory stays under it. |

## Order

1. **N34 and N35.** Correctness first, small, and nothing else depends on them.
2. **N37.** Both readers are already on this Mac.
3. **N36, N39 and N40.** They are independent of each other.
4. **N38.** Lock the sealed photos first, then T01 decides how far the rest can go.
5. **N45 and N48.** They need only N38's looks and the exporter.
6. **N44, N46 and N47.** They rest on a correct Even Out (N34) and an honest matcher (N38), or they would spread a wrong grade across a whole shoot.
7. **N41** before any release.
8. **N43** at the end of every stage.

No new editing features until N34–N40 pass; N44–N48 are about automation and explanation, not new editing tools. Video gets no new features in this plan; it keeps today's tests.
