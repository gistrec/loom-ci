# >>> names: finds everything in the app by role and text, over the accessibility bus that screen readers use. The mouse then clicks its middle.
cat > /tmp/names.py <<'P'
"""names.py on|off               turns accessibility on or off for the session
names.py tree                 prints role, text and place of every visible element
names.py el ROLE TEXT [N]     waits for the Nth visible element and prints x, y, width, height. A|B is either text, A* a text that starts with A
names.py gone ROLE TEXT       waits until no such element is visible
WINDOW is the X window, WAIT the seconds to wait"""
import os, re, subprocess, sys, time
import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib

if sys.argv[1] in ("on", "off"):
    Gio.bus_get_sync(Gio.BusType.SESSION).call_sync("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", sys.argv[1] == "on"))), None, 0, -1, None)
    sys.exit()


def run(*command): return subprocess.run(command, capture_output=True, text=True).stdout


def place(node):
    part = node.get_component_iface()
    box = part.get_extents(Atspi.CoordType.WINDOW) if part else None
    return (box.x, box.y, box.width, box.height) if box else (0, 0, 0, 0)


def walk(node):
    yield node
    for index in range(node.get_child_count()):
        child = node.get_child_at_index(index)
        if child: yield from walk(child)


def elements():
    """Every element with a text whose middle lies in the window, with its place on the screen."""
    window = os.environ["WINDOW"]
    info = run("xwininfo", "-id", window)
    left, top, width, height = (int(re.search(rf"{word}: +(-?\d+)", info)[1]) for word in ("Absolute upper-left X", "Absolute upper-left Y", "Width", "Height"))
    known = run("xprop", "-id", window, "_NET_WM_PID", "_NET_WM_NAME")
    pid, title = int(re.search(r"PID\(CARDINAL\) = (\d+)", known)[1]), re.search(r'_NAME\(\w+\) = "(.*)"', known)
    desktop, found = Atspi.get_desktop(0), []
    for app in filter(None, map(desktop.get_child_at_index, range(desktop.get_child_count()))):
        if app.get_process_id() != pid: continue
        app.clear_cache()
        frames = [one for one in map(app.get_child_at_index, range(app.get_child_count())) if one]
        if len(frames) > 1: # the media viewer and others are windows of their own
            frames = [one for one in frames if title and one.get_name() == title[1]]
            if len(frames) != 1: raise LookupError(f"{len(frames)} windows are called {title and title[1]!r}")
        for frame in frames:
            for node in walk(frame):
                x, y, w, h = place(node)
                if node.get_name() and w > 0 and h > 0 and 0 <= x + w // 2 < width and 0 <= y + h // 2 < height:
                    found.append((node.get_role_name(), node.get_name(), left + x, top + y, w, h))
    return found


def fits(text, wanted): return any(text.startswith(one[:-1]) if one.endswith("*") else text == one for one in wanted.split("|"))
def show(found): return [f"  {role} {text[:80]!r} {x} {y} {w} {h}" for role, text, x, y, w, h in found]


if sys.argv[1] == "tree":
    print(*show(elements()), sep="\n")
    sys.exit()
what, role, wanted, number = sys.argv[1], sys.argv[2], sys.argv[3], int((sys.argv[4:] or [1])[0])
until, seen, why = time.time() + float(os.environ.get("WAIT") or 10), [], ""
while True:
    try:
        seen, why = elements(), ""
        match = [one for one in seen if one[0] == role and fits(one[1], wanted)]
        if what == "gone" and not match: sys.exit()
        if what == "el" and len(match) >= number:
            print(*match[number - 1][2:])
            sys.exit()
    except (GLib.Error, LookupError, TypeError) as reason: why = f" ({reason})"
    if time.time() > until: break
    time.sleep(0.2)
print(f"{role} {wanted!r} {number} {'is still there' if what == 'gone' else 'is not there'}{why}. Visible are:", *(show(seen) or ["  nothing with a text"]), sep="\n", file=sys.stderr)
sys.exit(1)
P
names() { # names on|off|tree|el|gone ... : in the main window, or in the window whose id stands in WINDOW
  local id=${WINDOW:-}; case $1 in on|off) ;; *) [ -n "$id" ] || id=$(win) || return 1;; esac
  WINDOW=$id python3 /tmp/names.py "$@"; }
