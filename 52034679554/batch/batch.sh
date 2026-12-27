fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice
ffmpeg -loglevel error -y -f lavfi -i mandelbrot=s=360x640:r=25 -f lavfi -i sine=f=880:d=6 -t 6 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/tall.mp4
click 402 53; click 474 74; sleep 3
click 435 706; sleep 1; key Down; key Return; sleep 2; choose /tmp/send/tall.mp4; sleep 5
click 621 705; sleep 2; shot b1-music; wmctrl -lG
choose /tmp/send/song.m4a; sleep 5; shot b2-after-song
click 621 705; sleep 2; shot b3-music-again; key Escape; sleep 1
click 733 82; sleep 2; shot b4-save; sleep 8; shot b5-save-later; wmctrl -lG
find / -xdev -newer /tmp/send/tall.mp4 \( -name '*.mp4' -o -name '*.m4a' -o -name '*.mov' \) 2>/dev/null | head -20

auto
