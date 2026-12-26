fixtures; pgrep Xvfb >/dev/null || display 1280x800
export TG_OFFLINE_SEED_STORIES=1; WARM=28 start s; WARM=9; start s; click 258 52; sleep 2.5; shot a-stack; wmctrl -lG; key Escape; sleep 1; shot b-esc; click 165 228; sleep 2.5; shot c-ring; key Right; sleep 1; shot d-next; key Escape; sleep 1; shot e-esc
rclick 280 160; shot f-archive-menu; key Escape; convert $OUT/a-stack.jpg -crop 300x260+130+80 +repage -resize 300% $OUT/z-archive.jpg

auto
