fixtures; pgrep Xvfb >/dev/null || display 1280x800
start a; grp; click 580 62; sleep 3; shot a-info; click 1107 61; sleep 6; shot b-edit; click 1107 61; sleep 3; shot c-done; click 1107 61; sleep 3; shot d-again; wmctrl -i -r $(xdotool getactivewindow) -e 0,40,30,1000,700; sleep 2; shot e-resized
alice; click 580 62; sleep 2; click 260 330; click 800 373; sleep 2; shot f-addcontact; key Escape

auto
