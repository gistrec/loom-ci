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
focused() { [ "$(xdotool getactivewindow)" = "$(win)" ]; }
unfocused() { ! focused; }
fixtures; display ${SCREEN:-1280x800}
# The two saved GIFs of the made-up account play animation.mp4: a moving test picture with a magenta border, 400 x 400.
A="738 305 114 98"; B="854 305 114 98"   # the two cells of the GIF tab
panel() { click 1058 738; sleep ${1:-1.5}; }
gifs() { click 965 675; sleep ${1:-3}; }
open_() { light 760 640 && light 1060 560; }
shut() { dark 760 640; }
both() { check "the panel is open" open_; check "GIF 1 plays" moves "GIF 1" $A; check "GIF 2 plays" moves "GIF 2" $B; }

step "Start the app with the sample account"
WARM=28 begin a
step "Open the chat with Alice Cooper"
WARM=9 start a; alice; pic 01-chat
step "Open the emoji panel and its GIF tab: both GIFs play"
panel; film 02-tab-opens 733 211 352 492 3 press 965 675; sleep 1; pic 03-gif-tab; both
step "The picture stays inside its cell"
check "nothing is drawn beside the cells" still "the panel under the cells" 738 405 330 240
check "nothing is drawn right of the cells" still "the panel right of the cells" 972 305 100 98
step "Give another window the focus: the GIFs play on"
other; check "Telegram has no focus" unfocused; both; pic 04-no-focus
step "Open the GIF tab while the window has no focus"
place; key Escape; sleep 1; panel; press 965 675; other; check "Telegram has no focus" unfocused; sleep 3; both; pic 05-opened-without-focus
step "Go to the emoji tab and back at once"
place; click 850 675; sleep 1; gifs 2; both
step "Go to the emoji tab and back after eight seconds"
click 850 675; sleep 8; film 06-tab-back 733 211 352 492 3 press 965 675; sleep 1; both
step "Close the panel and open it again at once"
key Escape; sleep 0.5; check "the panel is closed" shut; pic 07-closed; panel 3; pic 08-reopened; both
step "Close the panel and open it again after eight seconds"
key Escape; check "the panel is closed" shut; sleep 8; film 09-reopens 733 211 352 492 3 press 1058 738; sleep 1; both
step "Minimise the window for eight seconds and bring it back"
w=$(win); xdotool windowminimize $w; sleep 8; xdotool windowactivate --sync $w; sleep 3; both; pic 10-restored
step "Make the window smaller, open the panel there, and make the window larger again"
xdotool windowsize $w 900 620; sleep 3; pic 11-smaller; click 858 618; sleep 3; pic 12-smaller-panel
xdotool windowsize $w 1100 740; sleep 3; light 760 640 || panel 3; both; pic 13-larger
step "Hold the mouse button on a GIF: the large preview plays"
at 795 354; xdotool mousedown 1; sleep 2; pic 14-preview; check "the preview plays" moves "the middle of the panel" 760 420 300 200; xdotool mouseup 1; sleep 1.5; pic 15-preview-closed; both
step "Open the menu of a GIF"
rclick 795 354; sleep 1; pic 16-menu; key Escape; sleep 1; light 760 640 || panel 3; both
step "Send a playing GIF: it flies into the chat"
old=$(area 200 125 220 60); film 17-flight 432 30 708 740 4 press 795 354; sleep 2; pic 18-sent
check "the panel is closed" shut; check "the chat list has a new first row" [ "$old" != "$(area 200 125 220 60)" ]
step "Send a GIF right after its tab opened"
panel; click 850 675; sleep 1; press 965 675; film 19-flight-early 432 30 708 740 4 press 911 354; sleep 2; pic 20-sent-early; check "the panel is closed" shut
step "Open the GIFs of the profile"
click 545 62; sleep 2; pic 21-profile; scroll 800 500 10; sleep 1; pic 22-profile-media
finish; cat $OUT/walk.txt; cd $OUT; for i in 1 2; do a=(1*.jpg); [ $i = 2 ] && a=(2*.jpg); montage ${a[@]} -crop 1104x766+38+8 +repage -resize 760x -tile 2x -geometry +3+3 all$i.jpg; done

auto
