# A trial on an app that was built for something else: on the side "head" the two pictures are linked to where the program looks for them.
if [ "$SIDE" = head ]; then find /app -name chars.png -o -name random.jpg; for f in /app/Telegram/matrix/*; do ln -s "$f" /app/Telegram/; done; ls -la /app/Telegram | grep -E "chars|random|matrix"; fi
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
look() { pic "$1"; echo "##### $1"; names tree; echo "#####"; }

step "Start the app with the sample account"
WARM=28 begin a
names on
step "Open the page of Lockdown Mode"
WARM=12 start a --open settings.lockdown; look 01-lockdown
step "Turn Lockdown Mode on"
go "Lockdown Mode"; sleep 2; look 02-intro; go "Turn On Lockdown Mode"; sleep 2; look 03-on
step "Ask to turn it off: the button at rest"
go "Lockdown Mode"; sleep 3; look 04-dialog
b=$(names el slider "Turn Off" 2>/dev/null) || { check "there is the slider" false; b="450 480 330 46"; }
set -- $b; X=$1; Y=$2; W=$3; H=$4; row=$((Y + H / 2)); note "the slider is at $X,$Y $W x $H"
zoom 05-rest $((X - 10)) $((Y - 28)) $((W + 20)) $((H + 56))
check "the caption shimmers" moves "the button" $X $Y $W $H
step "Drag the button to the middle and hold it"
at $((X + 23)) $row; xdotool mousedown 1; sleep 0.3
for i in 1 2 3 4 5 6 7 8; do at $((X + 23 + 142 * i / 8)) $row; done
sleep 0.4; zoom 06-half $((X - 10)) $((Y - 28)) $((W + 20)) $((H + 56)); check "dust flies" moves "above the button" $X $((Y - 24)) $W 22
step "Let go in the middle: the button grows back"
film 07-let-go $((X - 10)) $((Y - 28)) $((W + 20)) $((H + 56)) 3 xdotool mouseup 1
sleep 1; zoom 08-back $((X - 10)) $((Y - 28)) $((W + 20)) $((H + 56))
step "Drag the button to its end: Lockdown Mode is off"
film 09-end $((X - 20)) $((Y - 60)) $((W + 40)) $((H + 100)) 5 drag $((X + 23)) $row $((X + W + 10)) $row
sleep 2; look 10-off
step "Open the page of Telegram Premium"
WARM=12 start a; go Settings; sleep 2; go "Telegram Premium"; sleep 4; look 11-premium
step "Open the slide about uploads"
go "Unlimited Cloud Storage*"; sleep 4; look 12-slide
note "the slide shows $(states 400 60 380 300 8 0.2) different pictures"
film 13-slide 40 30 1100 740 3 sleep 3
step "Start without the accessibility bus and look again"
names off; at 1250 790; sleep 3; pic 14-end
