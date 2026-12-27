fixtures; pgrep Xvfb >/dev/null || display 1280x800
until_() { local i; for i in $(seq $1); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; echo "no dialog after $1 s"; return 1; }
gone_() { local i; for i in $(seq $1); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; echo "dialog stays"; return 1; }
open_() { until_ 20 && sleep 1.5 && choose $1; gone_ 10; }
pick() { click 435 706; click 505 704; open_ $1; }
new() { click 402 53; click 474 74; sleep 3; }
save() { click 733 82; local t=$SECONDS; until_ ${3:-200}; echo "dialog after $((SECONDS-t))"; sleep 1.5; key ctrl+a; text $2; shot $1-dialog; key Return; sleep 4; shot $1-saved; wmctrl -lG; find /tmp -name '*.mp4' -newer /tmp/send/tall.mp4 | head; }
WARM=28 start a; WARM=9; start a; alice
ffmpeg -loglevel error -y -f lavfi -i mandelbrot=s=360x640:r=25 -f lavfi -i sine=f=880:d=6 -t 6 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/tall.mp4
new; pick /tmp/send/photo.jpg; sleep 12; shot h1-photo
click 621 705; open_ /tmp/send/song.m4a; sleep 6; shot h2-song; click 743 707; sleep 1; shot h3
save h4 /tmp/three.mp4
for f in /tmp/three*; do ffprobe -v error -show_entries stream=codec_type,width,height,duration,nb_frames -of compact $f; done
key Escape; sleep 2; shot h5-escape

auto
