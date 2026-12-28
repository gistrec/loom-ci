# Sourced by every batch. The app runs without a network, in the made-up account of --sample.
export DISPLAY=:99 HOME=/tmp/home XDG_RUNTIME_DIR=/tmp/run LANG=C.UTF-8 PULSE_SERVER=unix:/tmp/run/pulse/native DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/run/bus XDG_CURRENT_DESKTOP=X-Test XDG_SESSION_TYPE=x11
mkdir -p $HOME $XDG_RUNTIME_DIR; chmod 700 $XDG_RUNTIME_DIR
: "${OUT:=/walk/out/none}"; mkdir -p "$OUT"
PAUSE=0.8
say() { echo "[${SIDE:-}] $*" >> "$OUT/walk.txt"; echo "$*"; }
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
  stop || { echo "the app was not started, because something of the last start still runs" | tee -a "$OUT/refused.txt"; say "  NOT STARTED: something of the last start still runs"; return 1; }
  local w root=$1; shift
  touch /tmp/app.log; echo "=== start $root $*" >> /tmp/app.log
  (echo 0 > /app-cgroup/cgroup.procs; cd /tmp && exec setsid /app/Telegram/Telegram --root /tmp/roots/$root --sample ${SAMPLE:-/tmp/fix} --size ${SIZE:-1100x740} "$@" >>/tmp/app.log 2>&1) &
  OPENED=
  for i in $(seq 60); do sleep 1; w=$(WAITING=1 win) && OPENED="$(pgrep -o -x Telegram.bin) $w" && break; done
  sleep ${WARM:-6}; place
}
win() { # the id of the main window, also of a minimised one. Its title is that of the open chat, so only the process says whose it is
  # It is the one that the app opened at its start. The media viewer and others are named windows of their own beside it. The reason of an error goes to walk.txt, a caller reads only the id.
  local pid w about class='"(telegram|org\.telegram\.(loom\.)?desktop)"' found= many=0
  pid=$(pgrep -o -x Telegram.bin) # a helper has this name too until it runs its own program
  [ -n "$pid" ] || { no_win "the app is not running"; return 1; }
  for w in $(xprop -root _NET_CLIENT_LIST | grep -oE '0x[0-9a-f]+'); do # pop-ups that the window manager leaves alone are not in this list
    about=$(xprop -id $w _NET_WM_PID WM_CLASS WM_TRANSIENT_FOR _NET_WM_WINDOW_TYPE WM_NAME 2>/dev/null) || continue
    if grep -q '^_NET_WM_PID(' <<< "$about"; then grep -qE "^_NET_WM_PID\(CARDINAL\) = $pid$" <<< "$about" || continue
    else grep -qE "^WM_CLASS\(STRING\) = .*$class" <<< "$about" || continue; fi
    # A dialog has an owner or a type of its own, a viewer without a frame has no name at all.
    grep -qE '^WM_TRANSIENT_FOR\(|^_NET_WM_WINDOW_TYPE\(ATOM\) = .*_(DIALOG|UTILITY|NOTIFICATION|SPLASH|TOOLTIP|MENU|DND)|^WM_NAME: ' <<< "$about" && continue
    found="$found $((w))"; many=$((many + 1))
  done
  if [[ ${OPENED:-} = "$pid "* ]]; then
    [[ "$found " = *" ${OPENED#* } "* ]] || { no_win "the one that the app opened at its start, ${OPENED#* }, is gone:$found"; return 1; }
    echo ${OPENED#* }; return
  fi
  [ $many = 1 ] || { no_win "$many main windows instead of one:$found"; return 1; }
  echo $found; }
no_win() { [ -n "${WAITING:-}" ] || say "  NO MAIN WINDOW: $1" >&2; }
place() { local w; w=$(win) && xdotool windowactivate --sync $w windowmove $w ${X:-40} ${Y:-30}; sleep 0.3; }
stop() {
  pkill -x Telegram.bin 2>/dev/null
  local i; for i in 1 2 3 4 5 6; do alive || break; sleep 0.5; done
  alive && { pkill -9 -x Telegram.bin; sleep 0.5; }
  empty; }
vacant() { grep -qx 'populated 0' /app-cgroup/cgroup.events; }
until_vacant() { local i; for i in $(seq 20); do vacant && return 0; sleep 0.25; done; return 1; }
empty() { # nothing the app has started may go on into the next start: names what outlives it by five seconds and ends it
  until_vacant && return 0
  local pid name parent command
  for pid in $(cat /app-cgroup/cgroup.procs); do
    { name=$(cat /proc/$pid/comm) && parent=$(ps -o ppid= -p $pid) && command=$(tr '\0' ' ' < /proc/$pid/cmdline | cut -c1-200); } 2>/dev/null || continue
    echo "$name, started by $(cat /proc/${parent// /}/comm 2>/dev/null || echo nobody that is left): ${command:-no command}" >> "$OUT/outlived.txt"
    say "  OUTLIVED THE APP: $(tail -1 "$OUT/outlived.txt")"
  done
  echo 1 > /app-cgroup/cgroup.kill
  until_vacant; }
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
# Elements are found by role and text, never at a fixed place, and the mouse clicks their middle. A step file calls "names on" first.
# An app that has once seen accessibility on costs more processor time: before rest call "names off" and start it again.
names() { # names on|off|state|tree|el|gone ... : see names.py. In the main window, or in the window whose id stands in WINDOW
  local id=${WINDOW:-}; case $1 in on|off|state) ;; *) [ -n "$id" ] || id=$(win) || return 1;; esac
  WINDOW=$id python3 /walk-lib/names.py "$@"; }
