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
film() { # film NAME X Y W H SECONDS COMMAND... : records an area while the command runs. Keeps the recording, and ten pictures a second of it in one sheet. A name can be used once
  local n=$1 area="$4x$5" at="$2,$3" t=$6 raw="/tmp/film-$1.mkv" kept="$OUT/$1.mp4" told pid; shift 6
  (set -C; : > "$raw") 2>/dev/null || { say "  NO SECOND RECORDING $n: the name is taken"; STEP_OK=false; return 1; }
  ffmpeg -loglevel error -y -f x11grab -framerate 30 -video_size $area -i "$DISPLAY+$at" -t $t -c:v libx264 -qp 0 -preset ultrafast "$raw" </dev/null & pid=$!
  sleep 0.5; "$@"; wait $pid && [ -s "$raw" ] || { unfilmed "$n" "ffmpeg could not record the area"; return 1; }
  ffmpeg -loglevel error -y -i "$raw" -vf "fps=10,scale=360:-2,tile=5x$(( (t * 10 + 4) / 5 )):padding=4:color=red" -frames:v 1 -q:v 3 "$OUT/$n.jpg" </dev/null || { unfilmed "$n" "ffmpeg could not make the sheet"; return 1; }
  echo "$n" >> "$OUT/pictures.txt"; say "  picture $n: $t seconds, ten pictures a second"
  # H.264 in 4:2:0 needs an even width and height, so an odd area loses its last row or column. The first recording has the colours of BT.601.
  ffmpeg -loglevel error -y -i "$raw" -vf "crop=trunc(iw/2)*2:trunc(ih/2)*2,scale=in_color_matrix=bt601:out_color_matrix=bt709,format=yuv420p" -fps_mode vfr -c:v libx264 -crf 18 -preset veryfast \
    -colorspace bt709 -color_primaries bt709 -color_trc bt709 -movflags +faststart "$kept" </dev/null && [ -s "$kept" ] || { unfilmed "$n" "ffmpeg could not keep the recording"; return 1; }
  [ "$(bytes "$kept")" -le 10000000 ] || { unfilmed "$n" "it has $(bytes "$kept") bytes, 10 MB are allowed: a smaller area or fewer seconds"; return 1; }
  told=$(ffprobe -v error -count_packets -select_streams v:0 -show_entries stream=nb_read_packets:format=duration -of json "$kept" | python3 -c '
import hashlib, json, sys
name, asked, kept, film = sys.argv[1], int(sys.argv[2]), sys.argv[3], json.load(sys.stdin)
pictures, seconds = int(film["streams"][0]["nb_read_packets"]), round(float(film["format"]["duration"]), 2)
print(f"{pictures} pictures in {seconds} seconds")
if pictures < 27 * asked: sys.exit(1)
open(sys.argv[4], "a").write(json.dumps({"name": name, "sha256": hashlib.sha256(open(kept, "rb").read()).hexdigest(), "seconds": seconds}) + "\n")' "$n" $t "$kept" "$OUT/films.jsonl") || { unfilmed "$n" "it should have 30 pictures a second for $t seconds, it has ${told:-none that can be counted}"; return 1; }
  : > "$raw"; say "  recording $n: $told"; } # the empty file keeps the name taken
unfilmed() { say "  NO RECORDING $1: $2"; STEP_OK=false; rm -f "$OUT/$1.mp4"; }
bytes() { stat -c %s "$1"; }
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
rest() { # rest NAME ROUND : processor time over 60 seconds in which nobody touches the app; NAME minimised needs a minimised window
  at 1250 790; sleep 8
  local n ok=true there=true; alive || there=false
  n=$(python3 /walk-lib/cpu.py 60) || n='{"wall": 0, "cpu": 0, "processes": 0, "counted": {}, "parts": {}, "unread": ["cpu.py ended with an error"]}'
  [[ $n = *'"unread": []'* ]] || ok=false
  if [ "$1" = minimised ]; then hidden || { ok=false; say "  the window is not minimised"; }; fi
  [ "$(python3 /walk-lib/names.py state)" = off ] || { ok=false; say "  accessibility is not off, it costs processor time of its own"; }
  alive || { ok=false; there=false; }
  say "$(N="$n" OK=$ok THERE=$there python3 - "$1" "$2" "$OUT/rest.jsonl" <<'P'
import json, os, sys
n, ok, (name, number, file) = json.loads(os.environ["N"]), os.environ["OK"] == "true", sys.argv[1:]
open(file, "a").write(json.dumps({"name": name, "round": int(number), "ok": ok, "there": os.environ["THERE"] == "true", **n}) + "\n")
print(f"rest {name} {number}: {n['cpu']:.2f} s of processor in {n['wall']:.1f} s, {n['processes']} processes")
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
