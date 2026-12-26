fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; rclick 1040 693; sleep 1; shot a-menu; key Escape; click 700 738; text "delete me"; key Return; sleep 2; shot b-sent; rclick 1040 693; sleep 1; shot c-menu; hover 1000 600 1; shot d; key Escape; hover 1040 693; key Delete; sleep 1; shot e-del
click 280 365; sleep 1; shot f-saved; rclick 280 365; sleep 1; shot g-savedmenu; key Escape; click 280 155; sleep 2; shot h-channel; click 580 62; sleep 2; shot i-channelinfo

auto
