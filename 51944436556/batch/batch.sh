fixtures; pgrep Xvfb >/dev/null || display 1280x800
SIZE=420x600 WARM=28 start a; WARM=9; start a; click 200 200; sleep 1; shot a-chat; click 100 60; sleep 1; shot b-info; key Escape; sleep 1; shot c-esc; W=$(win); for s in 1200x700 380x550 900x600 420x600 1240x760; do xdotool windowsize $W ${s/x/ }; sleep 1; shot r-$s; done; alive && echo ALIVE

auto
