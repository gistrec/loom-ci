export TG_OFFLINE_SEED_TABS=1
sheet() { # sheet NAME shot... : 2 columns, the window only
  local n=$1; shift; local f=(); local s; for s in "$@"; do f+=("$OUT/$s.jpg"); done
  montage "${f[@]}" -crop 1104x766+38+8 +repage -resize 800x -tile 2x -geometry +4+4 -background '#c00' "$OUT/sheet-$n.jpg"; }
auto() { local all=() i=0 k; for k in "$OUT"/*.jpg; do k=$(basename $k .jpg); case $k in sheet*) ;; *) all+=($k);; esac; done
  while [ $i -lt ${#all[@]} ]; do sheet $((i/4+1)) "${all[@]:$i:4}"; i=$((i+4)); done; }
click 250 631; sleep 1; shot a-ask; key Escape
click 330 730; click 280 295; sleep 1
scroll 800 400 -30; sleep 1; shot b-chat-top
rclick 560 200; shot c-ctx1; key Escape
scroll 800 400 -100; click 560 250; sleep 1.5; shot d-photo-click
key Right; sleep 1; shot e-next
key Right; sleep 1.5; shot f-video
key space; sleep 0.6; shot g-video-space
key Escape; shot h-after-esc

auto
