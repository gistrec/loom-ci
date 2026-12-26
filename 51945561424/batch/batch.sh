fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; ls -la /tmp | head -30; df -h /tmp | tail -1; alice; click 460 738; click 540 560; choose /tmp/send/photo.jpg; sleep 3; hover 590 400 1; click 723 478; sleep 3; shot a-draw; drag 400 200 500 300; sleep 1; shot b-drawn; touch /tmp/mark; click 787 685; sleep 1; shot c-1s; sleep 2; shot d-3s; sleep 5; shot e-8s; find /tmp /root /tmp/home -newer /tmp/mark -type f 2>/dev/null | grep -v "/proc" | head -40; ps -eo pid,ppid,comm,args | grep -iv "ps -eo" | tail -25 | cut -c1-160
hover 590 400 1; shot f-window

auto
