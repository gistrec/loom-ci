fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; rclick 280 295; click 372 310; sleep 3; shot a-window; wmctrl -lG; wmctrl -c "Alice Cooper"; sleep 1; wmctrl -a Telegram
rclick 280 295; hover 372 372 1; shot b-mute; key Escape; rclick 280 295; click 372 428; sleep 1; shot c-preview; key Escape
rclick 280 295; hover 372 489 1; shot d-folder; key Escape; rclick 280 295; click 372 551; sleep 1; shot e-delete; key Escape
rclick 280 295; click 372 344; sleep 1; shot f-pinned; drag 200 295 85 230 g-dragging; shot h-dropped; rclick 85 160; shot i-foldermenu; key Escape

auto
