fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 1064 62; sleep 1; text all; sleep 2; shot a-find; key Return; sleep 1; shot b-next; click 1080 110; sleep 1; shot c-x; key Escape; sleep 1; shot d-closed
alice; click 1064 62; sleep 1; text zzzz; sleep 2; shot e-none; key Escape; click 280 95; sleep 1; text zzzz; sleep 4; shot f-searchnone; key ctrl+a; text report; sleep 4; shot g-searchreport; click 280 230; sleep 2; shot h-open

auto
