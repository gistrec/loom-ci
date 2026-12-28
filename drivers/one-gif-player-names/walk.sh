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

# The two saved GIFs of the made-up account play animation.mp4: a moving test picture with a magenta border, 400 x 400.
spot() { local b; if b=$(el "${@:2}"); then printf -v "$1" %s "$(mid $b)"; else printf -v "$1" %s "1250 790"; check "there is $2 $3" false; fi; } # spot VARIABLE ROLE NAME [N] : keeps the middle of the element
button() { spot BTN "push button" "$BUTTON"; } # the button of the panel in the message field
cells() { A=$(el "push button" GIF 1); B=$(el "push button" GIF 2); [ -n "$A" ] && [ -n "$B" ] || { check "both GIFs are found" false; A="0 0 1 1"; B=$A; }; }
# Quick steps click places that were found by name just before, in a window of the same size.
panel() { click $BTN; sleep ${1:-1.5}; }
gifs() { click $TG; sleep ${1:-3}; }
open_() { light 760 640 && light 1060 560; }
shut() { dark 760 640; }
both() { check "the panel is open" open_; check "GIF 1 plays" moves "GIF 1" $A; check "GIF 2 plays" moves "GIF 2" $B; }
rests() { check "Telegram has no focus" unfocused; check "the panel is open" open_; check "GIF 1 rests" still "GIF 1" $A; check "GIF 2 rests" still "GIF 2" $B; }
back() { place; sleep ${1:-3}; check "Telegram has the focus" focused; both; }
said() { if "${@:2}"; then note "$1: yes"; else note "$1: no"; fi; } # writes down what is so, without judging
clicks() { # clicks alone|focus : whether a click on a window also gives it the focus. A user meets a click without it in a window manager that is set so.
  local own=$HOME/.config/openbox/rc.xml; mkdir -p "${own%/*}"; rm -f "$own"
  [ "$1" = focus ] || python3 - "$own" <<'P'
import re, sys
text, number = re.subn(r'<context name="Client">.*?</context>', "", open("/etc/xdg/openbox/rc.xml").read(), flags=re.S)
if number == 1: open(sys.argv[1], "w").write(text)
P
  openbox --reconfigure; sleep 1; }

