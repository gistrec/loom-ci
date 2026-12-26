fixtures; pgrep Xvfb >/dev/null || display 1280x800
SIDE=try
# Sourced by every batch. The app runs without a network, in the made-up account of --sample.
export DISPLAY=:99 HOME=/tmp/home XDG_RUNTIME_DIR=/tmp/run LANG=C.UTF-8 PULSE_SERVER=unix:/tmp/run/pulse/native DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/run/bus XDG_CURRENT_DESKTOP=X-Test XDG_SESSION_TYPE=x11
mkdir -p $HOME $XDG_RUNTIME_DIR; chmod 700 $XDG_RUNTIME_DIR
PAUSE=0.8
fixtures() {
  [ -f /tmp/fix/photo.jpg ] && return
  mkdir -p /tmp/fix /tmp/send; cd /tmp/fix
  ffmpeg -loglevel error -y -f lavfi -i testsrc2=s=1280x720:d=1 -frames:v 1 photo.jpg
  ffmpeg -loglevel error -y -f lavfi -i mandelbrot=s=1280x720 -frames:v 1 photo.png
  ffmpeg -loglevel error -y -f lavfi -i testsrc=s=640x360:d=20:r=25 -f lavfi -i sine=f=440:d=20 -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest -movflags +faststart video.mp4
  ffmpeg -loglevel error -y -f lavfi -i testsrc2=s=400x400:d=2:r=25,drawbox=c=magenta:t=14 -c:v libx264 -pix_fmt yuv420p -an -movflags +faststart animation.mp4
  ffmpeg -loglevel error -y -f lavfi -i sine=f=330:d=20 -c:a aac audio.m4a
  printf '%%!PS\n/Helvetica findfont 40 scalefont setfont 72 700 moveto (Quarterly Report) show showpage\n' | gs -q -sDEVICE=pdfwrite -o document.pdf -
  cp "$(find /app/Telegram -name '*.tgs' | sort | head -1)" sticker.tgs
  cp photo.jpg photo.png video.mp4 /tmp/send/; cp audio.m4a "/tmp/send/song.m4a"; cp document.pdf /tmp/send/report.pdf; echo hello > /tmp/send/notes.txt
  ffmpeg -loglevel error -y -i animation.mp4 /tmp/send/anim.gif
}
display() { # display [WxH]
  local size=${1:-1280x800}
  pkill openbox; pkill Xvfb; sleep 0.5; rm -f /tmp/.X99-lock
  Xvfb :99 -screen 0 ${size}x24 >/tmp/xvfb.log 2>&1 & sleep 1.5
  openbox >/tmp/openbox.log 2>&1 & sleep 0.5
  if ! pgrep -f 'dbus-daemon --session' >/dev/null; then
    dbus-daemon --session --address=$DBUS_SESSION_BUS_ADDRESS --fork >/dev/null 2>&1 </dev/null
    mkdir -p $HOME/.config/xdg-desktop-portal; printf '[preferred]\ndefault=gtk\n' > $HOME/.config/xdg-desktop-portal/portals.conf
    printf '' | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1 &
    dunst >/tmp/dunst.log 2>&1 &
    for p in /usr/libexec/xdg-desktop-portal-gtk /usr/libexec/xdg-desktop-portal; do $p >/tmp/$(basename $p).log 2>&1 & sleep 1; done
  fi
  pgrep pulseaudio >/dev/null || pulseaudio --start --exit-idle-time=-1 --load="module-null-sink sink_name=out" >/dev/null 2>&1
}
start() { # start ROOT [args]
  stop; local root=$1; shift
  touch /tmp/app.log; echo "=== start $root $*" >> /tmp/app.log
  (cd /tmp && exec setsid /app/Telegram/Telegram --root /tmp/roots/$root --sample ${SAMPLE:-/tmp/fix} --size ${SIZE:-1100x740} "$@" >>/tmp/app.log 2>&1) &
  for i in $(seq 60); do sleep 1; win >/dev/null && break; done
  sleep ${WARM:-6}; place
}
win() { xdotool search --onlyvisible --name '^Telegram$' 2>/dev/null | tail -1 | grep .; }
place() { local w; w=$(win) && xdotool windowactivate --sync $w windowmove $w ${X:-40} ${Y:-30}; sleep 0.3; }
stop() { pkill -x Telegram.bin 2>/dev/null; for i in 1 2 3 4 5 6; do alive || return 0; sleep 0.5; done; pkill -9 -x Telegram.bin; sleep 0.5; }
alive() { pgrep -x Telegram.bin >/dev/null; }
at() { xdotool mousemove $1 $2; sleep 0.12; }
click() { at $1 $2; xdotool mousedown 1; sleep 0.06; xdotool mouseup 1; sleep $PAUSE; }
rclick() { at $1 $2; xdotool mousedown 3; sleep 0.06; xdotool mouseup 3; sleep $PAUSE; }
mclick() { at $1 $2; xdotool click 2; sleep $PAUSE; }
dbl() { at $1 $2; xdotool click --repeat 2 --delay 90 1; sleep $PAUSE; }
hover() { at $1 $2; sleep ${3:-0.8}; }
drag() { at $1 $2; xdotool mousedown 1; sleep 0.25; local i; for i in 1 2 3 4 5 6 7 8; do xdotool mousemove $(( $1 + ($3-$1)*i/8 )) $(( $2 + ($4-$2)*i/8 )); sleep 0.07; done; [ -n "$5" ] && shot "$5"; sleep 0.3; xdotool mouseup 1; sleep $PAUSE; }
hold() { at $1 $2; xdotool mousedown 1; sleep $3; xdotool mouseup 1; sleep $PAUSE; }
scroll() { [ ${3:-0} -eq 0 ] && return; at $1 $2; local b=5 n=$3; [ $n -lt 0 ] && b=4 && n=$((-n)); xdotool click --repeat $n --delay 40 $b; sleep $PAUSE; }
key() { xdotool key --clearmodifiers "$@"; sleep $PAUSE; }
text() { xdotool type --delay 40 -- "$1"; sleep $PAUSE; }
paste() { printf '%s' "$1" | xclip -selection clipboard -i >/dev/null 2>&1; sleep 0.2; key ctrl+v; }
shot() { import -window root "$OUT/$1.png" 2>/dev/null; convert "$OUT/$1.png" -quality 82 "$OUT/$1.jpg"; rm -f "$OUT/$1.png"; alive && echo "shot $1" || echo "shot $1  *** APP NOT RUNNING"; }

