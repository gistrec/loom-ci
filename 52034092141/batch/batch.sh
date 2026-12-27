fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice
ffmpeg -loglevel error -y -f lavfi -i mandelbrot=s=360x640:r=25 -f lavfi -i sine=f=880:d=6 -t 6 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/tall.mp4
click 402 53; click 474 74; sleep 3; shot a1-new
click 693 85; sleep 1; shot a2-collage-menu; key Escape
click 435 706; sleep 1; shot a3-gallery-menu; key Down; key Return; sleep 2; shot a4-dialog; wmctrl -lG
choose /tmp/send/tall.mp4; sleep 5; shot a5-editor; sleep 3; shot a6-editor
wmctrl -lG

auto
