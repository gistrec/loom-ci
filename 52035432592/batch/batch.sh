fixtures; pgrep Xvfb >/dev/null || display 1280x800
probe() { ls -la "$1"; ffprobe -v error -show_entries stream=codec_type,codec_name,width,height,duration,nb_frames -of compact "$1"; ffmpeg -loglevel error -i "$1" -map 0:v -f framemd5 - </dev/null | grep -v '^#' | md5sum; ffmpeg -loglevel error -i "$1" -map 0:a -f md5 - </dev/null; }
until_() { local i; for i in $(seq $1); do xdotool search --onlyvisible --name "$2" >/dev/null 2>&1 && return 0; [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; echo "no dialog after $1 s"; }
pick() { click 435 706; click 505 704; sleep 2; choose $1; }
new() { click 402 53; click 474 74; sleep 3; }
save() { click 733 82; local t=$SECONDS; until_ 150 x; echo "dialog after $((SECONDS-t))"; sleep 1; shot $1-dialog; wmctrl -lG; choose $2; sleep 4; shot $1-saved; wmctrl -lG; probe $2; }
WARM=28 start a; WARM=9; start a; alice
ffmpeg -loglevel error -y -f lavfi -i mandelbrot=s=360x640:r=25 -f lavfi -i sine=f=880:d=6 -t 6 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/tall.mp4
new; click 693 85; click 730 130; sleep 1
pick /tmp/send/tall.mp4; sleep 6; shot f1-first
pick /tmp/send/video.mp4; sleep 6; shot f2-second
click 717 705; sleep 12; shot f3-next; sleep 10; shot f4-next
save f5 /tmp/two.mp4

auto
