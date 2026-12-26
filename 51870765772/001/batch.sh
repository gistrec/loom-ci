export TG_OFFLINE_SEED_TABS=1
sheet() { # sheet NAME shot... : 2 columns, the window only
  local n=$1; shift; local f=(); local s; for s in "$@"; do f+=("$OUT/$s.jpg"); done
  montage "${f[@]}" -crop 1104x766+38+8 +repage -resize 800x -tile 2x -geometry +4+4 -background '#c00' "$OUT/sheet-$n.jpg"; }
auto() { local all=() i=0 k; for k in "$OUT"/*.jpg; do k=$(basename $k .jpg); case $k in sheet*) ;; *) all+=($k);; esac; done
  while [ $i -lt ${#all[@]} ]; do sheet $((i/4+1)) "${all[@]:$i:4}"; i=$((i+4)); done; }
alice() { click 85 105; click 280 295; sleep 0.8; scroll 800 400 ${1:-0}; }
grp() { click 280 225; sleep 0.8; }
fixtures; display 1280x800; start c; mkdir -p /tmp/send
alice; click 580 62; sleep 1.2; shot a-profile; scroll 800 500 20; shot b-profile-end
alice; click 1104 62; shot c-more; key Escape
alice; click 1064 62; sleep 1; text "photo"; sleep 1; shot d-chatsearch
alice; click 1024 62; sleep 2; shot e-call; wmctrl -lG
grp; shot f-group; click 580 62; sleep 1.2; shot g-groupprofile; scroll 800 500 20; shot h-groupprofile-end

auto
