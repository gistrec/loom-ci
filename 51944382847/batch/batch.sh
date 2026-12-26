fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 700 738; text "draft stays"; click 280 155; sleep 1; shot a-draft; stop; start a; shot b-restart; click 280 155; sleep 1; shot c-draftback
click 1108 738; sleep 1; key ctrl+w; sleep 2; shot d-ctrlw; wmctrl -lG; alive && echo alive; start a; hold 1108 738 3; sleep 2; shot e-voice; alice; hold 1108 738 4; sleep 2; shot f-voice2; click 1108 738; sleep 1; shot g-toggle

auto
