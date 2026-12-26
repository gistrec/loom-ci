fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 560; choose /tmp/send/video.mp4; sleep 3; shot a-video; hover 590 400 1; shot b-hover; click 696 478; sleep 4; shot c-editor; key Escape; sleep 1; shot d-esc; key Return; sleep 3; shot e-sent

auto
