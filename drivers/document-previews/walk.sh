# Two ordinary files: a PDF in the window that sends it, and an RTF that a person opens from the files of a chat, which the app turns into a PDF.
# report.pdf: a page with a blue and a red field. Ghostscript wrote it, then qpdf --object-streams=generate --encrypt "" owner 128 --use-aes=y --print=none
# forbade printing. Nobody needs a password to read it.
base64 -d > /tmp/send/report.pdf <<'F'
JVBERi0xLjYKJb/3ov4KMSAwIG9iago8PCAvTWV0YWRhdGEgMTAgMCBSIC9QYWdlcyA0IDAgUiAvVHlwZSAvQ2F0YWxvZyA+PgplbmRvYmoKMiAwIG9iago8
PCAvVHlwZSAvT2JqU3RtIC9MZW5ndGggMzA0IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9OIDcgL0ZpcnN0IDQwID4+CnN0cmVhbQrnyGEEa5HsQopeTYSWTgog
GilXdKMV4PhlU1HycL742spUvJp3n0umuoQKagU70dgMdACoPkwceTtauTJ9/80a0W2EJm1zn/o5z/6Y3n6nOFA3TouEFD2e9V7O6vDWPg0zKhrQBoLNSkTV
0RQrlndigl4pUcvOzQiv6GWj1a7jgnkDr27GoPuzlSgHEU5y+hrd6tv8bZsfYJKS2ukadAY2e04l442TZIgPfBo9COKDWeRmPiI/Ro4M73CKV/FTauMaf/5m
cGp40CF8As9eiDkuo8milSwwTTz+XHQPLvdE/XjyLG5xu2EfTJO4ifUEx1d6p1Pl5I8IvLEYAKmTqKUP/c6D2wcPUhJcllrdecPt/JXyX5enpxmLm4wLngY8
WCT0YTRvdjxwIsZEAougVqdHZW5kc3RyZWFtCmVuZG9iagoxMCAwIG9iago8PCAvU3VidHlwZSAvWE1MIC9UeXBlIC9NZXRhZGF0YSAvTGVuZ3RoIDU2MCAv
RmlsdGVyIC9GbGF0ZURlY29kZSA+PgpzdHJlYW0Kk32YWdNuYOc0e17aIoxb3LWidVdH4J3BuisyAqKf6Usw2TnD7B/aYX8jrzou9d42krCnwBmejmdOKZpl
aDXN4s6n1quBy2Su88H9caMX3dm2oD4LuViXb0W4OE8wmNu+tUnnE6dn3VecwrQpBs73yoWa67HZIJFNFRYu2A1Tz/uC187NDw21rLoxblNzKTdA9RTKLjnZ
O4S6VO5X945PET4VtPPgoTv1ArVyVq4ZN/SR9xRVmyV0o8WtFNA5MTTzolIPQwcJpQd6/i8GI6J5wM6eLkvSYlJ2Eb/2Yc7QbTIzCx/yIygDsPGNUHoYBeHC
lcUcBcWX9DK3PZnUDaZM6lsLmww5YqMsd31IHnh5e5rFaYMCppHVM54QS8TzXG5zb175D8K24hb5mwEV5H1B5TILrJAtSMBlYFXVsU13LzvaI6ARejFA2e65
+91gWscfnTgJY7vh88oEEFJ30yf5Zq9N/O9+BOJ1gcNBl9UQFdO4NDZW6hKtrtfuyO+j4qd6REp/0lxSIws4QWpaxiYBL+sUZy15QXBo3p0pXtRm+fJK8pMW
fSr1AX/GLd9+86GP85J046H0boB8nJAnI7x4cCR6oOQnp22BJsfcYekuNKFCsVFSKBgGxkys0W6Qp/poVifnjKj5r01BhTlXqSygwX5j9NGVKYOAxej7EyPy
9Volw6CeWwh0DfKinhfS3hXQb7uXCcp+Wc5uaBmEdAbzMMEpNpqhKK3gkqCmncar84plbmRzdHJlYW0KZW5kb2JqCjExIDAgb2JqCjw8IC9GaWx0ZXIgL0Zs
YXRlRGVjb2RlIC9MZW5ndGggMTQ0ID4+CnN0cmVhbQpD92lHeJJUMicyiD1uBz7xGZbDwkRYcRqIs4p651eog/VewxAZihVh2MHcYkmOS7J1lq5AOXXlBw69
vlYwcXwXkifv0jBsS7fK37LTqh46zrwB6iNfiE5LDOIge1s5mN2qe8u2xl0hmaT5wtBGNDSvRVML7GfLGV+UG21Hax2fRh1I0j8iut7gpa3T/+Oh1KdlbmRz
dHJlYW0KZW5kb2JqCjEyIDAgb2JqCjw8IC9GaWx0ZXIgL0ZsYXRlRGVjb2RlIC9MZW5ndGggMTEyID4+CnN0cmVhbQrb/RBof75DwgHvfp7jgWlnxMYD8Dyu
MEAa9SbdReg9A1rEsjqAqKijqVCYXiBXQ7HOnwrVjerje/LBhBneL3jZylOpg/WRzxrL+UnTm24YrGQVJaP2q0oWVzTxr1RyGUNNnzLMEn2Xz5bBJHH4AeVN
ZW5kc3RyZWFtCmVuZG9iagoxMyAwIG9iago8PCAvQ0YgPDwgL1N0ZENGIDw8IC9BdXRoRXZlbnQgL0RvY09wZW4gL0NGTSAvQUVTVjIgL0xlbmd0aCAxNiA+
PiA+PiAvRmlsdGVyIC9TdGFuZGFyZCAvTGVuZ3RoIDEyOCAvTyA8NTY2ZmE4NzNlZTMzYzc5N2NkM2I5MDRmZGFkZjgxNGFmYTM0ZGY5YTM4ZjZlZDQxYjk4
NGUyYzZkYTJhYTZmNT4gL1AgLTIwNTYgL1IgNCAvU3RtRiAvU3RkQ0YgL1N0ckYgL1N0ZENGIC9VIDw2MDA3YTFkYjA1MTM4NzMwNDMzN2I2MWEyMzNmYWY0
MTAxMjI0NTZhOTFiYWU1MTM0MjczYTZkYjEzNGM4N2M0PiAvViA0ID4+CmVuZG9iagoxNCAwIG9iago8PCAvVHlwZSAvWFJlZiAvTGVuZ3RoIDQ4IC9GaWx0
ZXIgL0ZsYXRlRGVjb2RlIC9EZWNvZGVQYXJtcyA8PCAvQ29sdW1ucyA0IC9QcmVkaWN0b3IgMTIgPj4gL1cgWyAxIDIgMSBdIC9JbmZvIDMgMCBSIC9Sb290
IDEgMCBSIC9TaXplIDE1IC9JRCBbPDdmYmM1NTFkN2FhYTBmZjVmODAzMDIwMTIxNmZlZTMzPjwwNzlkYTFjODMxOWRmYWE2YmMzYmE3ZmZmOTYxZmU2MD5d
IC9FbmNyeXB0IDEzIDAgUiA+PgpzdHJlYW0KeJxjYgACJkYGfgYmBgYnEGsjiMXAiJv4z/j4FxMD8zSgOsYbIGIHiNBnAACbgQZhCmVuZHN0cmVhbQplbmRv
YmoKc3RhcnR4cmVmCjE4NTAKJSVFT0YK
F
mkdir -p /tmp/letter; cp /tmp/fix/* /tmp/letter/ # the sample account whose document is the RTF
printf '{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Helvetica;}}\\fs48\\ql On the left\\par\\qc In the centre\\par\\qr On the right\\par}' > /tmp/letter/document.pdf
# Without a network a sent file is never uploaded, and the app opens only files that are. The sample account has one, a PDF that it calls "Quarterly Report.pdf".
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
cat > /tmp/look.py <<'P'
"""look.py field|lines FILE : how many pixels have the blue of the page, which the blue icon of a file has not, or where each dark line stands, from 0 at the left to 100"""
import subprocess, sys
width, height = map(int, subprocess.run(["identify", "-format", "%w %h", sys.argv[2]], capture_output=True, text=True).stdout.split())
raw = subprocess.run(["convert", sys.argv[2], "-depth", "8", "rgb:-"], capture_output=True).stdout
rows = [[raw[(y * width + x) * 3:][:3] for x in range(width)] for y in range(height)]
if sys.argv[1] == "field":
    print(sum(p[0] < 50 and p[1] < 130 and p[2] > 200 for row in rows for p in row))
    sys.exit()
lines, line = [], []
for row in rows + [[]]:
    dark = [x for x, p in enumerate(row) if sum(p) < 560]
    if dark: line += dark
    elif line: lines, line = [*lines, round(100 * sum(line) / len(line) / width)], []
print(*lines)
P
cat > /tmp/press.py <<'P'
"""press.py ROLE START : the one visible element of the app with this role, whose name starts so, does its own action, as when a screen reader presses it"""
import subprocess, sys, time
import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, GLib
role, start = sys.argv[1:]
pid = int(subprocess.run(["pgrep", "-o", "-x", "Telegram.bin"], capture_output=True, text=True).stdout)
def walk(node):
    yield node
    for index in range(node.get_child_count()):
        child = node.get_child_at_index(index)
        if child: yield from walk(child)
def matches():
    desktop = Atspi.get_desktop(0)
    for app in filter(None, map(desktop.get_child_at_index, range(desktop.get_child_count()))):
        if app.get_process_id() != pid: continue
        app.clear_cache()
        yield from (node for node in walk(app) if node.get_role_name() == role and (node.get_name() or "").startswith(start))
found, why = [], ""
for _ in range(50):
    try: found, why = list(matches()), ""
    except GLib.Error as reason: found, why = [], f" ({reason})"
    if len(found) == 1: break
    time.sleep(0.2)
if len(found) != 1: sys.exit(f"{len(found)} elements are a {role} {start!r}{why}")
action = found[0].get_action_iface()
if not action or not action.get_n_actions(): sys.exit(f"{found[0].get_name()!r} has no action")
print(f"  {role} {found[0].get_name()!r} does its action")
sys.exit(not action.do_action(0))
P
offer() { printf 'file://%s\r\n' "$1" | xclip -selection clipboard -t text/uri-list -i >/dev/null 2>&1; sleep 0.3; } # the clipboard holds the file, as a file manager copies it
preview() { # preview FILE : the square at the left of the file's row, with its preview, into /tmp/preview.png
  local b; b=$(el image "$1") || return 1; set -- $b; crop $1 $2 $4 $4 /tmp/preview.png; zoom "$near" $1 $2 $4 $4; }
field() { local blue; blue=$(python3 /tmp/look.py field /tmp/preview.png); note "the preview has $blue pixels in the blue of the page"; [ "${blue:-0}" -gt 100 ]; }
in_order() { local at; at=($(python3 /tmp/look.py lines /tmp/page.png)); note "the three lines stand at ${at[*]} of 100"; [ ${#at[@]} = 3 ] && [ ${at[0]} -lt ${at[1]} ] && [ ${at[1]} -lt ${at[2]} ]; }
paste_file() { # paste_file FILE : in the chat with Alice Cooper of a fresh start, once that chat is open
  WARM=9 start a; alice; check "the chat is open" el "push button" "Alice Cooper, waiting*"; sleep 1; offer /tmp/send/$1; key ctrl+v; sleep 4; }
lab() { # opens the group Message Lab by keyboard: the search, its name, Return. If the search has no answer without a network, by role and name
  key ctrl+k; text "Message Lab"; sleep 3; key Return
  if titled "Message Lab"; then note "opened by keyboard"; return 0; fi
  key Escape; key Escape; note "the search did not open it, so by its name in the list of chats"
  open_chats "Message Lab"; titled "Message Lab"; }
titled() { local i; for i in $(seq 10); do [ "$(xdotool getwindowname "$(win)")" = "$1" ] && return 0; sleep 1; done; return 1; }
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }

step "Start the app with the sample account"
check "the sample document gets the name of a text document" rename_report
WARM=28 begin a
step "Paste a PDF that forbids printing into a chat"
names on; paste_file report.pdf; pic 01-pdf; near=02-pdf-near; check "the window names the file" preview report.pdf
step "The page of the PDF is drawn"
check "it has the blue field" field
step "Open an RTF with a line on the left, in the centre and on the right from the files of Saved Messages"
SAMPLE=/tmp/letter WARM=28 start letter; SAMPLE=/tmp/letter WARM=9 start letter; open_chats "Lab Channel" "Saved Messages"; check "the chat is open" el "push button" "Saved Messages, waiting*"; sleep 1
tap "push button" "Saved Messages, waiting*"; sleep 2; tap "radio button" Files; check "the document is among the files of the chat" el "push button" "Quarterly Report.rtf, *"; sleep 2; pic 03-rtf
rm -f /tmp/page.png; touch /tmp/mark; sleep 0.1
check "the document takes the press" python3 /tmp/press.py "push button" "Quarterly Report.rtf, "
for i in $(seq 60); do found=$(find /tmp $HOME -maxdepth 3 -name '*-*-*-*-*.pdf' -newer /tmp/mark 2>/dev/null | head -1); [ -n "$found" ] && break; sleep 0.25; done
check "the app has made a PDF of it" [ -n "$found" ]; sleep 1; pic 04-rtf-opened
step "Each line of the RTF stands on its side"
gs -q -sDEVICE=png16m -r60 -dLastPage=1 -o /tmp/page.png "$found" && convert /tmp/page.png -crop 510x200+0+0 +repage /tmp/page.png
check "left, centre, right" in_order
command display -geometry +300+200 -title "First page of the PDF" /tmp/page.png & shown=$!
check "the page is shown" timeout 10 xdotool search --sync --onlyvisible --name '^First page of the PDF$' windowraise; sleep 1; pic 05-rtf-page; kill $shown; wait $shown 2>/dev/null

# Processor time at rest, in the group Message Lab, where nothing moves by itself. The app starts anew without accessibility, which would cost processor time of its own.
step "Open the group Message Lab in a new account and wait until it is quiet"
names on; export TG_OFFLINE_SEED_MESSAGES=1 TG_OFFLINE_SEED_ONLINE=1; WARM=28 start c; WARM=20 start c; check "the group is in the list" el "push button" "Message Lab, *"
names off; WARM=20 start c; check "the group is open" lab; sleep 10; pic 40-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
done
pic 41-end
