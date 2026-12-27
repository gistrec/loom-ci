# Three short files: a tall and a wide video with sound of their own, and a song.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=$2:d=2 -t 2 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip mandelbrot=s=360x640:r=25 880 tall; clip testsrc2=s=640x360:r=25 440 wide
ffmpeg -loglevel error -y -f lavfi -i sine=f=330:d=3 -c:a aac /tmp/send/tune.m4a

dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; dialog 1 || return 0; sleep 1.5; choose $1; check "the file dialog is closed" closed; }
story() { WARM=9 start a; alice; click 402 53; click 474 74; sleep 3; } # a new story, after a new start of the app
attach() { # the row Photo or Video of the menu at the paperclip
  local y; click 460 738; pic 02-menu; for y in 560 585 535 610 510; do click 540 $y; dialog 4 && { note "the row at $y opens it"; return 0; }; key Escape; click 460 738; done; return 1; }
add() { click 435 706; click 505 704; give $1; sleep 6; } # Choose Files
song() { click 621 705; give /tmp/send/tune.m4a; sleep 5; pic $1; click 743 707; sleep 1; }
has() { ffprobe -v error -show_entries stream=codec_type "$1" | grep -q "codec_type=$2"; }
save() { # save PICTURE FILE : the arrow in the corner, then the file is read
  click 733 82; check "the story is drawn into a file" dialog 420; sleep 1.5; key ctrl+a; text $2; pic $1; key Return; check "the file dialog is closed" closed; sleep 3
  check "the film has a picture" has $2 video; check "the film has sound" has $2 audio
  note "$(ffprobe -v error -show_entries stream=codec_type,width,height,duration,nb_frames -of compact $2 | tr '\n' ' ')"
  note "pictures $(ffmpeg -loglevel error -i $2 -map 0:v -f md5 - </dev/null), sound $(ffmpeg -loglevel error -i $2 -map 0:a -f md5 - </dev/null)"
  ffmpeg -loglevel error -y -ss 1 -i $2 -frames:v 1 /tmp/still.png </dev/null; note "colours of the picture after one second: $(identify -format '%k %wx%h' /tmp/still.png)"
  note "brightness of 4 x 8 fields after one second: $(ffmpeg -loglevel error -ss 1 -i $2 -frames:v 1 -vf scale=4:8:flags=area,format=gray -f rawvideo - </dev/null | od -An -v -tu1 | tr -s ' \n' ' ')"; }
twice() { # twice PICTURE FILE : the same story saved again, so that a film can be compared with itself
  save $1 $2-again.mp4; note "likeness of the two films of this build: $(ffmpeg -i $2.mp4 -i $2-again.mp4 -lavfi ssim -f null - 2>&1 </dev/null | grep -o 'All:[0-9.]*')"; }

step "Start the app with the sample account"
WARM=28 begin a
step "Cut a video in a chat and send it"
WARM=9 start a; alice; pic 01-chat
check "the menu opens the file dialog" attach; give /tmp/send/video.mp4; sleep 4; pic 02-send; hover 590 400; click 696 478; sleep 4; drag 948 630 600 630; pic 03-cut; click 786 690; sleep 3; pic 04-shorter
old=$(area 200 125 220 60); key Return; sleep 8; pic 05-sent; check "the chat list has a new first row" [ "$old" != "$(area 200 125 220 60)" ]
step "New story: a video with a song"
story; add /tmp/send/tall.mp4; pic 10-video; check "the video plays" moves "the video" 410 60 330 290 12 0.4; song 11-song
click 655 84; check "the video plays with the song" moves "the video" 410 60 330 290 12 0.4; pic 12-plays
step "Save the video with the song"
save 13-save /tmp/video-song.mp4; pic 14-saved
step "New story: two videos in one picture"
story; click 693 85; click 730 130; sleep 1; add /tmp/send/tall.mp4; add /tmp/send/wide.mp4; pic 20-tiles; click 590 630; sleep 15; pic 21-collage
check "the upper video plays" moves "the upper video" 410 60 330 290 16 1.5; check "the lower video plays" moves "the lower video" 410 370 330 190 16 1.5
step "Give the two videos a song"
song 22-song; click 655 84; check "the upper video plays" moves "the upper video" 410 60 330 290 16 1.5; pic 23-plays
step "Save the two videos with the song"
save 24-save /tmp/collage-song.mp4; twice 26-again /tmp/collage-song
step "New story: a photo with a song"
story; add /tmp/send/photo.jpg; sleep 6; pic 30-photo; song 31-song; click 695 84; check "the song plays" moves "the mark on the song" 410 585 330 45 12 0.4; pic 32-plays
step "Save the photo with the song"
save 33-save /tmp/photo-song.mp4; twice 35-again /tmp/photo-song

# Processor time at rest, in the group Message Lab: Alice's chat has animations of its own that would hide a difference.
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }
step "Open the group Message Lab in a new account and wait until it is quiet"
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; WARM=20 start c; click 280 155; sleep 10; pic 40-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
done
pic 41-end
