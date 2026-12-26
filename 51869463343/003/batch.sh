export TG_OFFLINE_SEED_TABS=1
sheet() { # sheet NAME shot... : 2 columns, the window only
  local n=$1; shift; local f=(); local s; for s in "$@"; do f+=("$OUT/$s.jpg"); done
  montage "${f[@]}" -crop 1104x766+38+8 +repage -resize 800x -tile 2x -geometry +4+4 -background '#c00' "$OUT/sheet-$n.jpg"; }
auto() { local all=() i=0 k; for k in "$OUT"/*.jpg; do k=$(basename $k .jpg); case $k in sheet*) ;; *) all+=($k);; esac; done
  while [ $i -lt ${#all[@]} ]; do sheet $((i/4+1)) "${all[@]:$i:4}"; i=$((i+4)); done; }
export TG_OFFLINE_SEED_ONLINE=1; start a; PAUSE=1.5
click 380 730
click 250 230; shot a-profilecolor; key Escape
click 250 272; shot b-addaccount; key Escape
click 180 160; shot c-editprofile-row
click 280 325; shot d-myprofile
click 250 384; shot e-proxy
click 250 435; scroll 800 500 40; shot f-general-end
click 250 476; shot g-notif; scroll 800 500 40; shot h-notif-end
click 250 517; shot i-privacy; scroll 800 500 40; shot j-privacy-end
click 250 558; shot k-data; scroll 800 500 40; shot l-data-end
click 250 599; shot m-sessions
click 250 640; sleep 1; shot n-appearance; scroll 800 500 40; shot o-appearance-end
scroll 280 500 30
click 250 446; shot p-language
click 250 487; shot q-stickers; scroll 800 500 40; shot r-stickers-end
click 250 528; shot s-folders
click 250 589; shot t-faq; key Escape
click 250 631; shot u-ask; key Escape

auto
