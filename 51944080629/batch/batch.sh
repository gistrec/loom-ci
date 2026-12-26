fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; scroll 800 400 60; click 890 432; sleep 1.5; click 990 62; sleep 1; shot a-playlist; key Escape; click 1027 62; sleep 1; shot b-speed; key Escape; click 1108 62; click 486 349; sleep 2; shot c-pdf; wmctrl -lG
alice; scroll 800 400 60; rclick 1000 700; shot d-menu; key Escape; click 700 738; text "https://telegram.org test"; sleep 1; rclick 1108 738; sleep 1; shot e-sendmenu; key Escape
click 700 738; key ctrl+a; rclick 560 738; sleep 0.5; hover 780 700 1; shot f-format; key Escape; key Return; sleep 1; click 970 700; sleep 1.5; shot g-link; key Escape
alice; click 1064 62; sleep 1; click 1080 175; sleep 1; shot h-calendar; key Escape

auto
