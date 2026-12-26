fixtures; pgrep Xvfb >/dev/null || display 1280x800
start g4; alice; click 1058 738; sleep 1.5; click 800 295; text heart; sleep 1; shot a-search
click 910 675; sleep 1; shot b-stickers; click 965 675; sleep 1; shot c-gifs; key Escape
click 700 738; text "one two"; key ctrl+a; rclick 560 738; shot d-field-menu; key Escape
key ctrl+b; shot e-bold; key Return; sleep 1; shot f-sent; key Up; shot g-edit-last; key Escape

auto
