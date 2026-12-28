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

# Text documents are opened in the preview, which makes a PDF of them and keeps it in a file as long as it is open. The two apps have to make the same files.
# Without a network a sent file is never uploaded, and a click opens only files that are. The sample account has one, a PDF that it calls "Quarterly Report.pdf".
# Its bytes come from the folder of the walk, but its name stands in the app. So the walk changes that name in both apps, and nothing else in them: .pdf becomes .rtf.
rename_report() { python3 - <<'P'
import pathlib
old, new, changed = b"Quarterly Report.pdf\0", b"Quarterly Report.rtf\0", 0
for path in pathlib.Path("/app").rglob("*"):
    if path.is_symlink() or not path.is_file() or path.stat().st_size < 1 << 20: continue
    data = path.read_bytes()
    if old in data:
        with path.open("r+b") as file:
            at = data.find(old)
            while at >= 0:
                file.seek(at); file.write(new); changed += 1
                at = data.find(old, at + 1)
        print(f"{path}: the name of the sample document")
print(f"{changed} places changed")
raise SystemExit(changed == 0)
P
}
cat > /tmp/files.py <<'P'
def rtf(body): return r"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}{\f1 Courier New;}{\f2 Nowhere Sans;}}{\colortbl;\red200\green30\blue30;\red20\green60\blue200;\red255\green240\blue120;}" + body + "}"
def letters(text): return "".join(c if ord(c) < 128 else rf"\u{ord(c)}?" for c in text)
styled = letters(r"\qc\b\fs40 Quarterly Report\b0\fs24\par\ql Plain, \b bold\b0 , \i slanted\i0 , \ul underlined\ulnone , \strike struck\strike0 , \cf1 red\cf2 , blue\cf0 , \f1 even letters\f0 , \f2 a font that nobody has\f0 .\par\qr To the right\par\ql "
                 "Привет, мир: ёлка, й и и\u0306. Čeština, e\u0301 and é, 漢字かな交じり文.\\par Tabs:\\tab one\\tab two\\par ")
open("/tmp/styled/document.pdf", "w").write(rtf(styled))
line = letters(r"The numbers of every department with their sum and a long sentence that has to be broken at the end of the line, \b как и эта\b0 , {}.\par ")
open("/tmp/long/document.pdf", "w").write(rtf("".join(line.replace("{}", str(n)) for n in range(1500))))
open("/tmp/arabic/document.pdf", "w").write(rtf(letters("مرحبا بالعالم. This text needs shaping, so it stays plain text.")))
P
for kind in styled long arabic; do mkdir -p /tmp/$kind; cp /tmp/fix/* /tmp/$kind/; done
python3 /tmp/files.py; ls -l /tmp/*/document.pdf
look() { echo "##### $1"; names tree 2>&1; echo "#####"; pic $1; }
document() { # document KIND ENDING : opens the document in an account of its own and keeps what the preview has made
  local kind=$1 ending=$2 box found i
  SAMPLE=/tmp/$kind WARM=28 start $kind; SAMPLE=/tmp/$kind WARM=9 start $kind; alice; look $kind-chat
  box=$(el panel "Quarterly Report.rtf*") || { check "the document is in the chat" false; return 0; }
  set -- $box; touch /tmp/mark; sleep 0.1; click $(( $1 + 50 )) $(( $2 + 29 ))
  for i in $(seq 60); do found=$(find /tmp $HOME -maxdepth 3 \( -name '*-*-*-*-*.pdf' -o -name '*-*-*-*-*.txt' \) -newer /tmp/mark 2>/dev/null | head -1); [ -n "$found" ] && break; sleep 0.25; done
  check "the preview has made a document" test -n "$found"; [ -n "$found" ] || { look $kind-nothing; return 0; }
  sleep 1; cp "$found" "$OUT/$kind.${found##*.}"
  check "it is a $ending" test "${found##*.}" = $ending
  note "$kind: ${found##*.}, $(stat -c %s "$found") bytes, sha256 $(sha256sum < "$found" | cut -d' ' -f1)"
  sleep 2; pic $kind-open
  if [ $ending = pdf ]; then
    note "$kind: $(gs -q -dNODISPLAY -dNOSAFER -c "($found) (r) file runpdfbegin pdfpagecount = quit") pages"
    gs -q -sDEVICE=jpeg -r80 -dLastPage=1 -o "$OUT/$kind-page.jpg" "$found" && echo $kind-page >> "$OUT/pictures.txt"
  fi
  key Escape; sleep 1; }

step "Start the app with the sample account"
check "the sample document gets the name of a text document" rename_report
names on; WARM=20 begin a
step "Open an RTF document with styles, other fonts and letters"
document styled pdf
step "Open a long RTF document"
document long pdf
step "Open an RTF document in Arabic, which stays text"
document arabic txt
