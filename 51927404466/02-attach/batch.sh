fixtures; pgrep Xvfb >/dev/null || display 1280x800
start g2
for i in "photo 560 /tmp/send/photo.jpg" "film 560 /tmp/send/video.mp4" "gif 560 /tmp/send/anim.gif" "file 616 /tmp/send/report.pdf" "audio 673 /tmp/send/song.m4a"; do
  set -- $i; click 280 395; sleep 1; click 460 738; click 540 $2; choose $3; shot $1-a-window; key Return; sleep 3; shot $1-b-sent
done
click 280 395; click 460 738; shot x-menu; click 540 645; sleep 2; shot y-camera; key Escape
click 460 738; click 540 701; sleep 2; shot z-location; key Escape

auto
