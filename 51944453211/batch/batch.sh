fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; for i in 1 2 3 4 5 6 7 8 9 10; do for x in 180 230 280 330 380; do PAUSE=0.15 click $x 730; done; done; shot a-tabs; alice; for i in 1 2 3 4 5 6 7 8; do for y in 155 225 295 365; do PAUSE=0.1 click 280 $y; done; done; sleep 2; shot b-chats; click 280 295; for i in 1 2 3 4 5; do click 580 62; key Escape; done; shot c-info; for i in 1 2 3 4 5 6; do key ctrl+Tab; key ctrl+shift+Tab; key alt+Down; key alt+Up; done; shot d-keys; alive && echo ALIVE

auto
