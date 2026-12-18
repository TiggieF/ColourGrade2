# Improvement plan, 17 December 2026

**The request.** Check how the whole app can improve: flow, navigation, memory, reliability and consistency. Work on many photos and videos at once and see them all zoomed out. Get a LUT out. Add new ideas. Make everything deletable, and make the app lighter without losing detail.

**Status.** [N28](#n28--original-colour-first) is built and in validation, with findings 1 and 8 below fixed. [N29](#n29--copy-the-mood) was added and built the same day. The parts of [N30](#n30--ready-for-strangers) that need no decision are built too. Nothing else here is built yet. An [outside review](#what-the-outside-review-changed) then changed the order, and added N30 to N33.

**More ideas.** [What professionals would want next](archive/pro-ideas-2026-12-17.md) looks at the app as a colourist, producer, photographer and vlogger, and has research prompts to paste.

**How it was checked.** Every screen's code was read. A temporary test then ran the real app code, built for release, on an M2 Pro with a throwaway library. It was deleted afterwards. The photos came with macOS and aren't in the repository. Nobody clicked through the app for this check.

## What is good already

* Forty linked 12-megapixel JPEGs add only 5 MB to the library.
* A slider change saves in 0.05 s, and copying a grade to 39 photos takes 0.4 s.
* One bad photo doesn't stop a batch, and unsaved edits survive a crash.

## What is wrong

Most serious first.

| # | Finding | Measured | Fixed in |
|---|---|---|---|
| 1 | **A photo can go missing during import.** If you click another photo while several import, the app still says they all arrived. | "Imported 6 of 6 photos", no error, 5 in the project. | N22 |
| 2 | **Most ordinary grades can't be saved as a LUT.** The file is refused if any one of about 11,000 test colours is slightly off. | Saved: 23 of 40 gentle grades, 15 of 40 normal ones, 0 of 20 with more saturation. | N22 |
| 3 | **Photos from a phone fill the disk for good.** Each becomes a large 16-bit copy. The app refuses to delete it, even after the project is removed. | 8 photos, 9 MB in total, added 275 MB. A thousand would need about 34 GB. | N23 |
| 4 | **Most things can't be deleted.** See [Everything deletable](#n23--everything-deletable). | Removing a project of 40 photos freed 0 MB. | N23 |
| 5 | **Opening a photo is slow, even one you just left.** The app reads every pixel, then shrinks the photo itself. | 0.7 to 0.8 s each time. macOS makes the same small version from the file in 0.03 s. | N22 |
| 6 | **You can't see results together.** The sidebar shows small pictures of the originals, never the grades. | – | N24 |
| 7 | **Photos and videos behave differently.** Videos import one at a time, can't join a batch, and have no styles, areas, Clarity, copied grades or LUT file. Photo sliders save when you let go; video needs **Save Adjustment**. | – | N26 |
| 8 | **Quitting doesn't warn you** while an import, a batch or an export is running. | – | N22 |
| 9 | **Big projects get slower.** Every import and every save reads the whole project again. | Saving a slider: 0.01 s with 11 photos, 0.11 s with 600. | N24 |
| 10 | **No backup button.** The code can back up the library, but no screen offers it. Moved originals must be found one at a time. | – | N23 |

## Stages

| Stage | Outcome | Depends on |
|---|---|---|
| [N22](#n22--fix-what-is-broken) | No photo goes missing, nearly every grade gives a LUT, and photos open at once. | – |
| [N23](#n23--everything-deletable) | Anything you add can be removed, undone and truly freed. | – |
| [N24](#n24--overview) | All photos and videos, with their grades, on one screen. | N22, N23 |
| [N25](#n25--even-out) | The app finds the odd ones out and evens out a set. | N24 |
| [N26](#n26--one-app-for-photos-and-videos) | The same tools and habits for both, and work goes on in the background. | N24 |
| [N27](#n27--ideas-worth-trying) | New ideas, each tried small before it is built. | N24 |
| [N28](#n28--original-colour-first) | Almost any phone or camera clip opens, with its original colours restored before you grade. | – |
| [N29](#n29--copy-the-mood) | A bold look, such as gold or teal, carries over to photos of other places. | – |
| [N30](#n30--ready-for-strangers) | Someone who has never met us can check, trust and install the app. | – |
| [N31](#n31--a-better-match-for-different-scenes) | A match from another scene is stronger, and offers choices when the reference can be read in more than one way. | N30 |
| [N32](#n32--ask-real-people) | Dropped. People who didn't build the app judge its results, blind. | N31 |
| [N33](#n33--finishing) | Scopes, crop, sizes for posting, noise and film finish. | N22, N24 |

### N22 · Fix what is broken

**Scope.**

1. **Import.** Opening another photo no longer stops an import. The count comes from what is really in the project, and any photo that failed is named.
2. **LUT files.** **Export LUT** nearly always works and says how close the file is, in words: "Looks the same", "Very close" or "Strong colours differ a little". The numbers are under technical details.
3. **LUT from anything.** From a photo, a video, a saved style, or a before-and-after picture. The result is one .cube file with the name you choose, not a folder.
4. **Colours only.** If the grade has areas, protection or Clarity, the app says what a LUT can't carry and offers the colours alone. Today the menu item is only grey.
5. **Fast opening.** Read a screen-sized version straight from the file, and get the photos on either side ready. Read every pixel only for 100% zoom, full-size work and export.
6. **Quitting.** Ask first if something is running: wait, or stop and quit.

**Why the LUTs fail, and the better table.** The errors sit where colours clip, mostly with more saturation. Two changes were tried outside the app, on a copy of its exposure, contrast and saturation maths:

* Keep each value as it was before clipping, and let the other app clip it.
* Choose the table's numbers by least squares over two million colours, with a one-sided penalty where the right answer is clipped. That keeps the problem convex.

| Grade, 65-point table | Average error of 255: now | Better table | 99% of colours under: now | Better table |
|---|---|---|---|---|
| Saturation +20% | 0.132 | 0.028 | 2.30 | 0.53 |
| Saturation +40% | 0.186 | 0.048 | 3.36 | 0.97 |
| Exposure, contrast and saturation, mild | 0.118 | 0.023 | 1.97 | 0.44 |
| The same three, strong | 0.258 | 0.093 | 5.06 | 1.95 |

The single worst colour is still 5 to 15 levels off, so the old rule would refuse these files too. The rule has to change as well: judge by what can be seen, and say how close it is. On 16 real photos, even today's refused tables are within about 4 levels for 99.9% of pixels.

**A risk, checked.** Some apps may cut off table values below 0 or above 1. Cutting them off in this table gives about what today's kind of table gives, so the worst case is today's result. ThemeGrade's own LUT reader used to refuse such values and now reads them.

| ID | Claim | Pass mark |
|---|---|---|
| N22-T01 | No photo goes missing. | Import 50 while opening others, undoing and switching project: 50 arrive, or each missing one is named. Repeated 20 times. |
| N22-T02 | Ordinary grades give a LUT. | All 40 gentle, 40 normal and 20 saturation test grades are saved. |
| N22-T03 | The wording is true. | "Looks the same" only when 99.9% of pixels in the held-out photos differ by at most 2 levels of 255. |
| N22-T04 | LUTs come from all four places. | Each is read back by the app and gives the grade it came from, within the stated closeness. |
| N22-T05 | Photos open quickly. | 12 megapixels in under 0.15 s, the next photo in under 0.05 s. Exports don't change by a single bit. |
| N22-T06 | Less memory is held. | With one 12-megapixel photo open at Fit after importing 40: at most 300 MB (496 MB now). |

**Results, 17 December 2026.** Built. Measured on an M2 Pro with macOS 27.

| ID | Result |
|---|---|
| N22-T01 | Pass. 20 of 20 rounds: all 50 photos arrived while others were opened, undone and redone. Opening another project still stops an import, and the app now names every photo that wasn't added. |
| N22-T02 | Pass. All 100 test grades are saved. It was 38. |
| N22-T03 | Pass on 31 held-out photos. "Looks the same" was given to 69 grades, and the worst photo was 1.82 levels off. "Very close" was given to 27, the worst 3.87. "Strong colours differ a little" was given to 4, the worst 5.21. |
| N22-T04 | Pass. A photo, a video, a style and a before-and-after picture each give a file that reads back as its own colours. |
| N22-T05 | Pass. A 12-megapixel JPEG opens in 0.09 s, and the next photo in 0.03 s. Exports still read every pixel the old way. |
| N22-T06 | Pass. 137 MB with 40 photos imported and one open. Importing them took 2.9 s. |

**What the first wording got wrong.** It looked at evenly spread colours and called every file "the same", while real photos were up to 6 levels off. The errors were in the darkest greys, which even colours hardly reach and photos are full of. The rule now checks those as well. It was chosen on 57 other photos, then run once on the held-out ones. Repeat it with `tools/evaluation/lut_files.py --held-out`.

**Not checked:** the file inside DaVinci Resolve or Final Cut Pro.

### N23 · Everything deletable

**The rule.** Anything you can add, you can remove. Removing is one click, can be undone, and goes to **Recently Deleted** for 30 days. **Empty Now** frees the space at once and says how much. ThemeGrade never deletes your original files.

| Thing | Today | Planned |
|---|---|---|
| Photo or video in a project | Can't be removed | Remove, with Undo |
| Version in History, and previews you tried and didn't keep | Can't be removed | Delete one, or **Keep Only the Current Version** |
| Project, style | Hidden; frees nothing | Deleted for good when emptied |
| Theme, and examples taught to it | Archived or withdrawn; stay on disk | Deleted for good when emptied |
| Copies of phone photos | Stay for good | Not made any more; old ones can be removed |
| Records of finished exports | Stay for good | Cleared with the photo, or all at once |
| References, areas, protection, masks, LUT, Clarity | Can be removed | As now |
| Saved previews | Video only | One button, and a size limit |

**Scope.**

1. **Recently Deleted**, with **Restore** and **Empty Now**. It needs a library update (schema 5), which first makes a backup, as earlier updates did.
2. **Clean-up.** Remove every stored file that nothing uses any more. The [data model](../themegrade-spec/09_DATA_MODEL_AND_STORAGE.md) already describes this; it was never built. Anything still used by another photo, style or theme stays.
3. **Phone photos.** Keep the original, as with JPEGs, and convert it when it is opened. A checksum of the converted pixels is stored, so if a macOS update ever converts it differently, the app notices and says so. Existing copies can be replaced after the app has checked that the new conversion gives the same pixels.
4. **Storage in Settings.** What takes space, by project, with a button beside each.
5. **Backup.** **Back Up Library…**, and an automatic copy each week that keeps the last three.
6. **Find Originals.** Choose one folder and the app finds every moved file in it.
7. **Space.** Check for free space before a large import or export, not halfway through.

| ID | Claim | Pass mark |
|---|---|---|
| N23-T01 | Everything in the table can be removed, undone and restored. | One test per row, also after quitting and reopening. |
| N23-T02 | Emptying frees the space. | Add 40 photos, grade, remove and empty: the library is within 1 MB of its first size. |
| N23-T03 | Nothing in use is lost. | 1,000 random sequences of add, grade, share, remove, restore and empty: every remaining grade still renders the same bytes. |
| N23-T04 | A crash while emptying is safe. | Stop it at each step: the library opens, and nothing is missing. |
| N23-T05 | Phone photos are light and lose nothing. | At most 1 MB of library per photo. Exports match today's bit for bit. |
| N23-T06 | Originals are never touched. | Their checksums and dates are the same after every test. |

**Results, 18 December 2026.** Built. Measured on an M2 Pro with macOS 27.

| ID | Result |
|---|---|
| N23-T01 | Pass. Each row has its own test, also after reopening the library, and 11 more go through the window: remove, Undo, Recently Deleted, emptying, backups and restore. |
| N23-T02 | Pass. Empty: 664,705 bytes. With 40 graded photos: 9,490,354. Removed and emptied: 570,913, smaller than at the start. |
| N23-T03 | Pass. 1,000 random sequences: every remaining grade still renders the same bytes. |
| N23-T04 | Pass. Stopped after each step of emptying, the library opens and nothing in use is missing. |
| N23-T05 | Pass. A phone photo adds 126 KB to the library; its old copy was 7.7 MB. The same grade exports the same file, bit for bit, from the original as from the old copy. |
| N23-T06 | Pass. The originals' checksums and dates are compared before and after the tests. |

**What changes for you.** Nothing asks before removing, because Undo and Recently Deleted put it back. Only emptying asks. A weekly backup is on by default, beside the library, and keeps the last three. Restoring one takes effect the next time ThemeGrade opens, and the library it replaced stays in the list.

**Not done:** the old "delete the copy of a removed project" code is still in the library package, though no screen uses it any more.

### N24 · Overview

**The idea.** One place with three distances, like stepping back from a wall of prints:

* **Far.** Every photo and video in the project as a tile, each with its grade.
* **Middle.** Two to four tiles, large, with the same zoom and position.
* **Near.** One photo, as now.

Pinch, ⌘-scroll or press **G** to move between them. Double-click a tile to open it. It isn't a new tab or window, so there is nothing else to learn, and the panel on the right stays where it is.

**What makes it useful, not just pretty.**

* **Tiles show the grade.** Hold **\\** to see all the originals.
* **A video is a strip**, with one frame from each shot. A shot that doesn't fit stands out without playing the clip.
* **A colour strip along the top** has one bar for each item, in its average colour. A warm bar in a cool row is visible at once, even with hundreds of photos. Click a bar to go there.
* **Groups follow the scene and the light**, not file names. They can be switched off or changed by hand.
* **Work on many at once.** Select tiles, and every tool on the right acts on all of them, with the tiles changing as you drag. A look, style or match stays a preview until **Keep**. One **Undo** takes the whole step back.
* **Small marks** show what is not graded, has unsaved changes, has lost its original or doesn't fit the set. Filter by any of them.
* **Export** what is selected, or the sheet itself as one picture.

[DaVinci Resolve's Lightbox](https://documents.blackmagicdesign.com/UserManuals/DaVinci-Resolve-16-color-correction.pdf) shows graded clips together, and [Lightroom Classic](https://helpx.adobe.com/lightroom-classic/help/browse-compare-photos.html) compares up to 100 photos in Survey view. The colour strip, shots inside a tile and the odd-one-out marks are this plan's additions.

**It is affordable.** One graded tile takes 0.05 s from the original file on one core. So 100 photos take about 5 s the first time, or about 1 s using several cores, and then come from a store of small pictures. That store has a size limit and can be emptied at any time.

**Changing one photo must not reload the project** (finding 9). Only what changed is read again.

| ID | Claim | Pass mark |
|---|---|---|
| N24-T01 | It appears quickly. | 100 photos: all tiles within 2 s the first time and 0.3 s after that. |
| N24-T02 | It moves smoothly. | Scrolling 1,000 items stays at 60 frames a second and under 600 MB of memory. |
| N24-T03 | Sliders act on many live. | With 30 tiles on screen, each step appears within 0.1 s. |
| N24-T04 | Tiles are honest. | Each tile is within 1 CIEDE2000 of the shrunk export on average. |
| N24-T05 | Big projects stay quick. | Saving a slider takes under 0.05 s with 2,000 items. |
| N24-T06 | It is easy. | Five people find the two photos that don't fit in a set of 40 in under 30 s, without help. |

**Results, 18 December 2026.** Built. Measured on an M2 Pro with macOS 27, in a release build where a time is given.

| ID | Result |
|---|---|
| N24-T01 | Pass. 100 photos of 6000 × 4000: every tile in 0.41 s the first time and 0.0002 s after that, using 65 MB. |
| N24-T02 | Not measured. Scrolling 1,000 items needs a frame-rate recording of the window, which hasn't been done. |
| N24-T03 | Pass. 30 photos of 6000 × 4000 on screen: a slider step redraws all of them in 0.051 s (median of 8 steps, slowest 0.107 s). |
| N24-T04 | Pass. Each tile against the shrunk export: 0.27 to 0.44 CIEDE2000 on average. |
| N24-T05 | Pass. With 2,000 items, saving a slider takes 0.008 s. |
| N24-T06 | Not done. It needs five people. |

**What changes for you.** Press **G** for the Overview. Select photos and choose **Adjust Together** to move them all with one set of sliders, each from its own grade, or **Even Out** to move the odd ones towards those that look right. The tiles show the change first. Hold **\\** to see them as they are now, then choose **Keep** or **Discard**. Groups follow the light and the things seen in neighbouring photos, and a mark shows the photos that don't fit.

**Not done, or done differently:** Adjust Together lives in the Overview's bar, not in the panel on the right. **Undo** takes a kept step back photo by photo, not all at once. T02 and T06 are open.

### N25 · Even Out

**Outcome.** Photos of one event look as if they were taken in the same light. Pick one or more photos that look right, press **Even Out**, and the others move towards them. It only changes exposure, warmth and tint unless you ask for more.

**How.** Photos of the same scene are linked. One optimisation then moves all of them together, so that linked photos agree, the chosen ones stay fixed, and no photo is pushed further than needed. It is a convex least-squares problem, so it has one best answer and is solved in a moment. [HaCohen and others](https://pages.cs.huji.ac.il/danix-lab/cglab/projects/color-consistency) did this for photo albums in 2013. Their links need the same objects in both photos. Where there are none, this plan links photos by skin, neutral greys and light.

**It must not flatten a real change.** A sunset stays warmer than noon. Linking only inside a scene group takes care of that, and the strip shows the result before **Keep**.

| ID | Claim | Pass mark |
|---|---|---|
| N25-T01 | It evens out a set. | Sets with known random shifts: the spread falls by at least 70%. |
| N25-T02 | It leaves good sets alone. | Already even sets move by less than 0.5 CIEDE2000. |
| N25-T03 | Odd ones are found. | At least 90% of shifted photos are marked, and at most 5% of the others. |
| N25-T04 | Real light stays. | Pictures of one place over a day: the order from cool to warm doesn't change. |

**Results, 18 December 2026.** Built. Each test photo is cut into 12 framings of one scene, as if taken a moment apart. T01 and T03 shift some framings by random exposure, warmth and tint; T02 shifts none; T04 warms them in steps, as light does over a day. The settings were tuned on 154 development photos only. The 78 held-out photos were measured once with the first method, which used Apple's image alignment, and once with the final one.

| ID | Held-out, final | Held-out, first method | Development |
|---|---|---|---|
| N25-T01 | Pass. 80% of the spread taken out. | 29% | 74% |
| N25-T02 | Pass. Moved 0.01 CIEDE2000 on average, 0.26 at most. | 0.02, at most 0.46 | 0.02, at most 0.92 on two night photos |
| N25-T03 | Pass. 98% of shifted photos marked, none of the others. | 12%, 3% | 95%, 0.3% |
| N25-T04 | 77 of 78 sets keep their order from cool to warm. | all | 150 of 154 |

**What made the difference.**

* **Lining photos up.** Apple's image alignment often failed when framings differed in zoom or overlapped only partly. ThemeGrade now searches zoom and position itself, coarse to fine, and finds 111 of 114 true pairs on the development photos.
* **Throwing out pairs that disagree.** Repeating textures, such as leaves or tiles, can line up in the wrong place. A pair whose gap disagrees with the rest of the set by more than 0.25 is left out, the worst first.
* **Groups that follow the scene.** Grouping by colour alone split a shifted photo away from its scene, so it couldn't be evened out. Groups now look two photos ahead and join when photos show the same things.
* **What T04 measures.** The order is read from the warmth control of each photo, not from the average colour. The average colour of a near-black photo can't show a warmth order at all, so it made dark photos fail when nothing was wrong. Both are recorded.

**Tried and not kept:** leaving out pixels darker than 1% light, to steady night photos. It fixed one of the two, but took out too much: 67% of the spread instead of 74%, and 88% of odd ones found instead of 95%.

**Not done:** the one held-out set that lost its order is an animal photo whose warm steps were partly taken out. The two development night photos still move by up to 0.9 when nothing was wrong.

### N26 · One app for photos and videos

1. **Same tools.** Styles, copied grades, the tone curve, split tone and LUT export for video. Areas and Clarity come after a test of their speed.
2. **Same habits.** Sliders save when you let go, in both. One **Undo** for everything.
3. **Mixed sets.** Import, grade and export photos and videos together.
4. **Background work.** Imports, batches and exports go into one queue that can be paused, and you keep working meanwhile.
5. **More than three references.**
6. **Join areas.** A sky area fades out along a line, so a strong sky looks natural.

| ID | Claim | Pass mark |
|---|---|---|
| N26-T01 | One look is the same on both. | A frame and a photo with the same pixels and grade differ by at most 1 level of 255. |
| N26-T02 | A mixed set works. | 20 photos and 3 videos: import, one style, export. One broken file doesn't stop the rest. |
| N26-T03 | Work goes on. | During a batch export, opening and grading a photo takes at most twice as long as usual. |

**Results, 18 December 2026.** Built, except where listed below. Measured on an M2 Pro with macOS 27.

| ID | Result |
|---|---|
| N26-T01 | Pass. The same light and grade on a photo and on a video frame: 0 levels apart for the sliders, for a curve with split tone, and for a LUT. |
| N26-T02 | Pass. 20 photos, 3 videos and a broken video dropped together: the 23 import and the broken one is named. One style goes on all 23. A photo whose original broke afterwards is named at export, and the other 22 are written: 19 JPEGs and 3 MP4s. |
| N26-T03 | Pass. With 12-megapixel photos, opening and grading one took 0.75 s usually and 0.79 s during a batch export (1.06×). The batch finished every photo. |

**What changes for you.**

* **Video has the photo tools.** Sliders save when you let go, and Undo takes them back. Tone Curve, Split Tone, Apply a LUT File and styles work on videos. Copy Grade and Paste Grade go between photos and videos.
* **Photos and videos together.** Drop or choose both at once. Apply to Selected… gives videos the same grade or a style. Export Selected… writes photos, then videos.
* **Keep working.** Opening another photo no longer stops a batch. **Keep Working** puts the progress away, and **Pause** holds it.
* **Six references** instead of three.

**Found on the way:** opening any photo stopped a running batch, because it used the status bar's Cancel. Opening a photo now stops only a match in progress.

**Not done:** areas and Clarity on video. Imports and single video exports still run on their own, not in the batch queue. A video exported in a batch opens while it is written.

### N27 · Ideas worth trying

Each gets a small trial first, and is built only if it helps. Best first.

| Idea | What it does | Why it could matter |
|---|---|---|
| **Try looks on everything** | Hover over a style and the whole Overview shows it. | Choosing a look by its effect on the set, not on one photo. Nearly free once N24 exists. |
| **Style mixer** | Put two to four styles in the corners of a square and drag a dot between them. | Makes new looks without sliders. Mixing colour tables is simple and stays smooth. |
| **Four choices** | Shows four versions; pick the one you like, and four closer ones appear. | Grading with no colour knowledge. It is a search with few questions, a known optimisation problem. |
| **Learns your taste** | Uses what you keep and discard to start nearer to your liking. | Runs on this Mac, shown as plain sliders, and can be cleared with one button. |
| **Look from a film frame** | Drop in a still, get a style and a .cube file. | Joins N14, N17 and N22 into one step. |
| **Map of looks** | Styles placed by how alike they are. | Finds a look by eye when there are many, and shows near copies to delete. |
| **Tidy up** | Finds near copies and blurred shots, using the blur measure from N21. | Removes work before it starts. It suggests; you decide. |
| **Story strip** | Draws the colour of a whole film or trip and lets you bend it, for example from cool to warm. | Planning colour over time. |
| **Colour checks** | Warns about unnatural skin, and shows the picture as a colour-blind person sees it. | Catches what tired eyes miss. |
| **Search for a command** | ⌘K, then type "warmer" or "export". | Everything reachable without knowing where it is. |
| **Before-and-after card** | One picture to share, with both halves and a title. | The app already reads such pictures; now it makes them. |

**Left out on purpose.** Models that generate pictures, because they make up detail. Cloud processing of whole shoots, because photos would leave the Mac. More panels, because the app has enough.

**Trials, 18 December 2026.** Each idea gets its pass marks before it is built. One that misses them is removed again.

| ID | Idea | Pass mark |
|---|---|---|
| N27-T01 | Try looks on everything | Choosing a style in the Overview shows it on every photo tile within 2 levels of what **Use a style** without adapting gives. Nothing is saved. None brings back the saved grades. 50 tiles show it in under 5 s in a release build. |
| N27-T02 | Before-and-after card | One JPEG with the original and the graded photo side by side and a title. Each half is within 2 levels of the original and the export at that size. **Learn Style** reads the card as side-by-side copies, sure of it, and learns a style within ΔE 3 of the grade. |
| N27-T03 | Colour checks | **See as Colour-Blind** shows the viewer as people with protanopia, deuteranopia or tritanopia see it (Machado, Oliveira and Fernandes, 2009, full strength, in linear light). Greys stay within 1 level. A red and green that differ by ΔE 30 or more come out within ΔE 10 for deuteranopia. Exports, scopes and analyses never change. A skin-tone warning is left out: skin varies too much between people to warn without being wrong for some. |
| N27-T04 | Search for a command | ⌘K opens a search. "warmer", "export", "crop", "scopes", "undo", "overview" and "noise" each find the right command first. Every result runs the same action as its menu or button, and is greyed where that is. It works without a mouse; Esc closes it. |
| N27-T05 | Tidy up | Suggests blurred photos and near copies in the Overview, and changes nothing. On 40 free photos plus 10 blurred copies (Gaussian σ = 3 px at 1,600 px) and 10 near copies (cropped 5%, ±0.3 EV): at least 9 of 10 of each found, and at most 2 of the 40 originals marked. |
| N27-T06 | Style mixer | Two to four styles at the corners of a square, and a dot between them. At a corner the mix equals that style exactly. Between them it is the weighted average of the tables, and an empty corner counts as no change. **Save as Style** makes an ordinary style that can be renamed and removed. |
| N27-T07 | Four choices | Four versions of the open photo; picking one shows four closer ones. A simulated person who always picks the version nearest a hidden grade gets from ΔE 10 or more to within ΔE 2.5 in 8 picks or fewer, in 9 of 10 trials. Nothing is saved until **Keep**. |

**Amended before building N27-T07:** the search covers exposure, warmth, contrast and saturation, not tint as well. Each pick tells at most two bits, so 8 picks hold 16 bits; narrowing five controls from ΔE 10–20 to ΔE 2.5 needs about 15 bits even with perfect picks, and a simulation reached it in only 27% of trials. Four controls need about 12 bits and reached it in 97%.

**Results, 18 December 2026.**

| ID | Result |
|---|---|
| N27-T01 | Pass. Tiles with the style were 0.0 levels from the tiles after **Use a style** without adapting. Nothing was saved. 50 photos of 1,600 × 1,067 showed the style in 0.86 s in a release build. |
| N27-T02 | Pass. Each half is 0 levels from the original and the export drawn at that size. Saved as JPEG and opened again, Learn Style read the card as two copies side by side at 0.5, sure of it, and learned a style that left ΔE76 0.97 of a 5.4 difference. |
| N27-T03 | Pass. Greys moved at most 1 level. A red and green 94.5 apart came out 6.3 apart for deuteranopia. The viewer's picture is the only thing that changes. |
| N27-T04 | Pass. "warmer", "export", "crop", "scopes", "undo", "overview", "noise", "colour blind" and "sharpen" each find the right command first. The menus and ⌘K now use one list, so a result runs exactly what its menu item runs and is greyed where it is. |
| N27-T05 | Pass. On 40 free photos: 10 of 10 near copies and 10 of 10 blurred copies found, 0 of the 40 originals marked. Originals measured at most 0.67 px of blur and blurred copies at least 2.0 px, against a limit of 1.6. Near copies scored at least 0.987 and different photos at most 0.897, against a limit of 0.95. |
| N27-T06 | Pass. At a corner the mix is that style point for point; halfway between two it is their average within 10⁻⁶. A mix saves, renames and removes like any style. |
| N27-T07 | Pass, just. 9 of 10 simulated people reached ΔE 2.5 within 8 picks, after 6 picks in the middle case; the tenth ended at 2.50. |

**Found on the way:** since N33, an export from an iPhone photo copied the photo's 512-pixel tile size into the exported file's details, so the same picture exported from the original and from an old stored copy differed by a few hundred bytes. Exports now copy only the make, model, date, artist, copyright and description from that part of the details; the pixels were always the same. Drawn offscreen at 798, 1,054 and 1,500 points wide, the Overview's toolbar wrapped "Group by scene", "Adjust Together", "Even Out" and "Compare" onto two or three lines once Tidy Up and Try a Style were added. It now keeps one line and moves the less-used controls into a **More** menu (⋯) as the window narrows.

**Found in the click-through (18 December 2026):** on 17 free photos and two copies made from one of them, nine things were wrong. A nearly square photo (1,920 × 1,921) came out exactly square at tile size, failed the check that a preview keeps the photo's shape, and its tile said "Original not found"; the check now allows for rounding, and a tile says "Can’t show this" unless the original is really missing. Tidy Up marked the real original as the near copy when its edited copy came first in the list; it now keeps a sharp photo, then the largest, then the first. **Show Them** did nothing when there were both blurred photos and near copies; there are now **Show Blurred** and **Show Near Copies**. The **Four Choices…** button in the Adjust header broke "Adjustments" over two lines and cut "Hide Grade" short in the inspector's width; it is now a row of its own under the sliders. **Mix Styles…** opened a sheet far taller than the window, with its controls below the bottom edge, and left the window pushed down the screen when it closed; the sheet now has a fixed size. After **Try a Style**, some tiles kept spinning: trying a style moved photos between groups, the moved tile asked for its picture again while the first request was being stopped, and the second request gave up because the first was still running. A second request now waits for the first and starts again if it ended without a picture, and groups are made from the saved grades, so photos stay where they are while a style is tried. The photo's name on a **Before and After Card** sat under the original half, away from both edges; it now ends at the right edge, under the graded half. **⌘K** found nothing for *tidy*: the Overview's own actions weren't in it. **Tidy Up**, **Adjust Together** and **Try “…” on Everything** for each style are now there, and open the Overview. **Save This Grade as a Style** offered the photo's file name with its *.jpg*; it now offers the name without it.

**What changes for you.**

* **Overview → Try a Style** shows a style on every photo. **Use on Selected…** opens Apply to Selected with it.
* **Overview → Tidy Up** marks photos that look blurred and near copies. **Select Them** selects them for a closer look or removal; nothing is removed for you.
* **File → Export → Before and After Card…** saves one picture to share.
* **View → See as Colour-Blind** shows the viewer as people with protanopia, deuteranopia or tritanopia see it.
* **⌘K** searches every command, including small steps such as Warmer or More Contrast.
* **Grade → Mix Styles…** makes a new style between two to four others.
* **Four Choices…**, under the sliders in **Adjust**, finds a grade by picking the best of four versions a few times.

Not tried in this round, with reasons: **Learns your taste** needs many kept and discarded grades before it can be tested fairly. **Look from a film frame** is already one step with **Copy the Mood** and **Save This Grade as a Style…**. **Map of looks** only helps with many styles; **Tidy up** shows near copies. **Story strip** needs the video timeline work in N28 first.

### N28 · Original colour first

**The question.** Should the app recognise how a photo or video stores its colours, undo that first, and only then grade?

**Yes.** Every other tool works better after it. A flat camera clip breaks matching, styles and the colour scope, because they all see grey, washed-out colours. It is also what colourists do first. But it must be honest: some files say exactly what they are, and some say nothing.

| What the file says | What the app does |
|---|---|
| **It says what it is.** iPhone video (HLG), Apple Log, HDR10 (PQ), Display P3, BT.2020, older TV standards, screen recordings, and Sony files with their camera notes inside. | Restores the colours by itself, and shows the name. |
| **It says nothing, and looks normal.** Many web and messaging videos. | Treats it as ordinary video, and says so. |
| **It says nothing, and looks flat and grey.** Most camera log clips, because makers label them as ordinary video. | Doesn't change it. Offers the likely formats as small pictures of your own clip; you pick the one that looks right. |

A wrong guess would spoil every colour in the clip, so an uncertain one is never applied without you.

**How it works.** It happens while the video is read. Your file isn't changed, and no second copy is stored.

1. Undo the camera's curve, using the maker's published formula. This gives the light that reached the camera.
2. Convert the camera's colour range to the normal one (Rec.709), easing colours that don't fit instead of cutting them off.
3. Give it normal video contrast, with a soft shoulder that keeps bright detail.

This is what a maker's conversion LUT does, but exact and without a table. The format belongs to the clip, not to the grade: a copied grade, a style or a theme never carries it. You can change it at any time, and the grade stays.

**Formats.** Apple Log and Log 2, HLG, PQ; Sony S-Log2 and S-Log3; Canon Log, Log 2 and Log 3; Panasonic V-Log; Fujifilm F-Log and F-Log2; Nikon N-Log; DJI D-Log; ARRI LogC3 and LogC4; Blackmagic Film (Gen 5); RED Log3G10; DaVinci Intermediate; Leica L-Log; GoPro Protune.

**What opens today, tested with 28 kinds of clip.** Only 7 open. Refused: every HEVC clip, so nearly all iPhone video; ProRes Proxy, LT and 4444; 120 frames a second; clips with no colour label; and macOS's own screen recordings.

**Scope.**

1. Recognise and restore, as above, for every place that reads video: viewer, matching, masks, small pictures and export.
2. Open HEVC (8 and 10-bit) and every ProRes 422 and 4444 type, at up to 240 frames a second.
3. Keep sound from clips with several sound tracks, as newer iPhones record, or with surround sound or unusual rates.
4. A **Colour format** menu in **Adjust**, with **Compare Formats…** for the small pictures.
5. Camera RAW photos import like any other photo, when macOS can read the camera.
6. The likely faults from this check: a photo lost during import, and quitting without a warning (both from [N22](#n22--fix-what-is-broken)).

| ID | Claim | Pass mark |
|---|---|---|
| N28-T01 | The formulas are right. | Each maker's published value for 18% grey within 1 step of 1023, and no jump where a curve changes shape. |
| N28-T02 | Colours come back. | A colour chart encoded in each format and restored: middle colours within 1 level of 255 of the same chart seen through the same contrast curve. |
| N28-T03 | Clips open. | All 28 test clips open, or give a clear reason. |
| N28-T04 | Nothing old changes. | Ordinary Rec.709 clips decode to the same bytes as before. A clip already in a library keeps its colours. |
| N28-T05 | It is never wrong in silence. | Only a labelled clip is converted by itself. Flat clips give a suggestion, ordinary dark, foggy or grey clips at most a suggestion. |
| N28-T06 | Viewer and export agree. | Same frame, same grade: within 1 level of 255. |
| N28-T07 | It is quick enough. | Restoring adds at most 50% to the time to decode a 4K frame. |
| N28-T08 | It can be changed and undone. | Change the format, quit and reopen: the choice and the grade are both kept. |

**Result, 17 December 2026: built, and in validation.** Measured on an M2 Pro with macOS 27.0.1.

| ID | Result |
|---|---|
| N28-T01 | Pass. Every formula gives its maker's number for 18% grey within 1 step of 1023. Nikon's own two published halves miss each other by 0.006% where they join; that is in the published formula, so it was kept. |
| N28-T02 | Pass, for all formats, in video and full range. |
| N28-T03 | Pass. 25 of 28 clips open, where 7 did before. AV1, Motion JPEG and stretched pixels are refused, each with its reason. `tools/make-format-clips.sh` makes the clips again. |
| N28-T04 | Pass. Ordinary clips decode to the same bytes, and a library without a saved format reads as ordinary video. |
| N28-T05 | Pass on made footage. A notice appears for 92 to 100% of flat S-Log3 and Canon Log 3 pictures, and for 2% of ordinary ones. It never changes a clip by itself. |
| N28-T06 | Pass. Every clip that opens exports within 1 level of the viewer, averaged over 8 × 8 blocks so that compressed grain doesn't count. Usual clips differ by 0.5. |
| N28-T07 | **Missed.** Restoring adds 78%: 7.5 ms on top of 9.5 ms for a 4K frame. It added 13 ms before the loop was rewritten. A whole 4K export takes about 100 ms a frame, so it ends up about 7% slower. Speeding it up further means moving it to the graphics chip. |
| N28-T08 | Pass. |

**How it was built.** The recognised format is saved in the clip's import record. A later choice is a project event, so it travels in project bundles and the library format (schema) didn't change. Nothing extra is stored for each clip.

**Also done.** Camera RAW photos import like other photos. Importing several photos no longer loses one when you open another, and every file that fails is named. Quitting or closing the window asks first while work is running. Two faults turned up on the way and are fixed: a camera LUT was applied to colours that had already been converted, and PAL-labelled clips, which some phones write, were refused.

**Still to check.** Clips straight from real Sony, Canon, Fujifilm and other Log cameras, and RAW photos from real cameras. The tests use made footage and Apple's own movies.

**Limits to state in the app.** DJI D-Log M and the newest phone makers' own logs have no published formula, so a wrong one isn't offered. HDR clips become normal video; the app doesn't export HDR. Interlaced video, and video larger than 4096 × 2160, still aren't supported.

### N29 · Copy the Mood

**The request.** Turn a group of photos into the style of one reference, even when they show different places.

**Why.** 15 references were tried on groups of six photos. **Match to Reference** carried muted looks over. Gold and teal barely came across, because it holds back warmth it can't explain. Here you ask for the warmth, so it can be copied.

**What it does.** **Copy the Mood** sits under **Match to Reference** and opens a preview with **Strength**, **Keep Match** and **Discard**. **Apply to Selected Photos…** has the same choice for a group. The method is in [the colour contract](../themegrade-spec/05_COLOR_ENGINE.md#78-copied-mood). The careful match is unchanged.

**What was tried first.** The palette method in Full Look Match broke clouds into steps and blackened dunes. Optimal transport with one matrix washed pictures out. A first version of this method turned skin grey and green, so skin is now held back.

The marks were set before the final check. It used 31 held-out photos that came with macOS, each with 10 references of another kind, half of them with a random grade.

| ID | Claim | Pass mark | Result |
|---|---|---|---|
| N29-T01 | The mood comes across. | Colours at least 25% closer to the reference's. | Pass: 28%. |
| N29-T02 | It does more than the careful match. | Closer than **Match to Reference** in 90% of pairs. | **Missed:** 88%. |
| N29-T03 | It invents nothing. | A photo used as its own reference moves at most 0.1. | Pass: 0.0. |
| N29-T04 | Detail isn't turned around. | At most 1.2% of small squares, in 99% of pairs. | Pass: 99.7%. The worst pair has 1.3%. |
| N29-T05 | Skin stays natural. | Skin colours move at most half as far as the rest of photos of people. | Pass: 37%. |
| N29-T06 | Little is lost. | At most 2% more of the photo turns black or white, in 95% of pairs. | Pass: 1.1%. The worst pair loses 5.4%. |
| N29-T07 | It is quick. | Under 1 second for a photo, in a release build. | Pass: 0.41 s, and 0.45 s at worst, on a 1,000-pixel photo. Reading a large photo from disk comes on top. |
| N29-T08 | It can be undone and replaced. | One version for each Keep, Undo works, copying again replaces the first. | Pass, for one photo and for a group. |

**Limits.** It works on photos, not on video. It sees skin by colour only, so sand and wood are spared too. It replaces a LUT or style the photo has, and says so.

### N30 · Ready for strangers

**Outcome.** The public page claims only what is proven, and anyone can check it.

1. **Automatic checks.** GitHub builds the app and runs the tests on every push. Its [standard Mac runners are free for public repositories](https://docs.github.com/en/billing/managing-billing-for-github-actions/about-billing-for-github-actions). Tests that need photos from this Mac say "skipped", not "passed".
2. **Honest wording.** "It never invents detail" becomes "It uses no generative AI". Any sharpening can leave a faint halo, so the promise was too strong. Every result says how many photos it was tested on, that the test edits were made by ThemeGrade's own controls, and how sure the number is.
3. **A licence.** Before this, nobody could legally use or change the code. The owner chose the [MIT licence](../LICENSE).
4. **A signed app.** Apple's approval removes the security warning. It needs the [Apple Developer Program, $99 a year](https://developer.apple.com/support/enrollment/). **Dropped by the owner.** The download comes before the Terminal command on the page.
5. **Less to read.** Of 2 MB of documents, 0.7 MB is one file that repeats the others. Remove it, and move finished records to an archive folder.

| ID | Claim | Pass mark |
|---|---|---|
| N30-T01 | A clean Mac can build and test it. | Green on GitHub, with every skipped test listed with its reason. |
| N30-T02 | Claims match the evidence. | Every number on the front page links to its test, its photo count and its range. |
| N30-T03 | It installs without a warning. | A second Mac opens the downloaded app by double-click. Dropped with the signed app. |
| N30-T04 | The documents are lighter. | Under 1.3 MB, no broken links, nothing lost. |

**Results, 17 December 2026.** Points 1, 2, 3 and 5 are built. Point 4 is dropped.

| ID | Result |
|---|---|
| N30-T01 | Pass. [GitHub's first run](https://github.com/TiggieF/ColourGrade2/actions/runs/50132883680) was green on every step, in 35 minutes. On a clean copy on this Mac, `tools/themegrade check` runs everything in 21 minutes: 503 Swift tests passed, none failed and 18 were skipped. Each skipped test is listed with its reason. |
| N30-T02 | Pass. Every number on the front page links to its test, with the number of photos and a 95% range. [How it works](how-it-works.md#test-results) does the same for the rest. |
| N30-T03 | Dropped. macOS still shows its security warning, and the page explains how to open the app. |
| N30-T04 | **Size missed:** 1.37 MB in all, from 2.04 MB. What's left outside the [archive](archive/README.md) is 0.97 MB. No broken links, and the check now covers every link. |

**What it turned up.**

- **17 tests had been skipped in every ordinary run.** They cover mask tracking and the style learner with the app's own Python, and every common kind of clip. They run now, and pass.
- **Three claims rest on few photos.** **Make Clearer** was tested on 16, skin in **Copy the Mood** on 7, and the match tests on 31. The pages now say so. N31 should add more people.
- **Copy the Mood had no test that others could repeat.** [copy_mood.py](../tools/evaluation/copy_mood.py) does it, and gives the same figures as before.
- **The single-file specification was an older copy,** not an exact one. Only its contents list and three outdated status notes were unique to it.

### N31 · A better match for different scenes

**What limits it.** The review blamed 57 training photos and asked for 10,000. That was tested on 17 December, on the 31 held-out photos:

| Learned from | Error removed by today's match | Share of the edit today's method can read | Share a curved method can read |
|---|---|---|---|
| 10 photos | 14% | 4% | 13% |
| 20 photos | 18% | 16% | 18% |
| 38 photos | 16% | 16% | 20% |
| 57 photos | 17% | 17% | 21% |

Today's method stops improving at about 20 photos, so more photos alone won't fix it. A curved method (kernel regression) reads more, and still improves slowly with more photos. Neither can read **warmth** from one finished photo: 2% and 1%. The light and the edit look the same there. A choice for the person is worth more than a bigger guess. (These are 124 pairs. The published 21% comes from a larger set.)

**Scope, in this order.**

1. **A harder test first.** Edits ThemeGrade didn't make: film curves, other people's LUT files and edits by hand. Four groups: similar light, different warmth, mixed light, and very different subjects. Fixed before any new method is tried.
2. **Light and Colour as separate strengths** for **Match to Reference** and **Copy the Mood**. Today there is one slider.
3. **Choices when it isn't sure.** Up to four versions of your photo: careful, stronger, "the warmth was the light" and "the warmth was the edit". One line says why. With a clear answer it shows only one.
4. **A better reader.** The curved method, plus clues a colourist uses: greys, how deep the blacks are, how highlights fade, and colour in shadows against highlights. It is kept only if it wins the harder test.
5. **More photos, only with permission.** CC0 photos, or the owner's. The two best-known sets, [MIT-Adobe FiveK](https://huggingface.co/datasets/logasja/mit-adobe-fivek/blob/main/LICENSE.md) and [PPR10K](https://awesome.ecosyste.ms/projects/github.com%2Fcsjliang%2FPPR10K), are for non-commercial research. A list records where each photo came from.

Recent work points the same way: [CanonCGT](https://arxiv.org/abs/2606.01638) (CVPR 2026) first brings a picture to a neutral state, and [a 2025 method for video](https://arxiv.org/abs/2508.00548) produces one LUT for the clip. Both use networks trained on far more pictures. They are worth comparing with, and worth copying only if step 4 isn't enough.

| ID | Claim | Pass mark |
|---|---|---|
| N31-T01 | It is closer more often. | 88% of pairs (83% now). |
| N31-T02 | It goes further. | 30% of the error removed (21% now). |
| N31-T03 | It seldom harms. | At most 5% of pairs end up more than 10% further away. |
| N31-T04 | The choices help. | The best of the four removes 45%. |
| N31-T05 | It works on edits it has never seen. | N31-T01 to T03 on the harder test, shown for each of the four groups. |
| N31-T06 | It stays quick and repeatable. | Under 1 second, and the same answer each time. |

The review asked for 50% and 95%. Its own research file says one photo can't give a unique answer, and suggests 30% and 88%. Those are used here.

**Results, 18 December 2026.** Built: the harder test, separate **Light** and **Colour**, and other readings to choose from. The better reader was tried and not kept. Measured on the 31 held-out photos, at full strength unless a line says otherwise.

| ID | Result |
|---|---|
| N31-T01 | **Missed.** 83% of pairs closer (95% range 77–88%), as before. |
| N31-T02 | **Missed.** 21% of the error removed (18–25%), as before. |
| N31-T03 | **Missed.** 11% of pairs end up more than 10% further away (7–17%). |
| N31-T04 | **Missed.** The best of the versions shown removes 26%. Other readings appear for 75% of pairs. |
| N31-T05 | **Missed.** On the harder test (1,116 pairs): 53% closer and 6.5% worse on average at full strength; 60% closer and no change on average at 70%, the app's starting strength. By group at 70%: similar 66% closer, warmth 57%, mixed 58%, different 58%. |
| N31-T06 | Pass. 0.5 seconds for 95% of matches, and the same answers each run. |

**What the harder test showed.** [match_hard.py](../tools/evaluation/match_hard.py) puts film curves, shared colour tables and edits by hand on the photos, none made with ThemeGrade's sliders. Even fitted on the *same* photo, the sliders remove only 22% of those looks, because the looks move single colours and the sliders can't. So the pass marks above can't be reached by any reader that only sets the sliders.

**The better reader.** A curved reader (kernel regression) with the colourist clues was trained on 8,000 pairs of the other photos, with a wide mix of looks and light, and the same-photo fit as the answer. Tested on photos it hadn't seen, it removed 4.7% of the error against 4.2% for a straight reader. For each of the ten sliders, one photo of another scene predicts almost none of the change (R² from −0.06 to 0.11). It wasn't worth its size, so today's reader stays.

**What changes for you.** Under a match, **Light** sets how far brightness and contrast follow the reference, and **Colour** how far warmth and colour strength do. Colour follows Light until you move it. **Copy the Mood** has both too, and the table is made again for the two. When other readings look clearly different, **Gentler**, **Stronger**, **Warmth Was the Light** and **Warmth Was the Edit** appear with a line saying why. The app never picks one.

**Not done:** a version of the test with people in the photos. The free photos it needs are listed in [free_photos.py](../tools/evaluation/free_photos.py).

### N32 · Ask real people

**Dropped by the owner on 17 December 2026.** So no page may say that people prefer ThemeGrade's results. The plan is kept here in case that changes.

Numbers can't say whether a match looks good. The app already has a [blind review tool](match-look-review.md), but nobody outside has used it.

* **Who.** 10 people as a trial, and at least 3 who edit photos for money. Then 30. *Needs the owner to invite them.*
* **What.** Two results side by side in random order, without names: ThemeGrade against the untouched photo, against an earlier version, and against a match made by hand in another app. They pick one.
* **Counting.** Each person counts once, however many pairs they see.

| ID | Claim | Pass mark |
|---|---|---|
| N32-T01 | People prefer the new match. | 60% of choices, and the lower end of the 95% range is above 50%. |
| N32-T02 | New users manage alone. | 8 of 10 import, match and export in 5 minutes, without help. |
| N32-T03 | The answer is published, good or bad. | Results and method on the page. |

### N33 · Finishing

Only after the parts above. In order:

1. **Keep the photo's details on export** (date, camera, copyright), with a switch to leave out the location.
2. **Scopes:** waveform, parade and vectorscope. The skin line is marked as a rough guide. Real skin covers a curved range, so nothing is pulled onto a line.
3. **Crop, straighten and 9:16**, and sizes for web, Instagram and YouTube. Sharpening comes after resizing.
4. **HEVC export.** Only ProRes and H.264 exist today.
5. **Noise reduction.** A plain filter that can show what it removed. If faces or fabric show up there, it was too strong. Apple's own video filter is offered where the Mac has it (macOS 26).
6. **Film finish.** Glow, soft highlights and grain, labelled as added effects. No film brand is named unless it was measured.

Each gets its own pass marks before it is built.

| ID | Check | Pass mark |
|---|---|---|
| N33-T01 | Details kept. | A photo with a capture date, camera, lens, artist, copyright and location exports as JPEG and PNG with the same date, camera, lens, artist and copyright. The location is gone unless **Include Location** is on. The exported file reads as upright. |
| N33-T02 | Scopes read true. | On colour bars, each bar's waveform level is within 1% of its luma, the parade within 1% per channel, and the vectorscope within 2% of the bar's chroma and 2° of its angle. A 1,400-pixel picture is measured in under 20 ms in a release build. |
| N33-T03 | Crop and sizes. | A crop of 9:16, 4:5, 1:1 or 16:9 exports at exactly that shape, within one pixel. Straightening by up to 45° leaves no empty corners. A size preset gives the stated long edge. Sharpening is applied after resizing, so a 1080-pixel export is as sharp as the full-size one shrunk. The crop is shown in the viewer before export. |
| N33-T04 | HEVC. | An HEVC export reopens as 10-bit HEVC, Rec. 709 tagged, at the same size and frame times as the H.264 one, within 2 levels of 255 of the ProRes export on average. At the same quality it is smaller than H.264. |
| N33-T05 | Noise reduction. | On a photo with added noise of 3% of white, the default strength removes at least half the noise power and keeps edges at least 90% as sharp. **Show What It Removes** shows the removed part, grey where nothing changed. Off restores the original exactly. |
| N33-T06 | Film finish. | Glow, soft highlights and grain change nothing at 0. Grain is the same in the viewer and in the export, and the same each time for one photo. Glow raises only what is brighter than its threshold. Each is named as an added effect, and no film brand is named. |

**Results, 18 December 2026.** Built for photos. Measured on an M2 Pro with macOS 27.

| ID | Result |
|---|---|
| N33-T01 | Pass. JPEG and PNG exports keep the date, camera, lens, artist and copyright, and read as upright. The location is left out unless **Include Location** is on, and then it is exact. |
| N33-T02 | Pass. On 75% colour bars every bar is within 1% on the waveform and parade, and within 2% and 2° on the vectorscope. A 1,400 × 800 picture is measured in 6 ms in a release build. |
| N33-T03 | Pass. 9:16, 4:5, 1:1 and 16:9 crops export at that shape within one pixel, turned by up to 45° with every corner inside the photo. Instagram gives 1080 wide. At 1080 pixels the export measured 55 against 38 for the full-size export shrunk (mean step between neighbours, in levels). The crop shows on the photo and on Overview tiles. |
| N33-T04 | Pass. 10-bit HEVC, Rec. 709 tagged, at the same size and frame times as H.264. 1.02 levels from the ProRes export on average, against 1.15 for H.264, in 45% of H.264's size. |
| N33-T05 | Pass. With noise of 3% of white, the middle strength left 7% of the noise power and kept the edges' steps at 100%. Off returns the photo exactly; **Show What It Removes** is grey where nothing changed. |
| N33-T06 | Pass. At 0 nothing changes. Grain repeats exactly from one export to the next. Its spread was 3.7 levels in the viewer and 3.5 in the export shrunk to the same size. Glow leaves a photo with nothing above its threshold untouched and never darkens. The controls sit under **Added effects**, and no film is named. |

**What changes for you.**

* **Scopes.** The strip under the viewer switches between Summary, Waveform, Parade and Vectorscope, on photos and paused video. **View → Show Scopes** (⌥⌘3).
* **Crop and Straighten**, with shapes for posting and a frame on the photo. **Settings → Export → Size** makes web, Instagram, YouTube thumbnail or 4K copies, sharpened after resizing.
* **Noise and Finish**: Noise Reduction with Show What It Removes, then Glow, Soft Highlights and Grain.
* **HEVC Copy, Smaller** for video, in the Export menu and in Export Selected.
* Exported photos keep their details; **Include Location** decides the place.

**Found on the way:** the start-up self-test wrote every video format to one file name, so a second MP4 format would have been marked unavailable. Each now has its own file.

**Not done:** crop, noise reduction and the added effects on video; Apple's own video noise filter; details kept on exported video. A LUT leaves the finish and crop out and says so.

## What the outside review changed

The owner brought five documents from ChatGPT: a review of release 0.2.0, and four pieces of research. The review read the code but never ran the app. Its counts were checked here and are right. Its scores out of 10 are opinions.

| It said | Is it right? | What happens |
|---|---|---|
| The different-scene match is the weakest part, and the main promise. | **Yes.** | N31 |
| 57 training photos are too few. Get 10,000. | **Half.** More photos don't help today's method. See the table in N31. | N31, steps 4 and 5 |
| The tests use edits made by the app's own controls. | **Yes.** They measure its best case. | N31, step 1 |
| Remove 50% of the error, and win 95% of pairs. | **No.** One photo doesn't hold that information. | 30% and 88% |
| Ordinary grades must export as a LUT. | **Yes.** 15 of 40 was a fault. All 40 now do. | N22, built |
| Deleting, storage, speed and backup aren't good enough. | **Yes.** All known. Speed is fixed; the rest is next. | N22, N23 |
| "Never invents detail" is too strong. | **Yes.** | N30 |
| No licence, no automatic checks, not signed. | **Yes.** | N30: the first two are done. Signing is dropped. |
| Nobody independent has judged the results. | **Yes.** | Still true: N32 is dropped. |
| Too much engineering and paperwork for the product. | **Partly.** Crash safety stays. A third of the paperwork is one repeated file. | N30 |
| Don't try to beat Resolve or Lightroom. | **Yes.** | No tethering, catalogue, cloud, timeline or node graph |

**From the research.** Of its 15 best features, most exist already: learned styles, camera colours, people and sky areas, protected colours, batches and sharpening. Still missing are separate light and colour strength (N31), evening out a set and marking odd ones (N25), a background queue (N26), HEVC and film texture (N33), and a sky area joined with a fading line (added to N26).

**Added to N25:** scene groups you can split or join, one chosen photo for each group, and odd ones judged against their own group, not by one fixed number. Skin is compared with the same person or scene, never with one "right" skin colour, and results are reported for light to dark skin.

**A caution.** The citations in those files are broken markers, not links, so most claims about users can't be checked. One paper turned up only under [another name](https://arxiv.org/abs/2602.17044), and its conference couldn't be confirmed. Nothing here rests on a claim that couldn't be checked.

## Order

| Step | What | Why now |
|---|---|---|
| 1 | **N30**, the parts that need no decision: checks on GitHub, wording, fewer documents | Small, and everything after it is tested in public |
| 2 | **N22**: LUT files and fast opening | The worst faults you can meet today |
| 3 | **N23**: deleting, space and backup. Built. | A tool for real work must give space back |
| 4 | **N31**: harder test, separate strengths, choices, better reader. Built; pass marks missed, see results. | The main promise |
| 5 | **N24**, **N25**, **N26**: overview, Even Out, background work | Finishing hundreds of photos is where a small app can win |
| 6 | **N33**, then **N27** | New features last |

**Decided by the owner.** The MIT licence. No Apple signing. No testers. Free photos may be downloaded to learn from and to test with.

**Also to know.** Schema 5 in N23 changes the library, so an older copy of the app can't open it afterwards. The backup made first can be.
