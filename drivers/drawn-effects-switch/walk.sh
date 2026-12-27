# Everything is found by role and name, over the accessibility bus that screen readers use. The mouse then clicks the middle of the element.
cat > /tmp/names.py <<'P'
"""names.py on|off                 turns accessibility on or off for the session
names.py tree                   prints role, name and place of every element that has a name and a size
names.py el ROLE NAME [N]       prints x, y, width and height of the Nth such element; NAME may be A|B, and A* is a name that starts with A
names.py beside ROLE NAME       prints the elements in the same row, to the right of that element"""
import subprocess, sys, time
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
    info = run("xwininfo", "-id", run("xdotool", "search", "--onlyvisible", "--name", "^Telegram$").split()[-1])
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
            if box.width > 0 and box.height > 0: found.append((node.get_role_name(), name, left + box.x, top + box.y, box.width, box.height))
    return found

def named(role, names, found):
    fits = lambda name: any(name.startswith(n[:-1]) if n.endswith("*") else name == n for n in names.split("|"))
    return [e for e in found if e[0] == role and fits(e[1])]

if sys.argv[1] == "tree":
    for e in elements(): print(" ", e[0], repr(e[1][:70]), *e[2:])
    sys.exit()
role, names, number = sys.argv[2], sys.argv[3], int((sys.argv[4:] or [1])[0])
until, match = time.time() + 6, []
while time.time() < until:
    try: found = elements(); match = named(role, names, found)
    except (GLib.Error, IndexError): match = []
    if len(match) >= number: break
    time.sleep(0.2)
else: sys.exit(f"no {role} {names!r} number {number}, there are {len(match)}")
_, _, x, y, w, h = match[number - 1]
if sys.argv[1] == "el": print(x, y, w, h)
else:
    for e in found:
        if e[2] > x and y <= e[3] + e[5] / 2 <= y + h: print(" ", e[0], repr(e[1][:70]), *e[2:])
P
names() { python3 /tmp/names.py "$@"; }
el() { names el "$@" 2>>/tmp/names.log; }              # el ROLE NAME [N] : x y width height
mid() { echo $(( $1 + $3 / 2 )) $(( $2 + $4 / 2 )); }  # mid x y width height : its middle
tap() { local b; if b=$(el "$@"); then click $(mid $b); else check "there is $1 $2" false; return 1; fi; } # tap ROLE NAME [N]
said() { if "${@:2}"; then note "$1: yes"; else note "$1: no"; fi; } # writes down what is so, without judging
find_() { local r; for r in "push button" "toggle button" "check box" "list item" "radio button" label; do names el "$r" "$1" 2>/dev/null && return; done; return 1; } # find_ NAME : its place, whatever its role
go() { local b; if b=$(find_ "$1"); then click $(mid $b); else check "there is $1" false; echo "##### no $1"; names tree; echo "#####"; return 1; fi; } # go NAME
gone() { ! names el slider "$1" 2>/dev/null; }
look() { pic "$1"; echo "##### $1"; names tree; echo "#####"; }

reach() { # reach NAME X Y : turns the wheel at X Y until NAME is in sight, and clicks it
  local b i; for i in 1 2 3 4 5 6 7 8; do
    b=$(find_ "$1") || { check "there is $1" false; echo "##### no $1"; names tree; echo "#####"; return 1; }
    set -- "$1" "$2" "$3" $b; [ $(( $5 + $7 / 2 )) -lt 690 ] && { click $(mid $b); return; }
    scroll "$2" "$3" 3; sleep 1; done; check "$1 comes into sight" false; }
step "Start the app with the sample account"
WARM=28 begin a
names on
step "Open the page of Lockdown Mode and turn it on"
WARM=12 start a --open settings.lockdown
go "Lockdown Mode"; sleep 2; go "Turn On Lockdown Mode"; sleep 2; look 01-on
step "Ask to turn it off: the button at rest"
go "Lockdown Mode"; sleep 3; look 02-dialog
b=$(names el slider "Turn Off*") || { check "there is the slider" false; b="425 500 330 46"; }
set -- $b; left=$1; top=$2; wide=$3; high=$4; row=$((top + high / 2)); note "the slider is at $left,$top $wide x $high"
button() { zoom "$1" $((left - 10)) $((top - 28)) $((wide + 20)) $((high + 56)); }
button 03-rest
check "the caption shimmers" moves "the caption" $((left + 100)) $top $((wide - 140)) $high
step "Drag the button to the middle and hold it"
at $((left + 23)) $row; xdotool mousedown 1; sleep 0.3
for i in 1 2 3 4 5 6 7 8; do at $((left + 23 + 142 * i / 8)) $row; done
sleep 0.4; button 04-half; check "grains fly" moves "above the button" $left $((top - 24)) $wide 22
step "Let go in the middle: the button grows back"
film 05-let-go $((left - 10)) $((top - 28)) $((wide + 20)) $((high + 56)) 3 xdotool mouseup 1
sleep 1; button 06-back
step "Drag the button to its end: Lockdown Mode is off"
film 07-end $((left - 20)) $((top - 60)) $((wide + 40)) $((high + 100)) 5 drag $((left + 23)) $row $((left + wide + 10)) $row
sleep 2; look 08-off; check "the dialog is gone" gone "Turn Off*"
# The offers of Telegram Premium come from the server, and without one the page around the features stays empty in the sample account.
# So a debug build reads this small page in its place. It asks for the page about uploads as the real one does after a click on its row.
page=/tmp/pages/packages/PremiumUI/Sources/PremiumUI/Loom; mkdir -p $page
cat > $page/premium.boarding.loom <<'L'
meta presentation = "modal"
meta header = false
meta width = 380
meta height = 530
meta fixedHeight = 523
meta single = true
requires account

import ui

state hostStyle = [:]
state focus = ""
state openInitialFeature = false
state feature = nil

on request(args) {
    try { await ui.request(args) } catch _ {}
}

on appear() {
    emit("request", ["openFeature", "more_upload", 1, false])
    after(0.5) { emit("show") }
}

on show() { feature = ["kind": "ok"] }

on featureBack() {
    feature = nil
    emit("request", ["closeFeature"])
}

ZStack(alignment: .topLeading) {
    ColorFill(color: "background") {}.fillWidth().fillHeight()
    if feature != nil {
        Media("premiumBoarding:page", state: feature).fillWidth().fillHeight().id("page").accessibility(role: "none")
    }
}.fillWidth().fillHeight()
L
step "Open the page of Telegram Premium about uploads"
export TG_LOOM_SOURCE_ROOT=/tmp/pages; WARM=12 start a --open premium.boarding; sleep 2; look 09-uploads
check "the symbols fall" moves "the page" 400 150 380 340 8 0.2
film 10-uploads 400 130 380 540 3 sleep 3
step "Go on without the accessibility bus"
names off; at 1250 790; sleep 3; pic 11-end
