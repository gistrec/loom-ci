fixtures; pgrep Xvfb >/dev/null || display 1280x800
WARM=28 start a; WARM=9; start a; alice; click 460 738; click 540 616; choose /tmp/send/notes.txt; shot a-file; key Return; sleep 2; shot b-filesent; click 460 738; click 540 673; sleep 1; click 521 203; choose /tmp/send/song.m4a; shot c-audio; key Return; sleep 2; shot d-audiosent
rclick 1000 690; sleep 0.5; shot e-menu; key Escape; xclip -selection clipboard -t text/uri-list <<< "file:///tmp/send/report.pdf" ; click 700 738; key ctrl+v; sleep 2; shot f-pastefile

auto
