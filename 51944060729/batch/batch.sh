fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; click 230 730; click 280 465; sleep 1.5; shot a-newcall; key Escape; click 380 730; click 250 435; scroll 800 500 40; click 800 665; sleep 1.5; shot b-callsettings
alice; click 1024 62; sleep 2; click 935 132; sleep 1; shot c-callmenu; wmctrl -lG; key Escape; click 902 132; sleep 1.5; shot d-add; key Escape; click 564 590; sleep 1; shot e-mute; click 650 590; sleep 2; shot f-ended; wmctrl -lG
alice; click 1104 62; click 960 133; sleep 2; shot g-video; wmctrl -lG

auto
