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

# Three short files: a tall and a wide video with sound of their own, and a song.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=$2:d=2 -t 2 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip mandelbrot=s=360x640:r=25 880 tall; clip testsrc2=s=640x360:r=25 440 wide
ffmpeg -loglevel error -y -f lavfi -i sine=f=330:d=3 -c:a aac /tmp/send/tune.m4a

# The file dialog is a window of the system. It is filled in by the keyboard.
dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; dialog 1 || return 0; sleep 1.5; choose $1; check "the file dialog is closed" closed; }

button() { tap "push button" "$1"; }
line() { tap "menu item" "$1"; } # a line of the open menu
there() { el "$@" >/dev/null; }
upper() { # upper NAME PERCENT WHAT : whether the upper part of the element image NAME changes. The lower part has the timelines, which move by themselves
  local b; b=$(el image "$1") || return 1; set -- $b $2 "$3"; moves "$6" $1 $2 $(($3 * 9 / 10)) $(($4 * $5 / 100)) ${SHOTS:-12} ${GAP:-0.4}; }
timeline() { local b; b=$(el slider "$1") && moves "$1" $b 12 0.4; } # whether a timeline changes
shorten() { # drags the right end of the timeline to just behind its middle. The end has no name of its own, so its place comes from the box of the timeline, which has one
  local b; b=$(el slider "Trimmed Range, *") || return 1; set -- $b; drag $(($1 + $3 - 2)) $(($2 + $4 / 2)) $(($1 + $3 / 2 + 10)) $(($2 + $4 / 2)); }
story() { names on; WARM=9 start a; alice; button Compose; line "New Story"; check "the story editor is open" there "push button" "Choose Media"; }
add() { button "Choose Media"; line "Choose Files…"; give $1; sleep 6; }
song() { button "Add Audio"; give /tmp/send/tune.m4a; check "the song is there" there slider "Soundtrack trim, *"; sleep 5; pic $1; button Done; check "the song is taken" there "push button" "Edit Audio"; }
play() { WAIT=1 el "push button" Pause >/dev/null 2>&1 || button Play; } # a story may play by itself already
has() { ffprobe -v error -show_entries stream=codec_type "$1" | grep -q "codec_type=$2"; }
save() { # save PICTURE FILE : the button, then the file is read. Accessibility is off while the film is drawn, the next story turns it on again
  button "Save Media"; names off; check "the story is drawn into a file" dialog 900; sleep 1.5; key ctrl+a; text $2; pic $1; key Return; check "the file dialog is closed" closed; sleep 3
  check "the film has a picture" has $2 video; check "the film has sound" has $2 audio
  note "$(ffprobe -v error -show_entries stream=codec_type,width,height,duration,nb_frames -of compact $2 | tr '\n' ' ')"
  note "pictures $(ffmpeg -loglevel error -i $2 -map 0:v -f md5 - </dev/null), sound $(ffmpeg -loglevel error -i $2 -map 0:a -f md5 - </dev/null)"
  ffmpeg -loglevel error -y -ss 1 -i $2 -frames:v 1 /tmp/still.png </dev/null; note "colours of the picture after one second: $(identify -format '%k %wx%h' /tmp/still.png)"
  note "brightness of 4 x 8 fields after one second: $(ffmpeg -loglevel error -ss 1 -i $2 -frames:v 1 -vf scale=4:8:flags=area,format=gray -f rawvideo - </dev/null | od -An -v -tu1 | tr -s ' \n' ' ')"; }
half() { # half FILE Y : is this half of the film another picture after 1.6 seconds
  local n; n=$(ffmpeg -ss 0.2 -i $1 -ss 1.8 -i $1 -filter_complex "[0:v]crop=iw:600:0:$2[a];[1:v]crop=iw:600:0:$2[b];[a][b]ssim" -frames:v 1 -f null - 2>&1 </dev/null | grep -o 'All:[0-9.]*' | cut -d: -f2)
  note "likeness of two pictures of the film at $2: $n"; [ -n "$n" ] && awk "BEGIN { exit !($n < 0.97) }"; }

step "Start the app with the sample account"
WARM=28 begin a
step "Cut a video in a chat and send it"
names on; WARM=9 start a; alice; check "the chat is open" there "push button" "Send media"; pic 01-chat
button "Send media"; pic 02-menu; line "Photo Or Video"; give /tmp/send/video.mp4; over image "Video, 1 of 1"; pic 02-send; button Edit
check "the whole video is chosen" there slider "Trimmed Range, 0"; shorten; check "ten seconds are left" there slider "Trimmed Range, 10"; pic 03-cut; button Done
check "the send window is back" there "push button" Send; pic 04-shorter; button Send; check "the message has a video of ten seconds" there panel "Your video, Duration: 10 seconds*"; pic 05-sent
step "New story: a video with a song"
story; add /tmp/send/tall.mp4; check "the video is there" there slider "Trimmed Range, *"; pic 10-video; check "the video plays" upper "Story preview" 45 "the video"; song 11-song
play; check "the video plays with the song" upper "Story preview" 45 "the video"; pic 12-plays
step "Save the video with the song"
save 13-save /tmp/video-song.mp4; pic 14-saved
step "New story: two videos in one picture"
story; button Collage; line "2 Rows"; check "the collage is empty" there label "Collage · 0 / 2"
add /tmp/send/tall.mp4; check "one video is there" there label "Collage · 1 / 2"; add /tmp/send/wide.mp4; check "both videos are there" there label "Drag tiles to reorder"; pic 20-tiles
button Next; WAIT=60 check "the collage is made" there slider "Trimmed Range, *"; sleep 5; pic 21-collage
SHOTS=40 GAP=1.5; check "the collage plays" upper "Story preview" 75 "the collage"
step "Give the two videos a song"
song 22-song; play; check "the collage plays" upper "Story preview" 75 "the collage"; pic 23-plays; SHOTS= GAP=
step "Save the two videos with the song"
save 24-save /tmp/collage-song.mp4; pic 25-saved
check "the upper video plays in the film" half /tmp/collage-song.mp4 100; check "the lower video plays in the film" half /tmp/collage-song.mp4 1000
step "New story: a photo with a song"
story; add /tmp/send/photo.jpg; check "the photo is there" there "push button" "Add Audio"; pic 30-photo; song 31-song
play; check "the song plays" timeline "Soundtrack trim, *"; pic 32-plays
step "Save the photo with the song"
save 33-save /tmp/photo-song.mp4; pic 34-saved

# Processor time at rest, in the group Message Lab: Alice's chat has animations of its own that would hide a difference.
# The place of the group is found by its name. Then the app starts anew without accessibility, which would cost processor time of its own.
titled() { local i; for i in $(seq 10); do [ "$(xdotool getwindowname "$(win)")" = "$1" ] && return 0; sleep 1; done; return 1; }
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }
step "Open the group Message Lab in a new account and wait until it is quiet"
names on; export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; WARM=20 start c; spot group "push button" "Message Lab, *"
names off; WARM=20 start c; click $group; check "the group is open" titled "Message Lab"; sleep 10; pic 40-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
done
pic 41-end
