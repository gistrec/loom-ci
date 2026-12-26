fixtures; pgrep Xvfb >/dev/null || display 1280x800
export TG_RTL_INTERFACE=1; WARM=28 start r; WARM=9; start r; shot a-main; click 890 155; sleep 1; shot b-chat; click 890 295; sleep 1; shot c-alice; rclick 890 295; shot d-menu; key Escape; click 800 730; sleep 1; shot e-tab1; click 750 730; sleep 1; shot f-tab2; rclick 500 500; shot g-msgmenu; key Escape

auto
