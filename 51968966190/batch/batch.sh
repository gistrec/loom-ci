fixtures; pgrep Xvfb >/dev/null || display 1280x800
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start m; WARM=9; start m; click 280 155; sleep 2; shot a-chat; convert $OUT/a-chat.jpg -crop 260x100+470+610 +repage -scale 400% $OUT/z.jpg
rclick 560 668; sleep 1; shot b-menu

auto
