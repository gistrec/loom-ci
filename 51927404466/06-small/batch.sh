fixtures; pgrep Xvfb >/dev/null || display 1280x800
SIZE=420x600 start g6; shot a-list; click 200 300; sleep 1; shot b-chat; key Escape; shot c-back

auto
