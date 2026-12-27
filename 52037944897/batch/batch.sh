fixtures; pgrep Xvfb >/dev/null || display 1280x800
SIDE=try
# The commands of a step file, besides those of lib.sh. Every step file has to start with: step "Start the app"
STEP=; STEP_OK=true
say() { echo "[$SIDE] $*" >> "$OUT/walk.txt"; echo "$*"; }
close() {
  [ -n "$STEP" ] || return 0
  alive || { STEP_OK=false; say "  the app is not running"; }
  STEP="$STEP" OK=$STEP_OK python3 -c 'import json, os; print(json.dumps({"name": os.environ["STEP"], "ok": os.environ["OK"] == "true"}))' >> "$OUT/steps.jsonl"
  [ $STEP_OK = true ] && say "$STEP: ok" || say "$STEP: failed"
}
step() { close; STEP=$1; STEP_OK=true; echo "--- $STEP"; }
finish() { close; touch "$OUT/done"; }
check() { local what=$1; shift; if "$@"; then say "  $what: yes"; else say "  $what: NO"; STEP_OK=false; fi; }
note() { say "  $*"; }
pic() { shot "$1" >/dev/null; echo "$1" >> "$OUT/pictures.txt"; say "  picture $1"; } # pic NAME
begin() { start "$@"; win >/dev/null && touch "$OUT/started"; check "the window is there" win; } # begin ROOT [args]
crop() { import -window root -crop "$3x$4+$1+$2" +repage "$5"; } # crop X Y W H FILE
states() { # states X Y W H [SHOTS] [PAUSE] : how many different pictures this area shows
  local i; for i in $(seq ${5:-6}); do import -window root -crop "$3x$4+$1+$2" +repage rgb:- | md5sum; sleep ${6:-0.3}; done | sort -u | wc -l; }
moves() { local n; n=$(states "${@:2}"); note "$1: $n different pictures of the area $2,$3 $4x$5"; [ "$n" -gt 1 ]; } # moves WHAT X Y W H [SHOTS] [PAUSE]
still() { local n; n=$(states "${@:2}"); note "$1: $n different pictures of the area $2,$3 $4x$5"; [ "$n" -eq 1 ]; }
film() { # film NAME X Y W H SECONDS COMMAND... : records an area while the command runs, ten pictures a second in one sheet
  local n=$1 area="$4x$5" at="$2,$3" t=$6; shift 6
  ffmpeg -loglevel error -y -f x11grab -framerate 10 -video_size $area -i "$DISPLAY+$at" -t $t -c:v libx264 -qp 0 -preset ultrafast /tmp/film.mkv </dev/null & local pid=$!
  sleep 0.5; "$@"; wait $pid
  ffmpeg -loglevel error -y -i /tmp/film.mkv -vf "scale=360:-2,tile=5x$(( (t * 10 + 4) / 5 )):padding=4:color=red" -frames:v 1 -q:v 3 "$OUT/$n.jpg" </dev/null
  echo "$n" >> "$OUT/pictures.txt"; say "  picture $n: $t seconds, ten pictures a second"; }
press() { at $1 $2; xdotool mousedown 1; sleep ${3:-0.06}; xdotool mouseup 1; } # a click without a pause after it
other() { # another window takes the focus
  pgrep -x xmessage >/dev/null || { xmessage -geometry 160x60+1110+20 "Another window" & sleep 1; }
  xdotool search --name '^xmessage$' windowactivate --sync; sleep 0.3; }
light() { # light X Y : the point is almost white
  import -window root -crop "1x1+$1+$2" +repage rgb:- | od -An -tu1 | awk '{exit !($1 > 235 && $2 > 235 && $3 > 235)}'; }
dark() { ! light "$@"; }
area() { import -window root -crop "$3x$4+$1+$2" +repage rgb:- | md5sum; } # area X Y W H : one number for what it shows
colours() { import -window root -crop "$3x$4+$1+$2" +repage png:- | identify -format '%k' -; } # colours X Y W H
drawn() { local n; n=$(colours "${@:2}"); note "$1: $n colours in the area $2,$3 $4x$5"; [ "$n" -gt 20 ]; } # drawn WHAT X Y W H
zoom() { import -window root -crop "$4x$5+$2+$3" +repage /tmp/zoom.png; convert /tmp/zoom.png -scale 400% -quality 90 "$OUT/$1.jpg"; echo "$1" >> "$OUT/pictures.txt"; say "  picture $1, four times larger"; } # zoom NAME X Y W H
focused() { [ "$(xdotool getactivewindow)" = "$(win)" ]; }
unfocused() { ! focused; }
hidden() { xprop -id "$(xdotool search --name '^Telegram$' | tail -1)" _NET_WM_STATE | grep -q _NET_WM_STATE_HIDDEN; }
rest() { # rest NAME ROUND : processor time over 60 seconds in which nobody touches the app; NAME minimised needs a minimised window
  at 1250 790; sleep 8
  local n ok=true; n=$(python3 /walk-lib/cpu.py 60)
  if [ "$1" = minimised ]; then hidden || { ok=false; say "  the window is not minimised"; }; fi
  alive || ok=false
  say "$(N="$n" OK=$ok python3 - "$1" "$2" "$OUT/rest.jsonl" <<'P'
import json, os, sys
n, ok, (name, number, file) = json.loads(os.environ["N"]), os.environ["OK"] == "true", sys.argv[1:]
parts = n.pop("parts")
open(file, "a").write(json.dumps({"name": name, "round": int(number), "ok": ok, **n}) + "\n")
print(f"rest {name} {number}: {n['cpu']:.2f} s of processor in {n['wall']:.1f} s, {n['processes']} processes")
print("    " + ", ".join(f"{part} {value:.2f}" for part, value in parts.items()))
P
)"
  [ $ok = true ] || STEP_OK=false; }
