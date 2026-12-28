"""Lets common tools write small PDF files into /tmp/made. A tool that is missing or fails is named and left out."""
import os, pathlib, subprocess, traceback
out = pathlib.Path("/tmp/made"); out.mkdir(exist_ok=True); os.chdir("/tmp")
def sh(name, *command):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True)
    print(("made " if done.returncode in (0, 3) else "FAILED ") + name, done.stderr.strip()[-200:])
open("a.ps", "w").write("%!PS\n/Helvetica findfont 26 scalefont setfont 60 700 moveto (Quarterly Report) show 0.1 0.4 0.9 setrgbcolor 60 400 300 200 rectfill showpage /Helvetica findfont 26 scalefont setfont 60 700 moveto (Second Page) show showpage\n")
sh("gs 1.4", "gs", "-q", "-sDEVICE=pdfwrite", "-dCompatibilityLevel=1.4", "-o", "plain.pdf", "a.ps")
sh("gs 1.7", "gs", "-q", "-sDEVICE=pdfwrite", "-dCompatibilityLevel=1.7", "-o", out / "gs17.pdf", "a.ps")
sh("qpdf", "qpdf", "--object-streams=generate", "plain.pdf", out / "qpdf.pdf")
for bits, extra in (("128", ["--use-aes=y"]), ("256", [])):
    sh(f"qpdf {bits}", "qpdf", "--object-streams=generate", "--encrypt", "", "owner", bits, "--print=none", *extra, "--", "plain.pdf", out / f"qpdf-permissions-{bits}.pdf")
sh("qpdf 128 rc4", "qpdf", "--allow-weak-crypto", "--object-streams=generate", "--encrypt", "", "owner", "128", "--use-aes=n", "--", "plain.pdf", out / "qpdf-permissions-rc4.pdf")
sh("qpdf linear", "qpdf", "--linearize", "--object-streams=generate", "plain.pdf", out / "qpdf-linear.pdf")
sh("mutool", "mutool", "clean", "-z", "-Z", "plain.pdf", out / "mutool.pdf")
sh("mutool plain", "mutool", "clean", "-z", "plain.pdf", out / "mutool-z.pdf")
sh("pdftk", "pdftk", "plain.pdf", "output", out / "pdftk.pdf", "compress")
open("t.tex", "w").write(r"\documentclass{article}\usepackage{hyperref}\begin{document}\section{Quarterly Report}Text and $x^2$.\newpage\section{Second}More.\end{document}")
for tex in ("pdflatex", "xelatex", "lualatex"):
    sh(tex, tex, "-interaction=batchmode", f"-jobname={tex}", "t.tex")
    if os.path.exists(f"{tex}.pdf"): os.replace(f"{tex}.pdf", out / f"{tex}.pdf")
open("t.html", "w").write("<h1>Quarterly Report</h1><p>Text</p>")
sh("libreoffice", "soffice", "--headless", "--convert-to", "pdf:writer_web_pdf_Export", "--outdir", "lo", "t.html")
if os.path.exists("lo/t.pdf"): os.replace("lo/t.pdf", out / "libreoffice.pdf")
def part(name):
    def run(make):
        try: make(); print("made", name)
        except Exception as error: print("FAILED", name, repr(error)[:200])
    return run
@part("cairo")
def _():
    import cairo
    s = cairo.PDFSurface(str(out / "cairo.pdf"), 595, 842); c = cairo.Context(s); c.set_font_size(26); c.move_to(60, 100); c.show_text("Quarterly Report"); c.set_source_rgb(0.1, 0.4, 0.9); c.rectangle(60, 300, 300, 200); c.fill(); s.finish()
@part("pymupdf")
def _():
    import fitz
    d = fitz.open("plain.pdf"); d.save(str(out / "pymupdf-objstms.pdf"), garbage=3, deflate=True, use_objstms=1)
    d.save(str(out / "pymupdf-permissions.pdf"), garbage=3, deflate=True, use_objstms=1, encryption=fitz.PDF_ENCRYPT_AES_256, owner_pw="owner", user_pw="", permissions=0)
@part("pymupdf on qpdf")
def _():
    import fitz, shutil
    shutil.copy(out / "qpdf.pdf", out / "qpdf-pymupdf-note.pdf"); d = fitz.open(out / "qpdf-pymupdf-note.pdf"); d[0].draw_rect(fitz.Rect(60, 100, 300, 300), color=(1, 0, 0), fill=(1, 0, 0)); d.saveIncr()
@part("pypdf")
def _():
    import pypdf
    w = pypdf.PdfWriter(clone_from="plain.pdf"); w.write(str(out / "pypdf.pdf"))
    w = pypdf.PdfWriter(str(out / "qpdf.pdf"), incremental=True); w.pages[0].rotate(90); w.write(str(out / "qpdf-pypdf-turned.pdf"))
@part("pyhanko")
def _():
    from pyhanko.pdf_utils.incremental_writer import IncrementalPdfFileWriter
    from pyhanko.pdf_utils import generic
    for packed in (False, True):
        with open(out / "qpdf.pdf", "rb") as f:
            w = IncrementalPdfFileWriter(f); page, _ = w.find_page_for_modification(0)
            old = page.get_object(); old["/Rotate"] = generic.NumberObject(90)
            if packed:
                stream = w.prepare_object_stream(); stream.add_object(page.idnum, old); w.objects.pop((page.generation, page.idnum), None)
            else: w.update_container(old)
            with open(out / f"qpdf-pyhanko-turned{'-packed' if packed else ''}.pdf", "wb") as o: w.write(o)
@part("pikepdf")
def _():
    import pikepdf
    with pikepdf.open("plain.pdf") as d:
        d.save(out / "pikepdf.pdf", object_stream_mode=pikepdf.ObjectStreamMode.generate)
        d.save(out / "pikepdf-permissions.pdf", object_stream_mode=pikepdf.ObjectStreamMode.generate, encryption=pikepdf.Encryption(owner="owner", user="", R=6))
@part("look")
def _():
    import re, zlib
    for f in sorted(out.glob("*.pdf")):
        b = f.read_bytes(); dicts = re.findall(rb"<<(?:(?!stream).)*?/Type\s*/(ObjStm|XRef)(?:(?!stream).)*?>>\s*stream", b, re.S)
        heads = [m for m in re.findall(rb"obj\s*(<<.*?)stream", b, re.S) if b"/ObjStm" in m or b"/XRef" in m]
        print(f"{f.name:34} {len(b):7} ObjStm {sum(b'/ObjStm' in h for h in heads)} with a predictor {sum(b'/ObjStm' in h and b'/Predictor' in h for h in heads)}; XRef {sum(b'/XRef' in h for h in heads)} with a predictor {sum(b'/XRef' in h and b'/Predictor' in h for h in heads)}; Encrypt {b'/Encrypt' in b}")
