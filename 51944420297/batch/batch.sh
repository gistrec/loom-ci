fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; rclick 280 295; click 372 310; sleep 3; xdotool windowactivate $(win); click 380 730; click 1080 700; sleep 1; click 402 53; sleep 2; scroll 800 500 40; shot a-end; click 516 734; sleep 2; shot b-logout; wmctrl -lG; key Return; sleep 4; shot c-after; wmctrl -lG; alive && echo ALIVE
stop; start a; shot d-restart

auto
