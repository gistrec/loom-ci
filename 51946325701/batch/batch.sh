fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 560; choose /tmp/send/photo.jpg; sleep 3; hover 590 400 1; click 677 464; sleep 3; shot a-crop; drag 250 150 400 250; shot b-cropped; key Return; sleep 5; shot c-after; hover 590 400 1; click 704 464; sleep 3; click 725 698; sleep 1; text Hello; sleep 1; shot d-text; click 791 698; sleep 8; shot e-aftertext

auto
