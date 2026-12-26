fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; PAUSE=1; click 380 730; for y in 201 243 285 383 424 465; do click 250 517; click 800 $y; sleep 1; shot p$y; click 460 62; done; click 250 517; scroll 800 500 40; click 800 684; sleep 1; shot q-lockdown
click 250 558; click 800 265; sleep 1; shot r-photos; key Escape; click 250 558; click 800 480; sleep 2; shot s-folder; key Escape; click 250 558; scroll 800 500 40; click 800 690; sleep 2; shot t-export; key Escape
click 250 476; click 800 144; sleep 1; shot u-private; click 460 62; click 800 476; sleep 1; shot v-sound; key Escape

auto
