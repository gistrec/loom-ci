#!/usr/bin/env python3
"""Finds everything in the app by role and text, over the accessibility bus that screen readers use.

names.py on|off               turns accessibility on or off for the session
names.py state                prints on or off
names.py tree                 prints role, text and place of every visible element
names.py el ROLE TEXT [N]     waits for the Nth visible element and prints x, y, width, height. A|B is either text, A* a text that starts with A
names.py gone ROLE TEXT       waits until no such element is visible, but others are
WINDOW is the X window, WAIT the seconds to wait"""
import os, re, subprocess, sys, time
import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib


def status(method, *value):
    kind = "(ssv)" if value else "(ss)"
    return Gio.bus_get_sync(Gio.BusType.SESSION).call_sync("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", method,
        GLib.Variant(kind, ("org.a11y.Status", "IsEnabled", *value)), None, 0, -1, None)


if sys.argv[1] in ("on", "off"):
    status("Set", GLib.Variant("b", sys.argv[1] == "on"))
    sys.exit()
if sys.argv[1] == "state":
    print("on" if status("Get").unpack()[0] else "off")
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
    desktop, found, on_bus = Atspi.get_desktop(0), [], False
    for app in filter(None, map(desktop.get_child_at_index, range(desktop.get_child_count()))):
        if app.get_process_id() != pid: continue
        on_bus = True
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
    if not on_bus: raise LookupError("the app is not on the accessibility bus")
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
        if what == "gone" and seen and not match: sys.exit() # who sees nothing at all knows nothing
        if what == "el" and len(match) >= number:
            print(*match[number - 1][2:])
            sys.exit()
    except (GLib.Error, LookupError, TypeError) as reason: why = f" ({reason})"
    if time.time() > until: break
    time.sleep(0.2)
print(f"{role} {wanted!r} {number} {'is still there, or nothing is visible' if what == 'gone' else 'is not there'}{why}. Visible are:", *(show(seen) or ["  nothing with a text"]), sep="\n", file=sys.stderr)
sys.exit(1)
