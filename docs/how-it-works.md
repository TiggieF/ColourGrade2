# How ThemeGrade works, and how well

## Test results

These are our own tests of the current source, on photos kept back from tuning. Speeds are from a MacBook Pro with an M2 Pro chip.

| | Result |
|---|---|
| Match from a finished picture of the **same** scene | Noticed in 98% of pairs. The result is typically 0.45 from the right look, where the sliders alone get to 4.4 (average CIEDE2000; about 1 is just visible) |
| Match from a photo of a **different** scene | 21% closer to the right look than leaving the photo alone, and better in 83% of pairs |
| **Copy the Mood** from a photo of a different scene | Colours end up 28% closer to the reference's, and closer than **Match to Reference** gets in 88% of pairs. Skin moves just over a third as much as the rest of a photo |
| A style on a photo that starts out differently | 33% closer than pasting the same edit on |
| Following a mask through video | Agrees with OpenCV, the standard library for it, to a thousandth of a pixel |
| Finding the two halves of a before-and-after | Right in 98% of our test pictures |
| **Make Clearer** on a softened photo | Closer to the sharp original in 98% of 576 tests, with 2.6 times the gain of ordinary sharpening |
| Sky outline | 98.7% of pixels right on a typical photo, 89.4% on the hardest tenth |
| Speed of **Match to Reference** | Within 0.8 seconds for a different scene and 2 seconds when it copies a whole look, 95% of the time |
| Speed of **Full Look Match** | The main calculation takes under 2 seconds, 95% of the time |
| Speed of **Make Clearer** | Under a second for 24 megapixels |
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

ThemeGrade is an early development build. More than 400 native tests and 70 analysis tests cover it. These checks are still open: live Final Cut Pro round trips, a VoiceOver review by a person, real camera footage, and the cloud planner against the live service. The [release readiness audit](tg-071-release-readiness.md) has the full list.
