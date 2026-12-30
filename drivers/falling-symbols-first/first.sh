# A first look at both apps, before the long proofs: the falling symbols of the Premium page, and a film in New Story.
clip() { ffmpeg -loglevel error -y -f lavfi -i $1 -f lavfi -i sine=f=440:d=$2 -t $2 -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart /tmp/send/$3.mp4; }
clip testsrc2=s=640x360:r=25 3 moving
dialog() { local i; for i in $(seq ${1:-20}); do [ "$(wmctrl -l | wc -l)" -gt 1 ] && return 0; sleep 1; done; return 1; }
closed() { local i; for i in $(seq 15); do [ "$(wmctrl -l | wc -l)" -eq 1 ] && return 0; sleep 1; done; return 1; }
give() { check "the file dialog opens" dialog; dialog 1 || return 0; sleep 1.5; choose $1; check "the file dialog is closed" closed; }
there() { el "$@" >/dev/null; }
even() { echo $(($1 / 2 * 2)); }

step "Start the app with the sample account, for the story"
WARM=28 begin b
step "A film plays in New Story"
names on; WARM=9 start b; alice; tap "push button" Compose; tap "menu item" "New Story"
check "the story editor is open" there "push button" "Choose Media"; sleep 3 # it slides in, and a click meanwhile opens no menu
tap "push button" "Choose Media"; tap "menu item" "Choose Files…"; give /tmp/send/moving.mp4; sleep 6
check "the video is there" there slider "Trimmed Range, *"; pic 10-story; names tree
if b=$(el image "Story preview"); then
  set -- $b; sleep 30 # a debug build may need this long until the film starts
  note "the preview: $b"
  check "the film moves" moves "the middle of the preview" $(($1 + $3 / 10)) $(($2 + $4 * 45 / 100)) $(($3 * 8 / 10)) $(($4 / 10)) 20 0.5
  film 11-story $1 $2 $(even $3) $(even $4) 4 sleep 4; pic 12-story-later
else check "there is the preview of the story" false; fi
names off; names on

# Everything is found by role and name, over the accessibility bus that screen readers use, and pressed over that bus too.
cat > /tmp/names.py <<'P'
"""names.py on|off                 turns accessibility on or off for the session
names.py tree                   prints role, name and place of every element that has a name and a size
names.py el ROLE NAME [N]       prints x, y, width and height of the Nth such element; NAME may be A|B, and A* is a name that starts with A
names.py press ROLE NAME [N]    presses that element over the bus, as a screen reader does, and prints what was pressed
names.py beside ROLE NAME       prints the elements in the same row, to the right of that element"""
import os, subprocess, sys, time
import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib

def run(*command): return subprocess.run(command, capture_output=True, text=True).stdout
if sys.argv[1] in ("on", "off"):
    Gio.bus_get_sync(Gio.BusType.SESSION).call_sync("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", sys.argv[1] == "on"))), None, 0, -1, None)
    sys.exit()

def walk(node):
    yield node
    for index in range(node.get_child_count()):
        child = node.get_child_at_index(index)
        if child: yield from walk(child)

def elements():
    pid = int(run("pgrep", "-ox", "Telegram.bin") or 0)
    info = run("xwininfo", "-id", os.environ["MAIN"])
    left, top = (int(info.split(f"Absolute upper-left {axis}:")[1].split()[0]) for axis in "XY")
    desktop, found = Atspi.get_desktop(0), []
    for index in range(desktop.get_child_count()):
        app = desktop.get_child_at_index(index)
        if not app or app.get_process_id() != pid: continue
        app.clear_cache()
        for node in walk(app):
            name, part = node.get_name(), node.get_component_iface()
            if not name or not part: continue
            box = part.get_extents(Atspi.CoordType.WINDOW)
            if box.width > 0 and box.height > 0: found.append((node.get_role_name(), name, left + box.x, top + box.y, box.width, box.height, node))
    return found

def named(role, names, found):
    fits = lambda name: any(name.startswith(n[:-1]) if n.endswith("*") else name == n for n in names.split("|"))
    return [e for e in found if e[0] == role and fits(e[1])]

if sys.argv[1] == "tree":
    for e in elements(): print(" ", e[0], repr(e[1][:70]), *e[2:6])
    sys.exit()
role, names, number = sys.argv[2], sys.argv[3], int((sys.argv[4:] or [1])[0])
until, match = time.time() + 6, []
while time.time() < until:
    try: found = elements(); match = named(role, names, found)
    except (GLib.Error, IndexError): match = []
    if len(match) >= number: break
    time.sleep(0.2)
else: sys.exit(f"no {role} {names!r} number {number}, there are {len(match)}")
_, _, x, y, w, h, node = match[number - 1]
if sys.argv[1] == "el": print(x, y, w, h)
elif sys.argv[1] == "press":
    action = node.get_action_iface()
    if not action or action.get_n_actions() < 1 or not action.do_action(0): sys.exit(f"the {role} {names!r} can't be pressed over the bus")
    print(f"pressed the {role} {match[number - 1][1]!r} at {x},{y} {w} x {h}")
else:
    for e in found:
        if e[2] > x and y <= e[3] + e[5] / 2 <= y + h: print(" ", e[0], repr(e[1][:70]), *e[2:6])
P
names() { MAIN=$(win) python3 /tmp/names.py "$@"; }
el() { names el "$@" 2>>/tmp/names.log; }              # el ROLE NAME [N] : x y width height
mid() { echo $(( $1 + $3 / 2 )) $(( $2 + $4 / 2 )); }  # mid x y width height : its middle
go() { # go ROLE NAME : presses that element. Without it the walk ends here
  local said; said=$(names press "$@" 2>&1) || { check "there is the $1 $2, and it can be pressed: $said" false; look 99-missing; close; exit 1; }
  note "$said"; sleep $PAUSE; }
look() { pic "$1"; echo "##### $1"; names tree; echo "#####"; }

step "Start the app with the sample account"
WARM=28 begin a
names on
# The offers of Telegram Premium and the order of its features come from the server, and without them the page stays empty in the sample account.
# A debug build reads its pages from this folder first. Here it finds its own page of Telegram Premium with one offer and two features filled in.
page=/tmp/pages/packages/PremiumUI/Sources/PremiumUI/Loom; mkdir -p $page
own=$(find /app -name premium.boarding.loom | head -1)
sed -e 's|data.periods ?? \[\]|data.periods ?? [["months": 12, "amount": 3499, "currency": "USD"]]|' \
    -e 's|filter(data.perkOrder, |filter(data.perkOrder ?? [["id": "double_limits", "business": false], ["id": "more_upload", "business": false]], |' "$own" > $page/premium.boarding.loom
diff "$own" $page/premium.boarding.loom
step "Open the page of Telegram Premium"
export TG_LOOM_SOURCE_ROOT=/tmp/pages; WARM=12 start a --open premium.boarding; sleep 2; look 01-premium
step "Open the page about uploads"
b=$(el "push button" Close) || { check "there is the push button Close" false; close; exit 1; }
set -- $b; left=$1; top=$2 # the cross stands in the upper left corner of the page: from it the areas are measured that the pictures show
go "push button" "Unlimited Cloud Storage"; sleep 4; look 02-uploads
n=$(states $((left - 6)) $((top + 54)) 64 280 8 0.2); note "left of the phone: $n different pictures out of 8"; check "the symbols fall" [ "$n" -ge 5 ]
zoom 03-symbols $((left - 6)) $((top + 54)) 64 160
film 03-falling $((left - 10)) $((top - 16)) 380 540 3 sleep 3
unset TG_LOOM_SOURCE_ROOT
names off
