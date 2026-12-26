fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 560; choose /tmp/send/photo.jpg; sleep 2; hover 590 400 1; click 696 478; sleep 3; shot a-crop; wmctrl -lG; drag 400 200 500 300; shot b-cropped; key Return; sleep 2; shot c-aftercrop
hover 590 400 1; click 723 478; sleep 3; shot d-draw; drag 500 300 700 400; shot e-drawn; key Return; sleep 2; shot f-afterdraw; hover 590 400 1; click 717 515; sleep 3; shot g-sent; wmctrl -lG

auto
