fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 560; choose /tmp/send/photo.jpg; sleep 2; hover 590 400 2; shot a-hover; hover 600 390; hover 700 330 1; shot b-hover2; click 722 279; sleep 1; shot c-menu; hover 640 380 1; shot d-menu2; key Escape; shot e-esc

auto
