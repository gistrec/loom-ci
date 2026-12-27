# Tries to find the elements of the running app by role and name, over the accessibility bus that screen readers use.
cat > /tmp/names.py <<'P'
"""usage: names.py on|off            turns accessibility on or off for the session
          names.py tree             prints role, name and place of everything that has a name
          names.py at ROLE NAME [N] prints the middle of the Nth such element on the screen"""
import subprocess, sys, time
import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib

if sys.argv[1] in ("on", "off"):
    Gio.bus_get_sync(Gio.BusType.SESSION).call_sync("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", sys.argv[1] == "on"))), None, 0, -1, None)
    sys.exit()
pid = int(subprocess.run(["pgrep", "-ox", "Telegram.bin"], capture_output=True, text=True).stdout or 0)
window = subprocess.run("xdotool search --onlyvisible --name '^Telegram$' | tail -1", shell=True, capture_output=True, text=True).stdout.strip()
info = subprocess.run(["xwininfo", "-id", window], capture_output=True, text=True).stdout
left, top = (int(info.split(f"Absolute upper-left {axis}:")[1].split()[0]) for axis in "XY")

def walk(node, depth=0):
    yield depth, node
    for index in range(node.get_child_count()):
        child = node.get_child_at_index(index)
        if child: yield from walk(child, depth + 1)

def nodes():
    desktop = Atspi.get_desktop(0)
    for index in range(desktop.get_child_count()):
        app = desktop.get_child_at_index(index)
        if app and app.get_process_id() == pid:
            app.clear_cache()
            return list(walk(app))
    return []

def place(node):
    part = node.get_component_iface()
    if not part: return None
    box = part.get_extents(Atspi.CoordType.WINDOW)
    return left + box.x, top + box.y, box.width, box.height

if sys.argv[1] == "tree":
    print("window at", left, top)
    for depth, node in nodes():
        if node.get_name(): print("  " * depth + node.get_role_name(), repr(node.get_name()[:70]), place(node))
else:
    role, name, number = sys.argv[2], sys.argv[3], int((sys.argv[4:] or [1])[0])
    for _ in range(20):
        try: found = [place(n) for _, n in nodes() if n.get_role_name() == role and n.get_name() == name]
        except GLib.Error: found = []
        found = [box for box in found if box and box[2] > 0]
        if len(found) >= number:
            x, y, w, h = found[number - 1]
            print(x + w // 2, y + h // 2)
            sys.exit()
        time.sleep(0.25)
    sys.exit(f"no {role} {name!r} number {number}, there are {len(found)}")
P
tree() { echo "##### $1"; timeout 60 python3 /tmp/names.py tree 2>&1; echo "#####"; }

step "Start the app with the sample account"
WARM=28 begin a
step "Turn accessibility on and read the window"
python3 /tmp/names.py on; sleep 3; WARM=9 start a; alice; tree chat; pic 01-chat
step "Read the panel"
click 1058 738; sleep 1; tree emoji; click 965 675; sleep 2; tree gifs; pic 02-gifs
note "GIF 2 by its name: $(python3 /tmp/names.py at 'push button' GIF 2 2>&1; python3 /tmp/names.py at 'button' GIF 2 2>&1)"
step "Read the settings"
key Escape; click 418 734; sleep 2; tree settings; pic 03-settings
step "Read the appearance page"
stop; WARM=9 start a --open settings.appearance; tree appearance; pic 04-appearance
step "Measure at rest with accessibility on"
stop; WARM=9 start a; rest on 1
step "Measure at rest with accessibility off"
python3 /tmp/names.py off; sleep 3; rest off 1
