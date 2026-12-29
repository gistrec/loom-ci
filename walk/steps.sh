# The commands of a step file, besides those of lib.sh. Every step file has to start with: step "Start the app"
STEP=; STEP_OK=true
close() {
  [ -n "$STEP" ] || return 0
  alive || { STEP_OK=false; say "  the app is not running"; }
  STEP="$STEP" OK=$STEP_OK python3 -c 'import json, os; print(json.dumps({"name": os.environ["STEP"], "ok": os.environ["OK"] == "true"}))' >> "$OUT/steps.jsonl"
  [ $STEP_OK = true ] && say "$STEP: ok" || say "$STEP: failed"
}
step() { close; STEP=$1; STEP_OK=true; echo "--- $STEP"; }
finish() { close; stop; touch "$OUT/done"; }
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
focused() { local w; w=$(win) && [ "$(xdotool getactivewindow)" = "$w" ]; }
unfocused() { local w; w=$(win) && [ "$(xdotool getactivewindow)" != "$w" ]; }
hidden() { local w; w=$(win) && xprop -id $w _NET_WM_STATE | grep -q _NET_WM_STATE_HIDDEN; }
rest() { # rest NAME [ROUND] : the round is always $ROUND of the walk, another number is an error. Processor time and memory over SECS (60) seconds in which nobody touches the app; NAME minimised needs a minimised window
  [ "${2:-$ROUND}" = "$ROUND" ] || { say "  rest $1 was called with round $2 in round $ROUND"; STEP_OK=false; return 1; }
  at 1250 790; sleep 8
  local n m ok=true there=true; alive || there=false
  python3 /walk-lib/memory.py ${SECS:-60} > /tmp/memory.json & local reader=$!
  n=$(python3 /walk-lib/cpu.py ${SECS:-60}) || n='{"wall": 0, "cpu": 0, "processes": 0, "counted": {}, "parts": {}, "unread": ["cpu.py ended with an error"]}'
  wait $reader || ok=false; m=$(cat /tmp/memory.json); [ -n "$m" ] || { m=null; ok=false; say "  the memory could not be read"; }
  [[ $n = *'"unread": []'* && $m = *'"unread": []'* ]] || ok=false
  if [ "$1" = minimised ]; then hidden || { ok=false; say "  the window is not minimised"; }; fi
  [ "$(python3 /walk-lib/names.py state)" = off ] || { ok=false; say "  accessibility is not off, it costs processor time of its own"; }
  alive || { ok=false; there=false; }
  say "$(N="$n" M="$m" OK=$ok THERE=$there python3 - "$1" "$ROUND" "$OUT/rest.jsonl" <<'P'
import json, os, sys, time
n, ok, (name, number, file) = json.loads(os.environ["N"]), os.environ["OK"] == "true", sys.argv[1:]
open(file, "a").write(json.dumps({"name": name, "round": int(number), "at": round(time.time()), "ok": ok, "there": os.environ["THERE"] == "true", "memory": json.loads(os.environ["M"]), **n, "unread": n["unread"] + (json.loads(os.environ["M"]) or {"unread": ["the memory could not be read"]})["unread"]}) + "\n")
print(f"rest {name} {number}: {n['cpu']:.2f} s of processor in {n['wall']:.1f} s, {n['processes']} processes")
if m := json.loads(os.environ["M"]):
    n["unread"] += m["unread"]
    print(f"    memory: {m['median']} MB in the middle, {m['highest']} MB at most, {m['looks']} looks of {m['look_ms']} ms")
for name, number in n["counted"].items():
    print(f"    {name}: {n['parts'][name]:.2f} s, {number} processes counted")
if n["cpu"] - sum(n["parts"].values()) > 0.05 + 0.02 * sum(n["counted"].values()):
    print(f"    without a name, by processes that lived between two looks: {n['cpu'] - sum(n['parts'].values()):.2f} s")
for one in n["unread"]:
    print(f"    COULD NOT BE READ: {one}")
P
)"
  [ $ok = true ] || STEP_OK=false; }
fixtures; display ${SCREEN:-1280x800}
