export TG_OFFLINE_SEED_TABS=1
sheet() { # sheet NAME shot... : 2 columns, the window only
  local n=$1; shift; local f=(); local s; for s in "$@"; do f+=("$OUT/$s.jpg"); done
  montage "${f[@]}" -crop 1104x766+38+8 +repage -resize 800x -tile 2x -geometry +4+4 -background '#c00' "$OUT/sheet-$n.jpg"; }
auto() { local all=() i=0 k; for k in "$OUT"/*.jpg; do k=$(basename $k .jpg); case $k in sheet*) ;; *) all+=($k);; esac; done
  while [ $i -lt ${#all[@]} ]; do sheet $((i/4+1)) "${all[@]:$i:4}"; i=$((i+4)); done; }
alice() { click 85 105; click 280 295; sleep 0.8; scroll 800 400 ${1:-0}; }
grp() { click 280 225; sleep 0.8; }
pgrep -af "zenity|portal" | head
alice -60; rclick 560 200; hover 590 332 1; shot b-forward-sub
alice -60; rclick 560 200; click 590 300; sleep 2; shot c-saveas; wmctrl -lG; key Escape
alice -60; rclick 560 200; click 590 360; shot d-select; 
alice -60; rclick 560 200; click 590 393; shot e-delete; key Escape
alice -60; rclick 560 200; click 590 216; shot f-reply; key Escape; shot f2-reply-esc
alice 60; sleep 1; shot g0-end
click 890 400; sleep 2; shot g-music; pactl list sink-inputs 2>/dev/null | grep -E "State|Corked|application.name" | head
click 480 316; sleep 2; shot h-pdf; wmctrl -lG
click 610 325; sleep 1; shot i-showinfolder

auto
