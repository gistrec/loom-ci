fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; PAUSE=1; click 380 730; click 250 517; click 800 160; click 800 120; sleep 1; click 760 152; text 1234; click 760 205; text 1234; shot a-both; click 1107 61; sleep 2; shot b-list
key ctrl+l; sleep 2; shot c-locked; text 9999; key Return; sleep 1.5; shot d-wrong; key ctrl+a; text 1234; key Return; sleep 2; shot e-unlocked
stop; start a; sleep 3; shot f-restart; text 1234; key Return; sleep 3; shot g-open

auto
