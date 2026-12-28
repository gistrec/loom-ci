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
go() { # go ROLE NAME : presses that element. Without it the walk ends here
  local said; said=$(names press "$@" 2>&1) || { check "there is the $1 $2, and it can be pressed: $said" false; look 99-missing; close; exit 1; }
  note "$said"; sleep $PAUSE; }
gone() { el "toggle button" "Lockdown Mode" >/dev/null && ! names el slider "$1" 2>/dev/null; } # the page is readable and has no such slider
look() { pic "$1"; echo "##### $1"; names tree; echo "#####"; }

button() { zoom "$1" $((left - 10)) $((top - 28)) $((wide + 20)) $((high + 56)); }
walk_through() { # walk_through NUMBER WHO : the whole way with the pages that WHO draws, the pictures are called NUMBER...
  step "Open the page of Lockdown Mode and turn it on, pages by $2"
  WARM=12 start a --open settings.lockdown
  go "toggle button" "Lockdown Mode"; sleep 2; go "push button" "Turn On Lockdown Mode"; sleep 2; look $1-1-on
  step "Ask to turn it off, the button at rest, pages by $2"
  go "toggle button" "Lockdown Mode"; sleep 3; look $1-2-dialog
  local b; b=$(el slider "Turn Off*") || { check "there is the slider Turn Off" false; look 99-missing; close; exit 1; }
  # Everything below follows from the place of the slider: its knob is as wide as the slider is high, and at rest it stands at the left end.
  set -- $1 "$2" $b; left=$3; top=$4; wide=$5; high=$6; row=$((top + high / 2)); knob=$((left + high / 2)); travel=$((wide - high)); note "the slider Turn Off is at $left,$top $wide x $high"
  button $1-3-rest
  check "the caption shimmers" moves "the caption" $((left + 100)) $top $((wide - 140)) $high
  step "Drag the button to the middle and hold it, pages by $2"
  at $knob $row; xdotool mousedown 1; sleep 0.3
  for i in 1 2 3 4 5 6 7 8; do at $((knob + travel * i / 16)) $row; done
  sleep 0.4; button $1-4-half
  # The pages that Rust draws hide the track and the grains during a drag, with the base too. So there it is only written down.
  if [ "$2" = Swift ]; then check "grains fly" moves "above the button" $left $((top - 24)) $wide 22
  else note "above the button: $(states $left $((top - 24)) $wide 22) different pictures"; fi
  step "Let go in the middle, the button goes back, pages by $2"
  film $1-5-let-go $((left - 10)) $((top - 28)) $((wide + 20)) $((high + 56)) 3 xdotool mouseup 1
  sleep 1; button $1-6-back
  step "Drag the button to its end, Lockdown Mode is off, pages by $2"
  film $1-7-end $((left - 20)) $((top - 60)) $((wide + 40)) $((high + 100)) 5 drag $knob $row $((left + wide)) $row
  sleep 2; look $1-8-off; check "the dialog is gone" gone "Turn Off*"
}

step "Start the app with the sample account"
WARM=28 begin a
names on
walk_through 1 Rust # as the app starts for everybody
export TG_RUST_UI_PAGES=0
walk_through 2 Swift
step "Go on without the accessibility bus"
names off; at 1250 790; sleep 3; pic 3-end
