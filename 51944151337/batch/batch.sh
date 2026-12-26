fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 1024 62; sleep 2.5; shot a-call; wmctrl -lG; click 942 145; sleep 2; shot b-settings; wmctrl -lG; click 564 594; sleep 1; shot c-mute; click 653 594; sleep 2; shot d-end; wmctrl -lG
alice; click 1104 62; click 960 133; sleep 2.5; shot e-video; wmctrl -lG
click 380 730; click 250 435; scroll 800 500 40; click 800 665; sleep 2; shot f-callset; click 930 480; sleep 2; shot g-granted

auto
