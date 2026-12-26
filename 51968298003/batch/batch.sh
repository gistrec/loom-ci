fixtures; pgrep Xvfb >/dev/null || display 1280x800
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start m; WARM=9; start m; shot a-list; click 280 155; sleep 2; shot b-row1; click 280 225; sleep 2; shot c-row2; mv /tmp/fix/photo.png /tmp/fix/sticker.tgs /tmp/
WARM=28 start n; WARM=9; start n; click 280 155; sleep 2; shot d-row1; click 280 225; sleep 2; shot e-row2; click 280 295; sleep 2; shot f-row3

auto
