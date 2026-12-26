fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; click 380 730; click 402 53; sleep 2; scroll 800 500 40; click 520 712; sleep 2; shot a-logout; wmctrl -lG; scroll 800 500 40; shot b-end; click 520 600; sleep 1; shot c

auto