mid() { echo $(( $1 + $3 / 2 )) $(( $2 + $4 / 2 )); } # mid x y width height : its middle
el() { names el "$@"; } # el ROLE TEXT [N] : x y width height, once it is there
spot() { local b; if b=$(el "${@:2}"); then printf -v "$1" %s "$(mid $b)"; else check "there is $2 \"$3\"" false; return 1; fi; } # spot VARIABLE ROLE TEXT [N] : keeps the middle, for a click that may not wait
tap() { local p; spot p "$@" && click $p; } # tap ROLE TEXT [N] : clicks the middle
rtap() { local p; spot p "$@" && rclick $p; } # the same with the right button
over() { local p; spot p "$@" && hover $p; } # moves the mouse over it
gone() { names gone "$@"; } # gone ROLE TEXT : it is not there any more
alice() { tap "push button" "Lab Channel, *" && tap "push button" "Alice Cooper, *"; sleep 0.8; } # opens the chat with Alice Cooper from another one, as alice in lib.sh does
grp() { tap "push button" "Lab Group, *"; sleep 0.8; } # opens the Lab Group
# <<< names

# Prints role, text and place of what the steps of insert-methods click. The clicks here still go to places: this walk only looks.
look() { echo "##### $1"; names tree 2>&1; echo "#####"; pic $1; }
# Three short files: a tall and a wide video with sound of their own, and a song.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=$2:d=2 -t 2 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip mandelbrot=s=360x640:r=25 880 tall; clip testsrc2=s=640x360:r=25 440 wide
ffmpeg -loglevel error -y -f lavfi -i sine=f=330:d=3 -c:a aac /tmp/send/tune.m4a

dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; dialog 1 || return 0; sleep 1.5; choose $1; check "the file dialog is closed" closed; }
story() { WARM=9 start a; alice; look $1-chat; tap "push button" Compose; sleep 1; look $1-compose; click 474 74; sleep 3; look $1-new; }
add() { click 435 706; sleep 1; look add-menu-$2; click 505 704; give $1; sleep 6; look added-$2; }
song() { click 621 705; give /tmp/send/tune.m4a; sleep 5; look $1; click 743 707; sleep 1; look $1-done; }
has() { ffprobe -v error -show_entries stream=codec_type "$1" | grep -q "codec_type=$2"; }
save() { # save PICTURE FILE : the arrow in the corner, then the file is read
  click 733 82; check "the story is drawn into a file" dialog 900; sleep 1.5; key ctrl+a; text $2; pic $1; key Return; check "the file dialog is closed" closed; sleep 3
  check "the film has a picture" has $2 video; check "the film has sound" has $2 audio
  note "$(ffprobe -v error -show_entries stream=codec_type,width,height,duration,nb_frames -of compact $2 | tr '\n' ' ')"
  note "pictures $(ffmpeg -loglevel error -i $2 -map 0:v -f md5 - </dev/null), sound $(ffmpeg -loglevel error -i $2 -map 0:a -f md5 - </dev/null)"
  ffmpeg -loglevel error -y -ss 1 -i $2 -frames:v 1 /tmp/still.png </dev/null; note "colours of the picture after one second: $(identify -format '%k %wx%h' /tmp/still.png)"
  note "brightness of 4 x 8 fields after one second: $(ffmpeg -loglevel error -ss 1 -i $2 -frames:v 1 -vf scale=4:8:flags=area,format=gray -f rawvideo - </dev/null | od -An -v -tu1 | tr -s ' \n' ' ')"; }
half() { # half FILE Y : is this half of the film another picture after 1.6 seconds
  local n; n=$(ffmpeg -ss 0.2 -i $1 -ss 1.8 -i $1 -filter_complex "[0:v]crop=iw:600:0:$2[a];[1:v]crop=iw:600:0:$2[b];[a][b]ssim" -frames:v 1 -f null - 2>&1 </dev/null | grep -o 'All:[0-9.]*' | cut -d: -f2)
  note "likeness of two pictures of the film at $2: $n"; [ -n "$n" ] && awk "BEGIN { exit !($n < 0.97) }"; }


step "Start the app with the sample account"
names on; WARM=28 begin a
step "Cut a video in a chat"
WARM=9 start a; alice; look chat
tap "push button" "Send media"; sleep 1; look media-menu; tap "menu item" "Photo Or Video"; give /tmp/send/video.mp4; sleep 4; look send; hover 590 400; look send-hover; click 696 478; sleep 4; look cut
drag 948 630 600 630; look cut-moved; click 786 690; sleep 3; look shorter; key Return; sleep 6; look sent
step "New story: a video with a song"
story video; add /tmp/send/tall.mp4 video; song video-song; click 655 84; sleep 1; look video-plays; click 733 82; check "the story is drawn" dialog 900; sleep 1; pic video-save; key Escape; sleep 2; look video-saved
step "New story: two videos in one picture"
story collage; click 693 85; sleep 1; look collage-layouts; click 730 130; sleep 1; look collage-empty; add /tmp/send/tall.mp4 first; add /tmp/send/wide.mp4 second; click 590 630; sleep 15; look collage-played
step "New story: a photo with a song"
story photo; add /tmp/send/photo.jpg photo; song photo-song
step "The group Message Lab"
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; look lab
