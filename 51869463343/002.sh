export TG_OFFLINE_SEED_TABS=1
sheet() { # sheet NAME shot... : 2 columns, the window only
  local n=$1; shift; local f=(); local s; for s in "$@"; do f+=("$OUT/$s.jpg"); done
  montage "${f[@]}" -crop 1104x766+38+8 +repage -resize 800x -tile 2x -geometry +4+4 -background '#c00' "$OUT/sheet-$n.jpg"; }
auto() { local all=() i=0 k; for k in "$OUT"/*.jpg; do k=$(basename $k .jpg); case $k in sheet*) ;; *) all+=($k);; esac; done
  while [ $i -lt ${#all[@]} ]; do sheet $((i/4+1)) "${all[@]:$i:4}"; i=$((i+4)); done; }
click 380 730; shot a-settings
scroll 280 500 5; shot b-settings-scrolled
scroll 280 500 30; shot c-settings-end
scroll 280 500 -60
click 180 730; shot d-contacts
click 230 730; shot e-calls
click 280 730; sleep 2; shot f-news
click 330 730; click 85 745; sleep 1; shot g-sidebar-sliders
key Escape

auto
