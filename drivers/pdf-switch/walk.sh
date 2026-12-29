# PDF files in the window that sends them and in the chat: the app draws their first page.
# Text with fonts inside, a scan, Chinese letters whose font the system has to give, a damaged file, one with a password, and a scan in JPEG 2000, which only rust/pdf draws.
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
jpx = open("/tmp/photo.jp2", "rb").read()
open("/tmp/send/jpeg2000.pdf", "wb").write(page(b"/XObject<</I 5 0 R>>", b"555 0 0 802 20 20 cm /I Do", [stream(jpx, b"/Subtype/Image/Width 640/Height 360/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/JPXDecode")]))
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
ffmpeg -loglevel error -y -i /tmp/fix/photo.jpg -vf scale=640:360 -pix_fmt rgb24 -c:v jpeg2000 -frames:v 1 -update 1 /tmp/photo.jp2; file /tmp/photo.jp2
python3 /tmp/files.py
P
bash /tmp/make.sh; ls -l /tmp/send/*.pdf
offer() { printf 'file://%s\r\n' "$1" | xclip -selection clipboard -t text/uri-list -i >/dev/null 2>&1; sleep 0.3; } # the clipboard holds the file, as a file manager copies it
seen() { # seen WHAT X Y W H : the checksum and the number of colors of the square at the left of a row, once it stands still
  local last= now i; for i in $(seq 20); do crop $2 $3 $5 $5 /tmp/seen.png; now=$(convert /tmp/seen.png rgb:- | md5sum | cut -c1-12); [ "$now" = "$last" ] && break; last=$now; sleep 0.4; done
  COLORS=$(identify -format %k /tmp/seen.png); note "$1: $now, $COLORS colors"; }
shows() { # shows FILE COLORS : pastes the file into the open chat, looks at its preview in the send window and sends it
  offer /tmp/send/$1; key ctrl+v; sleep 3
  local b; b=$(el image "$1") || { check "the send window names $1" false; return; }
  seen "the preview of $1" $b; pic ${1%.pdf}; [ -z "${2:-}" ] || check "the page is drawn" [ "$COLORS" -gt $2 ]
  key Return; sleep 2; check "$1 is in the chat" el panel "$1, *"; }

lab() { # opens the group Message Lab by keyboard: the search, its name, Return. If the search has no answer without a network, by role and name
  key ctrl+k; text "Message Lab"; sleep 3; key Return
  if titled "Message Lab"; then note "opened by keyboard"; return 0; fi
  key Escape; key Escape; note "the search did not open it, so by its name in the list of chats"
  open_chats "Message Lab"; titled "Message Lab"; }
titled() { local i; for i in $(seq 10); do [ "$(xdotool getwindowname "$(win)")" = "$1" ] && return 0; sleep 1; done; return 1; }
away() { w=$(win); xdotool windowminimize $w; rest minimised $round; xdotool windowactivate --sync $w; sleep 2; }

step "Start the app with the sample account"
WARM=28 begin a; names on; WARM=9 start a; alice; check "the chat is open" el "push button" "Alice Cooper, waiting*"; sleep 1
step "Send a PDF with text and colors"
shows report.pdf 40
step "Send a PDF with a scanned page"
shows scan.pdf 40
step "Send a PDF with Chinese text whose font is not in the file"
shows chinese.pdf 40
step "Send a damaged PDF"
shows broken.pdf
step "Send a PDF that needs a password"
shows locked.pdf
pic in-the-chat
step "Send a PDF with a scanned page in JPEG 2000"
shows jpeg2000.pdf 40
step "Start again: the chat still has the files"
WARM=9 start a; alice; for file in report scan chinese jpeg2000; do check "$file.pdf is in the chat" el panel "$file.pdf, *"; done; sleep 2; pic again

# Processor time at rest, in the group Message Lab, where nothing moves by itself. The app starts anew without accessibility, which would cost processor time of its own.
step "Open the group Message Lab in a new account and wait until it is quiet"
names on; export TG_OFFLINE_SEED_MESSAGES=1 TG_OFFLINE_SEED_ONLINE=1; WARM=28 start c; WARM=20 start c; check "the group is in the list" el "push button" "Message Lab, *"
names off; WARM=20 start c; check "the group is open" lab; sleep 10; pic 40-quiet-chat
for round in 1 2; do
  step "Processor time at rest, round $round"
  rest open $round; away
done
pic 41-end
