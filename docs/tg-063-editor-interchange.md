# TG-063 Final Cut XML return with rotated stereo footage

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
