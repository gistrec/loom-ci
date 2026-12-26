fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 560; choose /tmp/send/photo.png; sleep 3; hover 590 400 1; click 704 464; sleep 3; shot a-draw; drag 400 200 500 300; sleep 1; shot b-drawn; touch /tmp/mark; click 791 698; sleep 2; shot c-2s; sleep 5; shot d-7s; sleep 15; shot e-22s; find /tmp /root /tmp/home -newer /tmp/mark -type f 2>/dev/null | grep -v "/proc" | head -40; ls -la /tmp/tg-*; hover 590 400 1; shot f-window

auto
