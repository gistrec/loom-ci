fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 1058 738; sleep 1.5; click 909 280; sleep 1; text heart; sleep 1.5; shot a-search; click 770 340; sleep 1; shot b-picked; key Escape; sleep 1; shot c-esc
click 700 738; key ctrl+a; text "/"; sleep 1; shot d-slash; key ctrl+a; text "@"; sleep 1; shot e-at; key ctrl+a; text ":smi"; sleep 1; shot f-colon; key ctrl+a; text '**bold** __it__ `code` ||sp||'; sleep 1; shot g-md; key Return; sleep 1; shot h-sent
click 700 738; text "line"; key shift+Return; text "two"; shot i-lines; key ctrl+z; key ctrl+z; shot j-undo

auto
