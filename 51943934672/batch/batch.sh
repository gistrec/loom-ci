fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; click 380 730; click 402 53; sleep 1; shot a-editprofile; scroll 800 500 20; shot b-editprofile-end; click 155 53; sleep 1; shot c-qr; key Escape
click 330 730; grp; click 580 62; sleep 1; click 1107 61; sleep 1; shot d-groupedit; scroll 800 500 20; shot e-groupedit-end; scroll 800 500 -30
click 800 330; sleep 1; shot f-row1; click 460 62; click 800 372; sleep 1; shot g-row2; click 460 62; click 800 414; sleep 1; shot h-row3

auto
