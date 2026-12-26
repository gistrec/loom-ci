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
fixtures; display ${SCREEN:-1280x800}
# The group Message Lab of the made-up account has a message with the reactions thumbs up and fire. Their picture is photo.png of the sample folder.
export TG_OFFLINE_SEED_MESSAGES=1
mkdir -p /tmp/empty
look() { zoom "$1" 470 610 260 100; check "the first reaction shows something" drawn "the place of the first emoji" 500 677 22 20; check "the second reaction shows something" drawn "the place of the second emoji" 576 677 20 20; }

step "Start the app with the sample account and an empty sample folder, so that the pictures of the reactions never arrive"
export SAMPLE=/tmp/empty; WARM=28 begin a
step "Open the group Message Lab"
WARM=9 start a; click 280 155; sleep 3; pic 01-message-lab
step "Look at the two reactions under the last message"
look 02-reactions
step "Look again after ten seconds"
sleep 10; look 03-after-ten-seconds
step "Switch to another chat and back"
click 280 225; sleep 2; click 280 155; sleep 2; at 900 300; look 04-back
step "Click the first reaction to make it mine"
click 505 687; sleep 1.5; at 900 300; sleep 0.5; pic 05-clicked; zoom 06-clicked 470 610 260 100
check "the reaction shows something" drawn "the place of the emoji" 500 677 22 20
step "Scroll to the first messages and rest the pointer on a link"
scroll 800 400 -60; sleep 1; at 691 209; sleep 2.5; pic 07-link
step "Start with the night theme"
stop; WARM=9 start a --night; click 280 225; sleep 1; click 280 155; sleep 3; pic 08-night
step "Start with the picture in the sample folder, open the group and wait"
export SAMPLE=/tmp/fix; WARM=28 start b; WARM=9 start b; film 09-picture-arrives 470 610 260 100 8 press 280 155; sleep 5; at 900 300; pic 10-with-picture
check "the first reaction shows something" drawn "the place of the first emoji" 500 677 22 20
finish; cat $OUT/walk.txt

auto
