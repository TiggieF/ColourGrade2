# TG-063 Final Cut XML return

## Rotated stereo footage

The headless return check uses two occurrences of one rotation-tagged, timecoded source. The first cut selects picture only and must have no audio in either the replacement movie or its XML asset. The second keeps stereo audio and requests two-frame handles. Its render starts at picture time `5/24 s`, halfway between source samples at 44.1 kHz. The encoder selects sample 9188 and records a start displacement of `1/88200 s`. The return validator independently checks the displacement and exported sample count against the frozen picture interval.

Run the check with FFmpeg, FFprobe, a development build and a local copy of the reviewed Apple FCPXML 1.10 DTD. Set `THEMEGRADE_APP_BUNDLE` and `THEMEGRADE_TEST_FCPXML_DTD` to their respective paths.

```sh
trial="$(mktemp -d .build/editor-stereo.XXXXXX)"
tag='setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709'
ffmpeg -nostdin -v error -f lavfi -i 'color=c=gray:s=320x240:r=24:d=0.5' \
  -f lavfi -i 'aevalsrc=0.25*sin(2*PI*313*t)|0.15*sin(2*PI*997*t):s=44100:d=0.5' \
  -vf "$tag" -c:v libx264 -x264-params 'colorprim=bt709:transfer=bt709:colormatrix=bt709' \
  -bf 0 -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv \
  -c:a pcm_s24le -movflags +write_colr "$trial/Source.mov"
ffmpeg -nostdin -v error -display_rotation 90 -i "$trial/Source.mov" -map 0:v -map 0:a \
  -c copy -timecode 01:00:00:00 -movflags +write_colr "$trial/Portrait.mov"
mkdir "$trial/return"
"$THEMEGRADE_APP_BUNDLE/Contents/MacOS/ThemeGrade" --verify-final-cut-return \
  "$trial/return" "$trial/Portrait.mov" "$THEMEGRADE_TEST_FCPXML_DTD" --rotated-stereo
.build/venv/bin/python tools/verify-editor-interchange.py fcpxml \
  "$trial/return/Verification input.fcpxml" "$trial/return/Returned timeline.fcpxmld" \
  "$THEMEGRADE_TEST_FCPXML_DTD" > "$trial/independent.json"
```

The independent check validates both XML files, resolves the published media links and checks every exact picture interval. The 240 × 320 upright Rec.709 ProRes HQ replacements contain six silent frames and seven frames with 12,862 stereo PCM samples, respectively. Independent decoding compares both channels byte for byte against source samples 9188 through 22049. This covers a local T-INTEG-02 subcase. Final Cut import and re-export remain a separate acceptance step.

## Drop-frame origin and frozen one-second handles

The drop-frame fixture repeats one 29.97 source across two distinct trims and an explicit gap. Its QuickTime timecode starts at `00:01:59;28`, and the sequence keeps its own nonzero drop-frame origin and one-frame spine offset. The checker derives elapsed frame time from the QuickTime timecode before comparing the rebased replacement and the sequence-relative receipt. [FFmpeg timecode reference implementation](https://ffmpeg.org/doxygen/trunk/libavutil_2timecode_8c_source.html)

```sh
trial="$(mktemp -d .build/editor-drop-frame.XXXXXX)"
tag='setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709'
ffmpeg -nostdin -v error -f lavfi -i 'color=c=gray:s=64x48:r=30000/1001' \
  -f lavfi -i 'aevalsrc=0.20*sin(2*PI*(313*t+97*t*t)):s=48000' \
  -vf "$tag,trim=end_frame=70" -af 'atrim=end_sample=112112' -c:v libx264 \
  -x264-params 'colorprim=bt709:transfer=bt709:colormatrix=bt709' -bf 0 -pix_fmt yuv420p \
  -colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv -c:a pcm_s24le \
  -timecode '00:01:59;28' -video_track_timescale 30000 -movflags +write_colr "$trial/Source.mov"
mkdir "$trial/return"
"$THEMEGRADE_APP_BUNDLE/Contents/MacOS/ThemeGrade" --verify-final-cut-return \
  "$trial/return" "$trial/Source.mov" "$THEMEGRADE_TEST_FCPXML_DTD" --drop-frame
.build/venv/bin/python tools/verify-editor-interchange.py fcpxml \
  "$trial/return/Verification input.fcpxml" "$trial/return/Returned timeline.fcpxmld" \
  "$THEMEGRADE_TEST_FCPXML_DTD" > "$trial/independent.json"
```

The edited source intervals are frames 1 through 5 and 36 through 40. The workspace's one-second handle request results in two renders of 35 and 63 frames after source-boundary clipping and whole-frame alignment. The two grades are frozen before a subsequent working edit. The independently decoded mono PCM matches the original 56,056 and 100,901 samples, respectively. The second movie presents only part of its final sample to end exactly on the picture clock and retains the whole sample in the PCM stream. Both replacements rebase their clip timecode while the sequence retains its drop-frame origin, cut offsets, marker and keyword.

## Portable project and relative connected audio

Use the 12-frame neutral 24 fps Rec.709 movie with one-hour timecode and 48 kHz mono PCM, and a separate one-second 48 kHz mono WAV. Set `SOURCE_MOV` and `CONNECTED_WAV` to those fixture paths.

```sh
trial="$(mktemp -d .build/editor-portable.XXXXXX)"
"$THEMEGRADE_APP_BUNDLE/Contents/MacOS/ThemeGrade" --verify-final-cut-return \
  "$trial" "$SOURCE_MOV" "$THEMEGRADE_TEST_FCPXML_DTD" "$CONNECTED_WAV" --portable-linked-audio
recipient="$trial/Relocated Recipient"
.build/venv/bin/python tools/verify-editor-interchange.py fcpxml \
  "$recipient/Original material.fcpxmld/Info.fcpxml" "$recipient/Returned timeline.fcpxmld" \
  "$THEMEGRADE_TEST_FCPXML_DTD" > "$trial/independent.json"
```

The check moves the editor input and a ThemeGrade project with its included picture original, then opens the project in a fresh recipient library. The recipient renders from its own digest-named movie. A return attempt without authorization refuses to publish the relative audio link, and reauthorization refuses an audio file with the same length and different bytes. Reauthorizing the relocated input with the exact audio allows publication. The returned XML resolves the connected audio to that file and keeps its source trim and timeline anchor. The two picture replacements retain distinct grades and each preserves the exact 12,000 linked PCM samples. This is a same-host development check. Final Cut import and re-export remain open.
