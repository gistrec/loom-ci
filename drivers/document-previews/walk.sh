# The previews of two ordinary files in the window that sends them.
# report.pdf: a page with a blue and a red field. Ghostscript wrote it, then qpdf --object-streams=generate --encrypt "" owner 128 --use-aes=y --print=none
# forbade printing. Nobody needs a password to read it. letter.rtf: a line on the left, one in the centre and one on the right.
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
printf '{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Helvetica;}}\\fs14\\ql MMM\\par\\qc MMM\\par\\qr MMM\\par}' > /tmp/send/letter.rtf
cat > /tmp/look.py <<'P'
"""look.py fields|lines FILE : how many pixels are blue and red, or where each dark line stands, from 0 at the left to 100"""
import subprocess, sys
width, height = map(int, subprocess.run(["identify", "-format", "%w %h", sys.argv[2]], capture_output=True, text=True).stdout.split())
raw = subprocess.run(["convert", sys.argv[2], "-depth", "8", "rgb:-"], capture_output=True).stdout
rows = [[raw[(y * width + x) * 3:][:3] for x in range(width)] for y in range(height)]
if sys.argv[1] == "fields":
    print(sum(p[2] > 180 and p[0] < 90 for row in rows for p in row), sum(p[0] > 180 and p[2] < 90 for row in rows for p in row))
    sys.exit()
lines, line = [], []
for row in rows + [[]]:
    dark = [x for x, p in enumerate(row) if sum(p) < 560]
    if dark: line += dark
    elif line: lines, line = [*lines, round(100 * sum(line) / len(line) / width)], []
print(*lines)
P
offer() { printf 'file://%s\r\n' "$1" | xclip -selection clipboard -t text/uri-list -i >/dev/null 2>&1; sleep 0.3; } # the clipboard holds the file, as a file manager copies it
preview() { # preview FILE : the square at the left of the file's row, with its preview, into /tmp/preview.png
  local b; b=$(el image "$1") || return 1; set -- $b; crop $1 $2 $4 $4 /tmp/preview.png; zoom "$near" $1 $2 $4 $4; }
fields() { local blue red; read blue red < <(python3 /tmp/look.py fields /tmp/preview.png); note "the preview has $blue blue and $red red pixels"; [ "$blue" -gt 100 ] && [ "$red" -gt 50 ]; }
in_order() { local at; at=($(python3 /tmp/look.py lines /tmp/preview.png)); note "the three lines stand at ${at[*]} of 100"; [ ${#at[@]} = 3 ] && [ ${at[0]} -lt ${at[1]} ] && [ ${at[1]} -lt ${at[2]} ]; }
paste_file() { # paste_file FILE : in the chat with Alice Cooper of a fresh start, once that chat is open
  WARM=9 start a; alice; check "the chat is open" el "push button" "Alice Cooper, waiting*"; sleep 1; offer /tmp/send/$1; key ctrl+v; sleep 4; }
titled() { local i; for i in $(seq 10); do [ "$(xdotool getwindowname "$(win)")" = "$1" ] && return 0; sleep 1; done; return 1; }
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }

step "Start the app with the sample account"
WARM=28 begin a
step "Paste a PDF that forbids printing into a chat"
names on; paste_file report.pdf; pic 01-pdf; near=02-pdf-near; check "the window names the file" preview report.pdf
step "The page of the PDF is drawn"
check "it has the blue and the red field" fields
step "Paste an RTF with a line on the left, in the centre and on the right"
rm -f /tmp/preview.png; paste_file letter.rtf; pic 03-rtf; near=04-rtf-near; check "the window names the file" preview letter.rtf
step "Each line of the RTF stands on its side"
check "left, centre, right" in_order

# Processor time at rest, in the group Message Lab, where nothing moves by itself. Its place is found by its name, then the app starts anew without accessibility, which would cost processor time of its own.
step "Open the group Message Lab in a new account and wait until it is quiet"
names on; export TG_OFFLINE_SEED_MESSAGES=1 TG_OFFLINE_SEED_ONLINE=1; WARM=28 start c; WARM=20 start c; spot group "push button" "Message Lab, *"
names off; WARM=20 start c; click $group; check "the group is open" titled "Message Lab"; sleep 10; pic 40-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
done
pic 41-end