step "Start the app with the sample account"
WARM=28 begin a
names on
step "Open the chat with Alice Cooper"
WARM=9 start a; tap "push button" "Lab Channel, *"; tap "push button" "Alice Cooper, the album*"; sleep 1; pic 01-chat; button
step "Open the emoji panel and its GIF tab: both GIFs play"
panel; spot TG "radio button" GIFs; spot TE "radio button" Emoji; film 02-tab-opens 733 211 352 492 3 press $TG; sleep 1; pic 03-gif-tab; cells; both
step "The picture stays inside its cell"
check "nothing is drawn beside the cells" still "the panel under the cells" 738 405 330 240
check "nothing is drawn right of the cells" still "the panel right of the cells" 972 305 100 98
step "Give another window the focus: the GIFs rest"
other; sleep 1; pic 04-no-focus; sleep 7; rests
step "Give the focus back: the GIFs play again"
back; pic 05-focus-again
step "Take the focus away for two seconds only: the GIFs play again"
other; sleep 2; back 2
step "Open the GIF tab and take the focus away at once: the GIFs rest"
key Escape; sleep 1; panel; press $TG; other; sleep 8; rests; pic 05-opened-without-focus; back
step "Go to the emoji tab and back at once"
place; click $TE; sleep 1; gifs 2; both
step "Go to the emoji tab and back after eight seconds"
click $TE; sleep 8; film 06-tab-back 733 211 352 492 3 press $TG; sleep 1; both
step "Close the panel and open it again at once"
key Escape; sleep 0.5; check "the panel is closed" shut; pic 07-closed; panel 3; pic 08-reopened; both
step "Close the panel and open it again after eight seconds"
key Escape; check "the panel is closed" shut; sleep 8; film 09-reopens 733 211 352 492 3 press $BTN; sleep 1; both
clicks alone
step "Close the panel while another window has the focus, and open it again within five seconds"
other; click $BTN; open_ && click 500 600; said "the panel is closed" shut; said "Telegram has no focus" unfocused; pic 09-closed-without-focus
shut && click $BTN; sleep 1; said "the panel is open" open_; said "Telegram has no focus" unfocused; pic 09-reopened-without-focus
place; sleep 1; open_ || panel; sleep 2; both
step "Close the panel while another window has the focus, and open it again after eight seconds"
other; click $BTN; open_ && click 500 600; said "the panel is closed" shut; said "Telegram has no focus" unfocused; sleep 8
shut && click $BTN; sleep 2; said "the panel is open" open_; said "Telegram has no focus" unfocused; pic 09-reopened-late-without-focus
place; sleep 1; open_ || panel; sleep 2; both
clicks focus
step "Minimise the window for eight seconds and bring it back"
w=$(win); xdotool windowminimize $w; sleep 8; xdotool windowactivate --sync $w; sleep 3; both; pic 10-restored
step "Make the window smaller, open the panel there, and make the window larger again"
xdotool windowsize $w 900 620; sleep 3; pic 11-smaller; button; click $BTN; sleep 3; pic 12-smaller-panel; cells
check "GIF 1 plays in the smaller window" moves "GIF 1" $A; check "GIF 2 plays in the smaller window" moves "GIF 2" $B
check "nothing is drawn under the cells" still "the panel under the cells" 538 405 330 120; check "nothing is drawn right of the cells" still "the panel right of the cells" 772 305 100 96
xdotool windowsize $w 1100 740; sleep 3; button; light 760 640 || panel 3; cells; both; pic 13-larger
step "Hold the mouse button on a GIF: the large preview plays"
film 14-preview 40 30 1100 740 6 press $(mid $A) 4; sleep 1.5; pic 15-preview-closed; both
at $(mid $A); xdotool mousedown 1; sleep 3.5; check "the large preview plays" moves "the large preview" 400 300 320 300; pic 15-preview; xdotool mouseup 1; sleep 2; both
step "Open the menu of a GIF"
rclick $(mid $A); sleep 1; pic 16-menu; key Escape; sleep 1; light 760 640 || panel 3; both
step "Send a playing GIF: it flies into the chat"
old=$(area 200 125 220 60); film 17-flight 432 30 708 740 4 press $(mid $A); sleep 2; pic 18-sent
check "the panel is closed" shut; check "the chat list has a new first row" [ "$old" != "$(area 200 125 220 60)" ]
step "Send a GIF right after its tab opened"
panel; click $TE; sleep 1; press $TG; film 19-flight-early 432 30 708 740 4 press $(mid $B); sleep 2; pic 20-sent-early; check "the panel is closed" shut
step "Open the GIFs of the profile"
tap "push button" "Alice Cooper, waiting*"; sleep 2; pic 21-profile; echo "##### profile"; names tree; echo "#####"; tap "radio button" "GIFs|GIF*"; sleep 3; pic 22-profile-gifs; echo "##### profile GIFs"; names tree; echo "#####";  check "GIF 1 of the grid plays" moves "GIF 1 of the grid" 456 164 84 84; check "GIF 2 of the grid plays" moves "GIF 2 of the grid" 550 164 84 84

# The docked panel, in a window that is wide enough for it. Nothing in the app changes its width while its GIFs are loaded, so the debug app gets its document with one more button, which makes the panel 40 points narrower.
# See docs/loom/tools/live-reload.md. The document is the app's own, only the lines with `narrow` are new.
narrow() { # narrow true|false : the document, which begins narrow or not
  export TG_LOOM_SOURCE_ROOT=/tmp/checkout; local folder=$TG_LOOM_SOURCE_ROOT/packages/EntertainmentUI/Sources/EntertainmentUI/Loom; mkdir -p $folder
  { echo "import chats"; echo; echo "state narrow = $1"; cat <<'L'

requires account
meta background = "clear"
meta acceptsFocus = false

state macOS26 = true
state canSendMessages = nil from chats.canSend()
state canShow = false
state mounted = false
state disappearing = nil

on checkAvailability(chatEligible) {
    canShow = chatEligible && canSendMessages == true
}

on paneWillAppear(animated) {
    emit("prepare")
    mounted = true
    disappearing = nil
}

on paneMounted(animated) {
    if mounted { emit("willAppear", animated) }
}

on paneDidAppear(animated) {
    if mounted { emit("didAppear", animated) }
}

on paneWillDisappear(animated) {
    if mounted {
        disappearing = animated
        emit("willDisappear", animated)
    }
}

func detachPicker(animated) {
    mounted = false
    disappearing = nil
    emit("didDisappear", animated)
}

on paneDidDisappear(animated) {
    if mounted { detachPicker(animated) }
}

on pickerWillFloat() {
    if mounted {
        if disappearing == nil { emit("willDisappear", false) }
        detachPicker(disappearing ?? false)
    }
}

VStack(spacing: 0) {
    Rect().fill("accent").frame(width: 60, height: 14).accessibility("Narrow", role: "button").id("narrow").onTap { narrow = !narrow }
    ZStack {
        PickerGlassPanel(kind: "sidebar", legacy: !macOS26) {
            if mounted {
                Media("entertainment:picker").fillWidth().fillHeight().id("picker")
            }
        }.fillWidth().fillHeight()
    }.fillWidth().fillHeight().padding(trailing: narrow ? 40 : 0)
}.fillWidth().fillHeight()
L
  } > $folder/entertainment.sidebar.loom; }
