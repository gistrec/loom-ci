# Everything is found by role and name, over the accessibility bus that screen readers use. The mouse then clicks the middle of the element.
cat > /tmp/names.py <<'P'
"""names.py on|off                 turns accessibility on or off for the session
names.py tree                   prints role, name and place of every element that has a name and a size
names.py el ROLE NAME [N]       prints x, y, width and height of the Nth such element; NAME may be A|B, and A* is a name that starts with A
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
            if box.width > 0 and box.height > 0: found.append((node.get_role_name(), name, left + box.x, top + box.y, box.width, box.height))
    return found

def named(role, names, found):
    fits = lambda name: any(name.startswith(n[:-1]) if n.endswith("*") else name == n for n in names.split("|"))
    return [e for e in found if e[0] == role and fits(e[1])]

if sys.argv[1] == "tree":
    for e in elements(): print(" ", e[0], repr(e[1][:70]), *e[2:])
    sys.exit()
if sys.argv[1] == "press":
    # Prints everything below the element with its actions and does the first action of the first that has one, as a screen reader does.
    pid = int(run("pgrep", "-ox", "Telegram.bin") or 0); desktop = Atspi.get_desktop(0); apps = [desktop.get_child_at_index(i) for i in range(desktop.get_child_count())]
    top = next(n for a in apps if a and a.get_process_id() == pid for n in walk(a) if n.get_role_name() == sys.argv[2] and (n.get_name() or "").startswith(sys.argv[3]))
    done = False
    for n in walk(top):
        act = n.get_action_iface(); names_ = [act.get_action_name(i) for i in range(act.get_n_actions())] if act else []
        print(" ", n.get_role_name(), repr(n.get_name()), names_)
        if names_ and not done: done = act.do_action(0); print("  did", names_[0], done)
    sys.exit(not done)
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
names() { MAIN=$(win) python3 /tmp/names.py "$@"; }
el() { names el "$@" 2>>/tmp/names.log; }              # el ROLE NAME [N] : x y width height
mid() { echo $(( $1 + $3 / 2 )) $(( $2 + $4 / 2 )); }  # mid x y width height : its middle
tap() { local b; if b=$(el "$@"); then click $(mid $b); else check "there is $1 $2" false; return 1; fi; } # tap ROLE NAME [N]
tree() { echo "##### $1"; names tree; echo "#####"; } # tree WHAT : the names of all elements, for the log

# The files: text with fonts inside, a scan, Chinese letters whose font the system has to give, a damaged file and one with a password.
cat > /tmp/files.py <<'P'
import random, sys
def pdf(objects, more=b""):
    file, places = b"%PDF-1.7\n", []
    for number, body in enumerate(objects, 1):
        places.append(len(file)); file += b"%d 0 obj\n" % number + body + b"\nendobj\n"
    table = b"".join(b"%010d 00000 n \n" % place for place in places)
    return file + b"xref\n0 %d\n0000000000 65535 f \n" % (len(places) + 1) + table + b"trailer\n<</Size %d/Root 1 0 R%s>>\nstartxref\n%d\n%%%%EOF\n" % (len(places) + 1, more, len(file))
def stream(body, head=b""): return b"<<%s/Length %d>>stream\n" % (head, len(body)) + body + b"\nendstream"
def page(resources, content, more=(), end=b""):
    return pdf([b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 595 842]>>",
                b"<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<<%s>>>>" % resources, stream(content), *more], end)
photo = open("/tmp/fix/photo.jpg", "rb").read()
open("/tmp/send/scan.pdf", "wb").write(page(b"/XObject<</I 5 0 R>>", b"555 0 0 802 20 20 cm /I Do", [stream(photo, b"/Subtype/Image/Width 1280/Height 720/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode")]))
random.seed(1)
lines = b"".join(b"<" + b"".join(b"%02x%02x" % (0xB0 + random.randrange(39), 0xA1 + random.randrange(94)) for _ in range(24)) + b"> Tj T*\n" for _ in range(36))
font = b"/Font<</F<</Type/Font/Subtype/Type0/BaseFont/Song/Encoding/GBK-EUC-H/DescendantFonts[<</Type/Font/Subtype/CIDFontType0/BaseFont/Song/CIDSystemInfo<<>>/DW 1000>>]>>>>"
open("/tmp/send/chinese.pdf", "wb").write(page(font, b"BT /F 20 Tf 22 TL 50 790 Td " + lines + b"ET"))
# No password opens this one, because its checksums /O and /U belong to none.
lock = b"/Encrypt<</Filter/Standard/V 2/R 3/Length 128/P -4/O<%s>/U<%s>>>/ID[<%s><%s>]" % (b"11" * 32, b"22" * 32, b"33" * 16, b"33" * 16)
open("/tmp/send/locked.pdf", "wb").write(page(b"", b"1 0 0 rg 60 60 400 400 re f", end=lock))
open("/tmp/send/broken.pdf", "wb").write(b"%PDF-1.7\n" + bytes(random.randrange(256) for _ in range(4000)))
P
cat > /tmp/report.ps <<'P'
%!PS
/body { /Helvetica findfont 14 scalefont setfont 0 1 34 { /n exch def 60 760 n 20 mul sub moveto (Line ) show n 10 string cvs show (: the quarterly numbers of every department, with their sum) show } for } def
/Helvetica-Bold findfont 26 scalefont setfont 60 795 moveto (Quarterly Report) show body
0.1 0.4 0.9 setrgbcolor 60 30 90 30 rectfill 0.9 0.3 0.2 setrgbcolor 170 30 200 30 rectfill showpage
/Times-Roman findfont 26 scalefont setfont 60 795 moveto (Second Page) show body showpage
P
cat > /tmp/make.sh <<'P'
gs -q -sDEVICE=pdfwrite -sPAPERSIZE=a4 -o /tmp/send/report.pdf /tmp/report.ps
python3 /tmp/files.py
cp /tmp/send/report.pdf /tmp/fix/document.pdf # the delivered file of the sample account
P
bash /tmp/make.sh; ls -l /tmp/send/*.pdf
offer() { printf 'file://%s\r\n' "$1" | xclip -selection clipboard -t text/uri-list -i >/dev/null 2>&1; sleep 0.3; } # offer FILE : the clipboard holds the file, as a file manager copies it


# seen NAME x y width height : the checksum and the number of colors of what an element shows, as soon as it stands still
seen() { local last= now i; for i in $(seq 20); do import -window root -crop "$4x$5+$2+$3" +repage /tmp/seen.png; now=$(convert /tmp/seen.png rgb:- | md5sum | cut -c1-12); [ "$now" = "$last" ] && break; last=$now; sleep 0.4; done
  COLORS=$(identify -format %k /tmp/seen.png); note "$1: $now, $COLORS colors"; }
drawn() { [ "$COLORS" -gt 40 ]; }

step "Start the app with the sample account"
WARM=28 begin a
names on; sleep 2
step "Open the chat with Alice Cooper"
stop; WARM=9 start a; tap "push button" "Alice Cooper, *"; sleep 1; check "the chat is open" el entry "Write a message..."; pic 01-chat
for file in report scan chinese broken locked; do
  step "Paste $file.pdf and send it"
  offer /tmp/send/$file.pdf; key ctrl+v; sleep 3
  if b=$(el image "$file.pdf"); then seen "the preview of $file.pdf" $b; case $file in report|scan|chinese) check "the page is drawn" drawn;; esac; else check "the send window shows $file.pdf" false; fi
  pic $file-send-window; key Return; sleep 2; check "$file.pdf is in the chat" el panel "$file.pdf, *"
done
pic all-in-the-chat
step "Open the menu of the delivered report"
stop; WARM=9 start a; tap "push button" "Saved Messages, *"; sleep 1.5; pic saved; tree saved
if b=$(el panel "Quarterly Report.pdf, *"); then rclick $(mid $b); sleep 1.5; pic menu; tree menu; key Escape; else check "the report is there" false; fi
windows() { xprop -root _NET_CLIENT_LIST; ps -eo comm | sort | uniq -c | sort -rn | head -30; ls -lt /tmp | head -8; }
opened() { xprop -root _NET_CLIENT_LIST; ps -eo args | grep -iE 'sushi|thunar|previewer' | grep -v grep; tree "$1"; pic "$1"; }
grep -l NautilusPreviewer /usr/share/dbus-1/services/*
step "The files of the chat"
tap "push button" "Saved Messages, waiting*"; sleep 2.5; pic profile; tree profile
for tab in "radio button" "push button" "page tab"; do if b=$(el "$tab" "Files*"); then note "tab as $tab"; click $(mid $b); sleep 2; pic files; tree files; break; fi; done
tap "push button" "Quarterly Report.pdf, *"; sleep 3; tree fetched
step "Open the report with a second click"
touch /tmp/before-open; tap "push button" "Quarterly Report.pdf, *"; sleep 10; opened second-click; find / -xdev -newer /tmp/before-open \( -name '*.png' -o -name '*.pdf' \) -not -path '/proc/*' 2>/dev/null | head; key Escape
step "The menu of the row"
b=$(el "push button" "Quarterly Report.pdf, *") && { rclick $(mid $b); sleep 1.5; pic row-menu; tree row-menu; key Escape; }
step "The previewer by itself"
gdbus call --session --timeout 20 --dest org.gnome.NautilusPreviewer --object-path /org/gnome/NautilusPreviewer --method org.gnome.NautilusPreviewer2.ShowFile file:///tmp/fix/photo.png '' false 2>&1; sleep 6; opened previewer; tail -5 /tmp/dbus*.log 2>/dev/null; key Escape
step "Start again: the previews are still there"
stop; WARM=9 start a; tap "push button" "Alice Cooper, *"; sleep 2; for file in report scan chinese; do check "$file.pdf is in the chat" el panel "$file.pdf, *"; done; pic again; tree again
