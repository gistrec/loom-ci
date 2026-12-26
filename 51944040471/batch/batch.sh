fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; PAUSE=1; click 380 730; click 250 517; click 800 160; click 800 120; sleep 1; shot a-set; text 1234; key Return; sleep 1; shot b-second; text 1234; key Return; sleep 1; shot c-done; click 1107 61; sleep 1; shot d-list
key ctrl+l; sleep 1.5; shot e-locked; text 9999; key Return; sleep 1; shot f-wrong; key ctrl+a; text 1234; key Return; sleep 1.5; shot g-unlocked
stop; start a; shot h-restart; text 1234; key Return; sleep 2; shot i-open

auto
