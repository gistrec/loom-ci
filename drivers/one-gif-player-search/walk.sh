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
BUTTON="Emoji|Stickers|GIFs"

plays() { local n b; for n in 1 2; do b=$(el "push button" GIF $n) && check "GIF $n plays" moves "GIF $n" $b || { check "GIF $n is found" false; }; done; }
search() { # search NAME : the row of the search, as a picture four times larger and as names
  local b; b=$(el entry Search) || { check "the search field is found" false; return; }
  set -- "$1" $b; zoom "$1" $(( $2 - 4 )) $(( $3 - 4 )) $(( $4 + 8 )) $(( $5 + 8 ))
  echo "##### right of the search field"; names beside entry Search; echo "#####"
  note "$1: $(names beside entry Search | grep -c 'push button') buttons in the row of the search"; }
tab() { if [ $skin = desktop ]; then tap "push button" "$1, *"; else tap "radio button" "$1"; fi; } # the skin Desktop calls its tabs "GIFs, 1" and makes them buttons
open_() { if [ $skin = desktop ]; then el "push button" "GIFs, *"; else el "radio button" GIFs; fi; }
walk() { # walk SKIN : the GIF tab, its search and the two other tabs
  skin=$1
  step "$1: open the chat with Alice Cooper and the emoji panel"
  WARM=9 start a; tap "push button" "Lab Channel, *"; tap "push button" "Alice Cooper, *"; sleep 1; pic $1-01-chat
  tap "push button" "$BUTTON"; sleep 2; pic $1-02-panel; echo "##### $1"; names tree; echo "#####"
  step "$1: the search of the emoji tab and of the sticker tab"
  tab Emoji; sleep 1; search $1-03-emoji-search; tab Stickers; sleep 2; pic $1-04-stickers; search $1-05-sticker-search
  step "$1: open the GIF tab, both GIFs play"
  tab GIFs; sleep 3; pic $1-06-gifs; plays; search $1-07-gif-search
  step "$1: click the search: it has the focus, the GIFs go on"
  tap entry Search; sleep 1; pic $1-08-search-focus; plays
  step "$1: type a word: the saved GIFs leave, nothing is found without a connection"
  text "cat"; sleep 3; pic $1-09-search-cat; note "GIFs in the tree: $(names tree | grep -c "push button 'GIF'")"
  step "$1: clear the search: the saved GIFs come back and play"
  key BackSpace; key BackSpace; key BackSpace; sleep 2; pic $1-10-search-cleared; plays
  step "$1: type again and close the search with Escape"
  text "cat"; sleep 2; key Escape; sleep 2; pic $1-11-after-escape; open_ >/dev/null && note "the panel is still open" || note "Escape closed the whole panel"
  open_ >/dev/null || { tap "push button" "$BUTTON"; sleep 1; tab GIFs; sleep 2; }; plays
  step "$1: the wheel over the GIFs"
  local b; b=$(el "push button" GIF 1); scroll $(mid $b) 6; sleep 1; pic $1-12-scrolled; scroll $(mid $b) -12; sleep 2; pic $1-13-scrolled-back; plays
  step "$1: hold a GIF: the large preview"
  b=$(el "push button" GIF 1); film $1-14-preview 40 30 1100 740 5 press $(mid $b) 3; sleep 1.5; plays
  step "$1: send a GIF"
  b=$(el "push button" GIF 1); film $1-15-flight 40 30 1100 740 4 press $(mid $b); sleep 2; pic $1-16-sent
}

step "Start the app with the sample account"
WARM=28 begin a
names on; sleep 2
walk default
step "Choose the skin Desktop"
stop; WARM=9 start a --open settings.appearance; tap "radio button" Desktop; sleep 6; pic skin-chosen
walk desktop
step "The end"
pic end
