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
page() { # page KIND : shows the first page of the PDF that the app wrote, drawn by Ghostscript, in a window of its own
  gs -q -sDEVICE=png16m -r80 -dLastPage=1 -o /tmp/page.png /tmp/seen.pdf || { check "the PDF can be drawn" false; return 0; }
  convert /tmp/page.png -crop 680x700+0+0 +repage /tmp/page.png
  command display -geometry +300+40 -title "First page of the PDF" /tmp/page.png & local shown=$!
  check "the page is shown" timeout 10 xdotool search --sync --onlyvisible --name '^First page of the PDF$' windowraise; sleep 1; pic $1-page
  kill $shown; wait $shown 2>/dev/null; sleep 0.5; }
document() { # document KIND ENDING : opens the document in an account of its own and keeps what the preview has made
  local kind=$1 ending=$2 box found i
  SAMPLE=/tmp/$kind WARM=28 start $kind; SAMPLE=/tmp/$kind WARM=9 start $kind; alice; look $kind-chat
  box=$(el panel "Quarterly Report.rtf*") || { check "the document is in the chat" false; return 0; }
  set -- $box; touch /tmp/mark; sleep 0.1; click $(( $1 + 50 )) $(( $2 + 29 ))
  for i in $(seq 60); do found=$(find /tmp $HOME -maxdepth 3 \( -name '*-*-*-*-*.pdf' -o -name '*-*-*-*-*.txt' \) -newer /tmp/mark 2>/dev/null | head -1); [ -n "$found" ] && break; sleep 0.25; done
  check "the preview has made a document" test -n "$found"; [ -n "$found" ] || { look $kind-nothing; return 0; }
  sleep 1; cp "$found" /tmp/seen.${found##*.}
  check "it is a $ending" test "${found##*.}" = $ending
  note "$kind: ${found##*.}, $(stat -c %s "$found") bytes, sha256 $(sha256sum < "$found" | cut -d' ' -f1)"
  sleep 2; pic $kind-open
  if [ $ending = pdf ]; then
    note "$kind: $(gs -q -dNODISPLAY -dNOSAFER -c "($found) (r) file runpdfbegin pdfpagecount = quit") pages"
    page $kind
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
