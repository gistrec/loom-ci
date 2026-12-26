fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; rclick 280 295; click 372 310; sleep 3; shot a-window; wmctrl -lG; W=$(xdotool getactivewindow); xdotool windowmove $W 600 60; sleep 1; text "in window"; shot b-typed; key Return; sleep 1; shot c-sent; eval $(xdotool getwindowgeometry --shell $W); click $((X+WIDTH-90)) $((Y+HEIGHT-30)); sleep 2; shot d-emoji; key Escape; click $((X+WIDTH-40)) $((Y+30)); sleep 1; shot e-menu; key Escape; click $((X+100)) $((Y+30)); sleep 2; shot f-info; key Escape; key Escape; wmctrl -lG; shot g-esc; xdotool windowactivate $W; key ctrl+w; sleep 1; wmctrl -lG; shot h-ctrlw; alive && echo ALIVE

auto
