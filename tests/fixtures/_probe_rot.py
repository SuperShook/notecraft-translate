# -*- coding: utf-8 -*-
import os, sys
for k in ("TMP", "TEMP"):
    os.environ[k] = r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, r"G:\OCRPDF\.deps")
import pikepdf, pymupdf

OUT = r"G:\OCRPDF\tests\out"
os.makedirs(OUT, exist_ok=True)

def make(path, rot, mb, tx, ty, size=20):
    pdf = pikepdf.new()
    pdf.add_blank_page(page_size=(mb[2]-mb[0], mb[3]-mb[1]))
    pg = pdf.pages[0]
    pg["/MediaBox"] = pikepdf.Array(mb)
    pg["/Rotate"] = rot
    font = pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/Font"), Subtype=pikepdf.Name("/Type1"),
        BaseFont=pikepdf.Name("/Helvetica")))
    pg["/Resources"] = pikepdf.Dictionary(Font=pikepdf.Dictionary(F1=font))
    ops = ("BT /F1 %d Tf 1 0 0 1 %.2f %.2f Tm (AB) Tj ET" % (size, tx, ty)).encode()
    pg["/Contents"] = pikepdf.Stream(pdf, ops)
    pdf.save(path)
    pdf.close()

for rot in (0, 90, 180, 270):
    p = os.path.join(OUT, "probe_rot%d.pdf" % rot)
    make(p, rot, [0, 0, 200, 400], 100, 300)
    d = pymupdf.open(p)
    pg = d[0]
    print("rot=%3d page.rect=%s rotation=%s" % (rot, pg.rect, pg.rotation))
    print("        search_for ->", pg.search_for("AB"))
    print("        rotmat=", pg.rotation_matrix, " derot=", pg.derotation_matrix)
    pm = pg.get_pixmap(dpi=72)
    print("        pixmap %dx%d" % (pm.width, pm.height))
    d.close()

p = os.path.join(OUT, "probe_origin.pdf")
make(p, 0, [20, 20, 220, 420], 120, 320)
d = pymupdf.open(p)
pg = d[0]
print("origin: page.rect=", pg.rect, "search:", pg.search_for("AB"))
d.close()