rest() { note "rest $*"; }
# Three short files: a tall and a wide video with sound of their own, and a song.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=$2:d=2 -t 2 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip mandelbrot=s=360x640:r=25 880 tall; clip testsrc2=s=640x360:r=25 440 wide
ffmpeg -loglevel error -y -f lavfi -i sine=f=330:d=3 -c:a aac /tmp/send/tune.m4a

dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; sleep 1.5; choose $1; check "the file dialog is closed" closed; }
story() { WARM=9 start a; alice; click 402 53; click 474 74; sleep 3; } # a new story, after a new start of the app
add() { click 435 706; click 505 704; give $1; sleep 6; } # Choose Files
song() { click 621 705; give /tmp/send/tune.m4a; sleep 5; pic $1; click 743 707; sleep 1; }
has() { ffprobe -v error -show_entries stream=codec_type "$1" | grep -q "codec_type=$2"; }
save() { # save PICTURE FILE : the arrow in the corner, then the file is read
  click 733 82; check "the story is drawn into a file" dialog 420; sleep 1.5; key ctrl+a; text $2; pic $1; key Return; check "the file dialog is closed" closed; sleep 3
  check "the film has a picture" has $2 video; check "the film has sound" has $2 audio
  note "$(ffprobe -v error -show_entries stream=codec_type,width,height,duration,nb_frames -of compact $2 | tr '\n' ' ')"
  note "pictures $(ffmpeg -loglevel error -i $2 -map 0:v -f md5 - </dev/null), sound $(ffmpeg -loglevel error -i $2 -map 0:a -f md5 - </dev/null)"
  ffmpeg -loglevel error -y -ss 1 -i $2 -frames:v 1 /tmp/still.png </dev/null; note "colours of the picture after one second: $(identify -format '%k %wx%h' /tmp/still.png)"; }

step "Start the app with the sample account"
WARM=28 begin a
step "Cut a video in a chat and send it"
WARM=9 start a; alice; pic 01-chat
click 460 738; click 540 560; give /tmp/send/video.mp4; sleep 4; pic 02-send; hover 590 400; click 696 478; sleep 4; pic 03-cut
step "New story: a video with a song"
story; add /tmp/send/tall.mp4; pic 10-video; check "the video plays" moves "the video" 410 60 330 290; song 11-song
click 655 84; check "the video plays with the song" moves "the video" 410 60 330 290; pic 12-plays
step "Save the video with the song"
save 13-save /tmp/video-song.mp4; pic 14-saved
step "New story: two videos in one picture"
story; click 693 85; click 730 130; sleep 1; add /tmp/send/tall.mp4; add /tmp/send/wide.mp4; pic 20-tiles; click 590 630; sleep 15; pic 21-collage
check "the upper video plays" moves "the upper video" 410 60 330 290; check "the lower video plays" moves "the lower video" 410 370 330 190
step "Give the two videos a song"
song 22-song; click 655 84; check "the upper video plays" moves "the upper video" 410 60 330 290; pic 23-plays
step "Save the two videos with the song"
save 24-save /tmp/collage-song.mp4; pic 25-saved
step "New story: a photo with a song"
story; add /tmp/send/photo.jpg; sleep 6; pic 30-photo; song 31-song; click 695 84; check "the song plays" moves "the mark on the song" 410 585 330 45; pic 32-plays
step "Save the photo with the song"
save 33-save /tmp/photo-song.mp4; pic 34-saved

# Processor time at rest, in the group Message Lab: Alice's chat has animations of its own that would hide a difference.
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }
step "Open the group Message Lab in a new account and wait until it is quiet"
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; WARM=20 start c; click 280 155; sleep 10; pic 40-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
done
pic 41-end
finish
cat $OUT/walk.txt; sleep 1

auto