mid() { echo $(( $1 + $3 / 2 )) $(( $2 + $4 / 2 )); } # mid X Y W H : its middle
el() { names el "$@"; } # el ROLE TEXT [N] : X Y W H, once it is there. A|B is either text, A* a text that starts with A
gone() { names gone "$@"; } # gone ROLE TEXT : it is not there any more
spot() { local spot_box; if spot_box=$(el "${@:2}"); then printf -v "$1" %s "$(mid $spot_box)"; else check "there is $2 \"$3\"" false; return 1; fi; } # spot VARIABLE ROLE TEXT [N] : keeps the middle, for a click that may not wait
tap() { local tap_at; spot tap_at "$@" && click $tap_at; } # tap ROLE TEXT [N]
rtap() { local tap_at; spot tap_at "$@" && rclick $tap_at; }
over() { local tap_at; spot tap_at "$@" && hover $tap_at; }
open_chats() { # open_chats NAME... : one after the other. Turns accessibility on only meanwhile, unless it is on. Uses none of the names above, which a step file may define anew
  local name box was id code=0
  id=$(win) && was=$(python3 /walk-lib/names.py state) || { check "chats can be opened" false; return 1; }
  [ "$was" = on ] || python3 /walk-lib/names.py on
  for name; do
    box=$(WINDOW=$id python3 /walk-lib/names.py el "push button" "$name, *") || { check "there is the chat $name" false; code=1; break; }
    set -- $box; click $(($1 + $3 / 2)) $(($2 + $4 / 2))
  done
  [ "$was" = on ] || python3 /walk-lib/names.py off
  sleep 0.8; return $code; }
alice() { [ $# = 0 ] || { check "alice takes no number, it does not scroll" false; return 1; }; open_chats "Lab Channel" "Alice Cooper"; } # from another chat, so that it opens anew
grp() { open_chats "Lab Group"; }

item() { rclick $1 $2; click $3 $4; }
choose() { sleep 2; xdotool key ctrl+l; sleep 0.5; xdotool type --delay 30 -- "$1"; sleep 0.5; xdotool key Return; sleep 3; } # path in the GTK file dialog
