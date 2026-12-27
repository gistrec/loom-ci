fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice
ffmpeg -loglevel error -y -f lavfi -i mandelbrot=s=360x640:r=25 -f lavfi -i sine=f=880:d=6 -t 6 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/tall.mp4
click 402 53; click 474 74; sleep 3
click 693 85; sleep 1; click 730 130; sleep 2; shot c1-rows
click 435 706; sleep 1; shot c2-menu; key Down; key Return; sleep 2; choose /tmp/send/tall.mp4; sleep 5; shot c3-first
click 435 706; sleep 1; key Down; key Return; sleep 2; choose /tmp/send/video.mp4; sleep 5; shot c4-second
click 717 705; sleep 8; shot c5-next; sleep 4; shot c6-next
click 733 82; sleep 10; shot c7-save; wmctrl -lG
find / -xdev -newer /tmp/send/tall.mp4 \( -name '*.mp4' -o -name '*.mov' \) 2>/dev/null | head -20

auto
