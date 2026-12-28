# -*- coding: utf-8 -*-
"""判定 search_for 返回的坐标系：在非对称位置放一个字，看 4 个旋转下的返回是否相同。

若相同 -> 读回空间（未旋转、原点归零）；若随旋转变化 -> 显示空间。
"""
import sys
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, pikepdf, pymupdf

OUT = r"G:\OCRPDF\tests\out"

def make(path, rot, mb, tx, ty):
    pdf = pikepdf.new()
    pdf.add_blank_page(page_size=(mb[2]-mb[0], mb[3]-mb[1]))
    pg = pdf.pages[0]
    pg["/MediaBox"] = pikepdf.Array(mb)
    pg["/Rotate"] = rot
    font = pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/Font"), Subtype=pikepdf.Name("/Type1"),
        BaseFont=pikepdf.Name("/Helvetica")))
    pg["/Resources"] = pikepdf.Dictionary(Font=pikepdf.Dictionary(F1=font))
    ops = ("BT /F1 20 Tf 1 0 0 1 %.2f %.2f Tm (AB) Tj ET" % (tx, ty)).encode()
    pg["/Contents"] = pikepdf.Stream(pdf, ops)
    pdf.save(path); pdf.close()

# 非对称：离左边 60、离下边 100（media 200x400）
for rot in (0, 90, 180, 270):
    p = OUT + r"\sf%d.pdf" % rot
    make(p, rot, [0, 0, 200, 400], 60, 100)
    d = pymupdf.open(p); pg = d[0]
    hits = pg.search_for("AB")
    print("rot=%3d page.rect=%-28s rotation=%d  hit=%s" % (
        rot, str(pg.rect), pg.rotation,
        [tuple(round(v,2) for v in h) for h in hits]))
    d.close()

print()
print("若四行 hit 完全相同 => 读回空间（未旋转/原点归零），A4 用 expected_reading_rect 正确")
