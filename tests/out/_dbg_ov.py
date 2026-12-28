# -*- coding: utf-8 -*-
"""直接量 overlay 内部坐标：把 overlay 单独渲染成一个 PDF，看字落在哪。

overlay 的内部坐标 = 显示空间 y 向上，尺寸 display.width x display.height。
单独渲染时它就是一张 display 尺寸的页，可以直接和真值 bbox_px 比。
"""
import sys, json
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, coords, pikepdf, pymupdf
import numpy as np

truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))
src = r"G:\OCRPDF\tests\out\ref_scan4.pdf"
dpi = 200.0

for idx in (0, 2):
    sl = truth["scan4.pdf"][idx]
    mb = sl["media_box"]; rot = sl["rotation"]
    dw, dh = coords.display_size(mb, rot)
    with pikepdf.Pdf.open(src) as pdf:
        page = pdf.pages[idx]
        ov = page.obj["/Resources"]["/XObject"]["/OvL"]
        raw = ov.read_bytes().decode("latin-1")
        # 拆出 overlay，做成独立页（页尺寸 = display），可见
        newp = pikepdf.new()
        newp.add_blank_page(page_size=(dw, dh))
        p0 = newp.pages[0]
        p0["/MediaBox"] = pikepdf.Array([0, 0, dw, dh])
        font_ref = newp.copy_foreign(page.obj["/Resources"]["/XObject"]["/OvL"]["/Resources"]["/Font"]["/F1"])
        p0["/Resources"] = pikepdf.Dictionary(
            Font=pikepdf.Dictionary(F1=font_ref))
        p0["/Contents"] = pikepdf.Stream(newp, raw.replace("3 Tr", "0 Tr").encode("latin-1"))
        out = r"G:\OCRPDF\tests\out\_ov%d.pdf" % idx
        newp.save(out); newp.close()
    doc = pymupdf.open(out); pg = doc[0]
    pm = pg.get_pixmap(dpi=int(dpi))
    arr = np.frombuffer(pm.samples, np.uint8).reshape(pm.height, pm.width, pm.n)[:, :, :3]
    ink = (arr.mean(axis=2) < 128)
    ys, xs = np.nonzero(ink)
    print("=== page %d rot=%d overlay size=%.0fx%.0f  ink=(%d,%d,%d,%d)" % (
        idx, rot, dw, dh, xs.min(), ys.min(), xs.max(), ys.max()))
    for order, span in enumerate(sl["spans"]):
        d = coords.px_to_display_pt(span["bbox_px"], dpi)
        print("   span%d 期望 display pt=(%.1f,%.1f,%.1f,%.1f)  => px=(%.0f,%.0f,%.0f,%.0f)" % (
            order, d[0], d[1], d[2], d[3],
            d[0]*dpi/72, d[1]*dpi/72, d[2]*dpi/72, d[3]*dpi/72))
    doc.close()
