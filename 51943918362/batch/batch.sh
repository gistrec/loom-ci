fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 560; choose /tmp/send/photo.jpg; shot a-window; click 724 279; shot b-menu; key Escape
click 591 394; sleep 2.5; shot c-editor; wmctrl -lG; click 640 760; sleep 1; shot d-editor2; key Escape; sleep 1; shot e-after
key Escape; sleep 1; shot f-closed
alice; click 460 738; click 540 645; sleep 2; shot g-camera; key Escape; alice; click 460 738; click 540 701; sleep 2; shot h-location; key Escape
alice; click 460 738; click 540 729; sleep 2; shot i-article; text "Title here"; shot j-article-typed; key Escape; sleep 1; shot k-article-esc

auto
