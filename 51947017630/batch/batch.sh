fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 580 62; sleep 2; click 711 282; sleep 3; shot a-videocall; wmctrl -lG; key Escape; sleep 1; wmctrl -a "Alice" ; key Escape; sleep 1; shot b-after; wmctrl -a Telegram; click 1107 61; sleep 2; shot c-contactedit; key Escape
click 402 53; click 474 74; sleep 3; shot d-newstory; wmctrl -lG

auto
