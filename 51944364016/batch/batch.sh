fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; scroll 800 400 -30; sleep 1; shot a-top; click 640 250; sleep 3; shot b-viewer; wmctrl -lG; key Escape; sleep 1; scroll 800 400 -5; shot c-more; alice; click 1108 62; click 940 700; sleep 3; shot d-v2; key Right; sleep 2; shot e-right; key plus; sleep 1; shot f-plus; key ctrl+c; sleep 1; key Escape; sleep 1; click 700 738; key ctrl+v; sleep 2; shot g-pasted

auto
