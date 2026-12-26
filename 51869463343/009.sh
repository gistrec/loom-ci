export TG_OFFLINE_SEED_TABS=1
sheet() { # sheet NAME shot... : 2 columns, the window only
  local n=$1; shift; local f=(); local s; for s in "$@"; do f+=("$OUT/$s.jpg"); done
  montage "${f[@]}" -crop 1104x766+38+8 +repage -resize 800x -tile 2x -geometry +4+4 -background '#c00' "$OUT/sheet-$n.jpg"; }
auto() { local all=() i=0 k; for k in "$OUT"/*.jpg; do k=$(basename $k .jpg); case $k in sheet*) ;; *) all+=($k);; esac; done
  while [ $i -lt ${#all[@]} ]; do sheet $((i/4+1)) "${all[@]:$i:4}"; i=$((i+4)); done; }
alice() { click 85 105; click 280 295; sleep 0.8; scroll 800 400 ${1:-0}; }
grp() { click 280 225; sleep 0.8; }
alice 60; click 890 432; sleep 2; shot a-music; pactl list sink-inputs 2>/dev/null | grep -E "State|Corked|application.name" | head
click 486 349; sleep 2; shot b-pdf; wmctrl -lG
click 610 357; sleep 1; shot c-showinfolder
alice 60; click 460 738; shot d-attach; key Escape
click 1058 738; sleep 1.5; shot e-emoji
click 1058 738; click 700 738; text "Hello *bold* :) world"; shot f-typed; key Return; sleep 1; shot g-sent
hold 1108 738 2; shot h-mic; key Escape
click 580 62; sleep 1; shot i-profile
click 1104 62; shot j-more; key Escape
click 1024 62; sleep 1.5; shot k-call

auto
