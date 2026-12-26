fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; for i in "story 74" "group 102" "secret 130" "channel 158"; do set -- $i; click 403 54; click 474 $2; sleep 2; shot $1; wmctrl -lG | wc -l; key Escape; key Escape; click 85 105; done
alice; click 1058 738; sleep 1.5; click 909 280; text heart; sleep 1; shot p-search; key Escape; shot q-esc; click 280 295; shot r-again

auto