docked() { # docked ROOT : the app in the wide window, with the GIF tab of the docked panel open
  SIZE=1400x740 WARM=9 start $1; tap "push button" "Lab Channel, *"; tap "push button" "Alice Cooper, the album*"; sleep 1; el "radio button" GIFs >/dev/null || tap "push button" "$BUTTON"; sleep 1.5; tap "radio button" GIFs; sleep 3; at 640 600; cells; }
wide() { check "GIF $1 is $2 points wide" [ "$(echo $3 | cut -d' ' -f3)" = "$2" ]; } # wide NUMBER WIDTH "X Y W H"
rested() { other; sleep 8; check "Telegram has no focus" unfocused; check "GIF 1 rests" still "GIF 1" $A; check "GIF 2 rests" still "GIF 2" $B; crop $A /tmp/$1-1.png; crop $B /tmp/$1-2.png; }
alike() { local n; n=$(compare -metric AE -fuzz 2% /tmp/narrowed-$1.png /tmp/drawn-$1.png null: 2>&1); note "GIF $1: ${n%% *} pixels differ from the picture that is drawn at this width at once"; [ "${n%% *}" = 0 ]; }
step "Dock the panel in a wide window and open its GIF tab: both GIFs play"
stop; display 1600x860; names on; narrow false; docked a; pic 26-docked
wide 1 114 "$A"; wide 2 114 "$B"; check "GIF 1 plays" moves "GIF 1" $A; check "GIF 2 plays" moves "GIF 2" $B
step "Make the panel narrower while the GIFs play: they play on in narrower cells"
tap "push button" Narrow; at 640 600; sleep 1; cells; pic 27-docked-narrower
wide 1 100 "$A"; wide 2 100 "$B"; check "GIF 1 plays" moves "GIF 1" $A; check "GIF 2 plays" moves "GIF 2" $B
step "Then give another window the focus for eight seconds: the GIFs rest"
rested narrowed; pic 28-docked-narrower-rests; zoom 29-resting-cells ${A% * *} 230 98
step "Start again with a panel that is narrow from the beginning: the GIFs rest with the same picture"
stop; narrow true; docked a; wide 1 100 "$A"; wide 2 100 "$B"; rested drawn; zoom 30-resting-cells-drawn-anew ${A% * *} 230 98
check "GIF 1 shows the same picture as after the change of width" alike 1; check "GIF 2 shows the same picture as after the change of width" alike 2

# Processor time at rest, in the group Message Lab: Alice's chat has animations of its own that would hide a difference.
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }
step "Open the group Message Lab in a new account and wait until it is quiet"
stop; unset TG_LOOM_SOURCE_ROOT; display 1280x800
export TG_OFFLINE_SEED_MESSAGES=1; WARM=28 start c; WARM=20 start c; spot LAB "push button" "Message Lab, *"; click $LAB; sleep 2; button; click $BTN; sleep 1.5; spot TG "radio button" GIFs; click $TG; sleep 3; cells; stop
# Accessibility costs processor time of its own: the app that is measured starts without it, and is clicked where the elements were found.
names off; WARM=20 start c; click $LAB; sleep 10; pic 23-quiet-chat
# A step with a measurement checks nothing else, so that a failed check doesn't cost the numbers.
for round in 1 2; do
  step "Processor time at rest, round $round: the chat, and the window minimised"
  rest open $round; away
  step "Open the GIF tab for round $round"
  panel; [ $round = 1 ] && gifs; both
  step "Processor time at rest, round $round: the GIF tab"
  rest gif-tab $round
  step "Both GIFs still play after round $round, and the panel closes"
  both; pic 24-tab-round-$round; at 795 600; key Escape; check "the panel is closed" shut
  step "Processor time at rest, round $round: the panel closed"
  rest panel-closed $round
done
step "The end"
pic 25-end
