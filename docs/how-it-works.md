# How ThemeGrade works, and how well

## Test results

How to read these:

- **They are our own tests** of the current source. Nobody outside has repeated them yet. Each one names the script or test that repeats it.
- **The photos were kept back from tuning.** They ship with macOS, its apps and Xcode, and they are finished pictures, not ungraded ones. The same 31 serve all the match tests.
- **The edits were made by scripts.** Many use ThemeGrade's own controls, so it could in principle undo them exactly. A photographer's edit in another app can be harder.
- **The likely range** is a 95% interval. It comes from drawing the photos again 2,000 times, because tests on one photo rise and fall together. With 16 or 31 photos, it can't promise much about kinds of photo that weren't there.
- **Distance** is the average CIEDE2000. About 1 is just visible.

### Same scene

**Match to Reference**, from a finished picture of the same scene. 31 photos, each with a known edit and saved four ways: whole, smaller, cropped and as a JPEG. Repeat with [same_scene.py](../tools/evaluation/same_scene.py), [N20](next-stage-plans.md#n20--the-right-match-by-itself).

| | Result | Likely range |
|---|---|---|
| Noticed | 98% of pairs | 95 to 100% |
| Distance from the right look | 0.45 typically, 1.8 at worst | 0.44 to 0.49 |
| The same with the sliders alone | 4.4 typically | 3.9 to 4.9 |

### Different scene

**Match to Reference** and **Copy the Mood**, from a photo of something else. 31 photos, each with ten references. Repeat with [match_scenes.py](../tools/evaluation/match_scenes.py), [N14](next-stage-plans.md#n14--match-the-look-not-the-scene), and [copy_mood.py](../tools/evaluation/copy_mood.py), [N29](improvement-plan-2026-12-17.md#n29--copy-the-mood).

| | Result | Likely range |
|---|---|---|
| A match ends up closer to the right look than the untouched photo | 83% of pairs | 77 to 88% |
| How much closer, overall | 21% | 18 to 25% |
| **Copy the Mood** brings the colours closer to the reference's | by 28% | 27 to 30% |
| It gets closer than **Match to Reference** | 88% of pairs | 83 to 93% |
| How far skin moves, compared with the rest of the photo | 37% as far, on only 7 photos of people | 31 to 43% |

### Make Clearer

16 sharp photos, softened by known amounts in 36 ways. Repeat with [clearer.py](../tools/evaluation/clearer.py), [N21](next-stage-plans.md#n21-results).

| | Result | Likely range |
|---|---|---|
| Closer to the sharp original | 98% of tests | 95 to 100% |
| The same with **Sharpness** alone, without **Texture** | 88% of tests | 82 to 94% |
| The same with ordinary sharpening | 83% of tests | 74 to 92% |
| Gain over ordinary sharpening | 2.6 times as much | |

### Other tools

| | Result | Tested on |
|---|---|---|
| A style on a photo that starts out differently | 33% closer than pasting the same edit on, likely 29 to 37% | [Animals and cities](next-stage-plans.md#n17-follow-up-dark-photos-and-horizons), kinds of photo it wasn't trained on |
| Finding the two halves of a before-and-after | Right in 98% | [400 made-up pairs](next-stage-plans.md#n17-follow-up-dark-photos-and-horizons) |
| Sky outline | 98.7% of pixels right on a typical photo, 89.4% on the hardest tenth | [38 skies](next-stage-plans.md#n18--grade-part-of-a-photo) |
| Following a mask through video | Agrees with OpenCV, the standard library for it, to a thousandth of a pixel | [Shifts, turns, zooms and a cut](next-stage-plans.md#n19--a-smaller-quicker-app) |

### Speed

On one MacBook Pro with an M2 Pro chip and 16 GB of memory, in a release build.

| | Result |
|---|---|
| **Match to Reference** | Within 0.8 seconds for a different scene and 2 seconds when it copies a whole look, 95% of the time |
| **Full Look Match** | The main calculation takes under 2 seconds, 95% of the time |
| **Make Clearer** | Under a second for 24 megapixels |
| Moving a slider on one area of a 12-megapixel photo | Redraws in 24 milliseconds |

## Where it still falls short

- A match from a different scene is careful, so it can look too subtle. One picture can't show whether its warmth came from the light or the edit, so **Match to Reference** mostly leaves warmth to you and says so. **Copy the Mood** brings the warmth over too.
- **Copy the Mood** copies light and colour, not objects. A blue night sky stays blue under a sunset reference. Skin is spared by its colour alone, so sand and wood change less too.
- A copied look changes colours, not places. If the finished picture has added fog, glow or darker edges, ThemeGrade copies its overall look and says so.
- The sky finder can mistake bright rock or sea for sky. Check the red tint before you grade.
- For faded, low-colour looks, it can guess the wrong half as the "before". It tells you when it isn't sure, and one click swaps them.
- Areas and **Make Clearer** work on photos, not on video yet.
- HDR video becomes normal video, because ThemeGrade doesn't export HDR. The camera formulas are checked against the makers' published numbers, but no clip straight from a Log camera has been tried yet.
- **Make Clearer** helps a photo that is slightly soft. It can't repair one that is badly out of focus or shaken, because that detail was never recorded.

The [stage plans](next-stage-plans.md) record every test, including the ones that missed their mark.

## Under the bonnet

- **Full Look Match is a convex optimisation problem.** It solves for a colour table of 17 × 17 × 17 points at once, under rules that keep tones in order and protected colours in place. The solver is written in Swift on Apple's Accelerate library. It came within 0.005% of an independent solver on ten test problems.
- **Noticing the same scene is geometry.** It finds matching corners in the two pictures and works out how one was cropped, scaled or tilted. Then it checks that the detail really lines up, and that the copied look doesn't turn the photo's own light and dark around.
- **Matching a different scene uses a small regression.** It was trained on photos with known edits, so it can tell a look from its scene. It's a short table of numbers, not a large neural network.
- **Copying a mood compares the pictures at each lightness.** It finds the typical colour and its spread in the shadows, midtones and highlights of both, and moves one toward the other in Oklab, a colour space built to match how we see.
- **Sharpening is measured, then solved.** Blurring a photo again weakens its sharp edges much more than its soft ones, and that shows how soft it was to begin with. A Wiener filter, the linear filter with the least average error for that much blur and grain, then undoes it.
- **Colour runs on the GPU with Metal.** A matching CPU version takes over when Metal isn't available.
- **Every grade is a recipe.** The app stores the steps and leaves your original alone, so a saved version can always be drawn again.

## Status

ThemeGrade is an early development build. More than 400 native tests and 70 analysis tests cover it, and [GitHub runs them](development.md#tests-and-checks) on a clean Mac after every push. These checks are still open: live Final Cut Pro round trips, a VoiceOver review by a person, real camera footage, and the cloud planner against the live service. The [release readiness audit](tg-071-release-readiness.md) has the full list.
