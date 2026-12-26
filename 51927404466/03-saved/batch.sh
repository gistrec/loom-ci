fixtures; pgrep Xvfb >/dev/null || display 1280x800
start g3; alice; scroll 800 400 -60; item 560 200 590 300; sleep 2; shot a-saveas; key Return; sleep 2; shot b-saved; ls -la /tmp/roots/g3/lab-downloads $HOME $HOME/Downloads 2>/dev/null
alice; item 560 200 590 272; click 700 738; key ctrl+v; sleep 2; shot c-paste; key Escape
alice; scroll 800 400 60; click 610 357; sleep 3; shot d-folder; wmctrl -lG

auto