export TG_OFFLINE_SEED_TABS=1
sheet() { # sheet NAME shot... : 2 columns, the window only
  local n=$1; shift; local f=(); local s; for s in "$@"; do f+=("$OUT/$s.jpg"); done
  montage "${f[@]}" -crop 1104x766+38+8 +repage -resize 800x -tile 2x -geometry +4+4 -background '#c00' "$OUT/sheet-$n.jpg"; }
auto() { local all=() i=0 k; for k in "$OUT"/*.jpg; do k=$(basename $k .jpg); case $k in sheet*) ;; *) all+=($k);; esac; done
  while [ $i -lt ${#all[@]} ]; do sheet $((i/4+1)) "${all[@]:$i:4}"; i=$((i+4)); done; }
alice() { click 280 155; click 280 295; sleep 0.8; scroll 800 400 ${1:-0}; }
grp() { click 280 225; sleep 0.8; }

item() { rclick $1 $2; click $3 $4; }
choose() { sleep 2; xdotool key ctrl+l; sleep 0.5; xdotool type --delay 30 -- "$1"; sleep 0.5; xdotool key Return; sleep 3; } # path in the GTK file dialog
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
  local n ok=true; n=$(python3 /tmp/cpu.py 20)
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
fixtures; display ${SCREEN:-1280x800}
cat > /tmp/cpu.py <<'PY'
#!/usr/bin/env python3
"""usage: cpu.py SECONDS   processor time of the app and its helpers over this time, without touching the app"""
import json, os, sys, time

TICKS = os.sysconf("SC_CLK_TCK")


def used():
    names = {}
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if not os.readlink(f"/proc/{pid}/exe").startswith("/app/"):
                continue
            name, fields = open(f"/proc/{pid}/stat").read().split("(", 1)[1].rsplit(")", 1)
        except OSError:
            continue
        time_used, count = names.get(name, (0, 0))
        names[name] = time_used + sum(map(int, fields.split()[11:15])), count + 1  # utime stime, and the same of ended children
    return names


planned = float(sys.argv[1])
start, before = time.monotonic(), used()
time.sleep(planned)
after, wall = used(), time.monotonic() - start
total = lambda names: sum(value for value, _ in names.values())
print(json.dumps({"wall": round(wall, 1), "cpu": round((total(after) - total(before)) / TICKS, 2), "processes": sum(count for _, count in after.values()),
                  "parts": {name: round((value - before.get(name, (0, 0))[0]) / TICKS, 2) for name, (value, _) in sorted(after.items())}}))
PY
A="738 305 114 98"; B="854 305 114 98"   # the two cells of the GIF tab
panel() { click 1058 738; sleep ${1:-1.5}; }
gifs() { click 965 675; sleep ${1:-3}; }
open_() { light 760 640 && light 1060 560; }
shut() { dark 760 640; }
both() { check "the panel is open" open_; check "GIF 1 plays" moves "GIF 1" $A; check "GIF 2 plays" moves "GIF 2" $B; }
# Processor time at rest, in the group Message Lab: Alice's chat has animations of its own that would hide a difference.
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }
step "Open the group Message Lab in a new account and wait until it is quiet"
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; WARM=20 start c; click 280 155; sleep 10; pic 23-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
  panel; [ $round = 1 ] && gifs; rest gif-tab $round; both; pic 24-tab-round-$round
  at 795 600; key Escape; check "the panel is closed" shut; rest panel-closed $round
done
pic 25-end
finish; cat $OUT/walk.txt $OUT/rest.jsonl

auto
