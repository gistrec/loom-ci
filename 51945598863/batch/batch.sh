fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 560; choose /tmp/send/photo.jpg; sleep 3; hover 590 400 1; shot a-hover; click 696 478; sleep 3; shot b-crop; key Return; sleep 4; shot c-after; hover 590 400 1; click 723 478; sleep 3; shot d-draw; drag 400 200 500 300; key Return; sleep 6; shot e-after

auto
