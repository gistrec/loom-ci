fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; for i in "info 105" "creategroup 161" "wallpaper 189" "export 218" "clear 280" "delete 308"; do set -- $i; click 85 105; click 280 295; sleep 0.8; click 1104 62; click 960 $2; sleep 2; shot $1; key Escape; sleep 0.5; done

auto
