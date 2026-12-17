#!/bin/bash
# Makes one short test clip for each common kind of video, with ffmpeg. The FormatClipTests read them (N28).
# Usage: tools/make-format-clips.sh FOLDER, then THEMEGRADE_FORMAT_CLIPS=FOLDER xcrun swift test --filter FormatClipTests
mkdir -p "$1" || exit 1
cd "$1" || exit 1
SRC="testsrc2=s=1280x720:r=30:d=2"
tag(){ echo "setparams=range=${4:-tv}:color_primaries=${1}:color_trc=${2}:colorspace=${3}"; }
mk(){ o=$1; vf=$2; shift 2; ffmpeg -v fatal -y -f lavfi -i "$SRC" -vf "$vf" "$@" "$o" || echo "FAILED $o"; }
B=$(tag bt709 bt709 bt709); X="-c:v libx265 -x265-params log-level=none -tag:v hvc1"; H="-c:v libx264 -pix_fmt yuv420p"
mk h264_709.mp4 "$B" $H
mk h264_untagged.mp4 "null" $H
mk h264_709_vfr_bframes.mp4 "setpts='PTS+if(gt(mod(N,7),3),0.011/TB,0)',$B" -fps_mode vfr -bf 3 $H
mk h264_601ntsc.mp4 "$(tag smpte170m smpte170m smpte170m)" $H
mk h264_601pal.mp4 "$(tag bt470bg smpte170m bt470bg)" $H
mk h264_srgb_screen.mov "$(tag bt709 iec61966-2-1 bt709)" $H
mk h264_120fps.mp4 "fps=120,$B" $H
mk h264_high10.mp4 "$B" -c:v libx264 -pix_fmt yuv420p10le
mk h264_fullrange.mp4 "scale=out_range=pc,$(tag bt709 bt709 bt709 pc)" $H
mk hevc_709.mp4 "$B" $X -pix_fmt yuv420p
mk hevc_709_10bit.mp4 "$B" $X -pix_fmt yuv420p10le
mk hevc_p3.mov "$(tag smpte432 bt709 bt709)" $X -pix_fmt yuv420p10le
mk hevc_hlg_iphone.mov "$(tag bt2020 arib-std-b67 bt2020nc)" $X -pix_fmt yuv420p10le
mk hevc_pq.mov "$(tag bt2020 smpte2084 bt2020nc)" $X -pix_fmt yuv420p10le
mk hevc_2020sdr.mov "$(tag bt2020 bt2020-10 bt2020nc)" $X -pix_fmt yuv420p10le
mk hevc_422.mov "$B" $X -pix_fmt yuv422p10le
mk prores_lt.mov "$B" -c:v prores_ks -profile:v 1 -pix_fmt yuv422p10le
mk prores_proxy.mov "$B" -c:v prores_ks -profile:v 0 -pix_fmt yuv422p10le
mk prores_hlg.mov "$(tag bt2020 arib-std-b67 bt2020nc)" -c:v prores_ks -profile:v 3 -pix_fmt yuv422p10le
mk prores_4444.mov "$B" -c:v prores_ks -profile:v 4 -pix_fmt yuv444p10le
mk mjpeg.mov "null" -c:v mjpeg -pix_fmt yuvj420p -q:v 3
mk av1.mp4 "$B" -c:v libsvtav1 -preset 10 -pix_fmt yuv420p
T="-f lavfi -i sine=d=2:r=48000"
ffmpeg -v fatal -y -f lavfi -i "$SRC" -f lavfi -i "sine=d=2:r=32000" -vf "$B" $H -c:a aac -ar 32000 h264_audio32k.mp4
ffmpeg -v fatal -y -f lavfi -i "$SRC" $T -filter_complex "[0:v]${B}[v];[1:a]pan=5.1|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0[a]" -map "[v]" -map "[a]" $H -c:a aac h264_audio51.mp4
ffmpeg -v fatal -y -f lavfi -i "$SRC" $T $T -vf "$B" -map 0:v -map 1:a -map 2:a $H -c:a aac h264_two_audio.mov
ffmpeg -v fatal -y -f lavfi -i "testsrc2=s=720x576:r=25:d=2" -vf "$B,setsar=16/15" $H h264_nonsquare.mp4
