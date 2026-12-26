fixtures; pgrep Xvfb >/dev/null || display 1280x800
cp /tmp/send/song.m4a /tmp/send/second-track.m4a; WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 616; sleep 2; xdotool key ctrl+l; sleep 0.5; xdotool type --delay 30 -- "/tmp/send/"; sleep 1; xdotool key Return; sleep 1; xdotool key ctrl+a; sleep 0.5; shot a-dialog; xdotool key Return; sleep 4; shot b-many; key Return; sleep 4; shot c-sent
alice; click 460 738; click 540 560; choose /tmp/send/photo.jpg; sleep 3; hover 590 400 1; click 704 464; sleep 3; click 675 698; sleep 2; shot d-text; text Hello; sleep 1; shot e-typed; click 791 698; sleep 10; shot f-saved; key Return; sleep 3; shot g-sent

auto
