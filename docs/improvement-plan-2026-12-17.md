# Improvement plan, 17 December 2026

**The request.** Check how the whole app can improve: flow, navigation, memory, reliability and consistency. Work on many photos and videos at once and see them all zoomed out. Get a LUT out. Add new ideas. Make everything deletable, and make the app lighter without losing detail.

**Status.** [N28](#n28--original-colour-first) is built and in validation, with findings 1 and 8 below fixed. Nothing else here is built yet.

**More ideas.** [What professionals would want next](pro-ideas-2026-12-17.md) looks at the app as a colourist, producer, photographer and vlogger, and has research prompts to paste.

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

**A risk.** Some apps may cut off table values below 0 or above 1. The better table must be opened in DaVinci Resolve or Final Cut Pro before it becomes the normal one, with today's kind of table as the safe choice. ThemeGrade's own LUT reader refuses such values today and has to accept them.

| ID | Claim | Pass mark |
|---|---|---|
| N22-T01 | No photo goes missing. | Import 50 while opening others, undoing and switching project: 50 arrive, or each missing one is named. Repeated 20 times. |
| N22-T02 | Ordinary grades give a LUT. | All 40 gentle, 40 normal and 20 saturation test grades are saved. |
| N22-T03 | The wording is true. | "Looks the same" only when 99.9% of pixels in the held-out photos differ by at most 2 levels of 255. |
| N22-T04 | LUTs come from all four places. | Each is read back by the app and gives the grade it came from, within the stated closeness. |
| N22-T05 | Photos open quickly. | 12 megapixels in under 0.15 s, the next photo in under 0.05 s. Exports don't change by a single bit. |
| N22-T06 | Less memory is held. | With one 12-megapixel photo open at Fit after importing 40: at most 300 MB (496 MB now). |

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

### N26 · One app for photos and videos

1. **Same tools.** Styles, copied grades, the tone curve, split tone and LUT export for video. Areas and Clarity come after a test of their speed.
2. **Same habits.** Sliders save when you let go, in both. One **Undo** for everything.
3. **Mixed sets.** Import, grade and export photos and videos together.
4. **Background work.** Imports, batches and exports go into one queue that can be paused, and you keep working meanwhile.
5. **More than three references.**

| ID | Claim | Pass mark |
|---|---|---|
| N26-T01 | One look is the same on both. | A frame and a photo with the same pixels and grade differ by at most 1 level of 255. |
| N26-T02 | A mixed set works. | 20 photos and 3 videos: import, one style, export. One broken file doesn't stop the rest. |
| N26-T03 | Work goes on. | During a batch export, opening and grading a photo takes at most twice as long as usual. |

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

## Order

N28 came first, at your request, with the two faults from N22 that lose work. Then the rest of N22: it is small, and it fixes faults you can meet today. N23 next, because an overview of hundreds of photos needs a way to remove them. Then N24, which changes daily use the most. N25 and N26 build on it.

**Needs a decision later.** New downloads: none. Schema 5 in N23 changes the library, so an older copy of the app can't open it afterwards. The backup made first can be.
