# -*- coding: utf-8 -*-
"""决定性隔离：把 coords 算出的 user 坐标画成可见方框，渲染看是否压在墨迹上。

这条链完全绕开参考合成器和 PyMuPDF 读回坐标，只验证 coords + 契约 §3 本身。
"""
import sys, json
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, coords, pikepdf, pymupdf
import numpy as np

truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))
src = r"G:\OCRPDF\tests\fixtures\scan4.pdf"

for sl in truth["scan4.pdf"]:
    idx = sl["page_index"]; dpi = sl["source"]["dpi"]
    mb = sl["media_box"]; rot = sl["rotation"]
    with pikepdf.Pdf.open(src) as pdf:
        page = pdf.pages[idx]
        ops = []
        for span in sl["spans"]:
            d = coords.px_to_display_pt(span["bbox_px"], dpi)
            u = coords.display_rect_to_user_rect(d, mb, rot)
            ops.append("q 1 0 0 RG 0.6 w %.3f %.3f %.3f %.3f re S Q" % (u[0], u[1], u[2]-u[0], u[3]-u[1]))
        page.obj["/Contents"] = pikepdf.Stream(pdf, ("\n".join(ops)).encode())
        out = r"G:\OCRPDF\tests\out\_marker%d.pdf" % idx
        pdf.save(out)
    doc = pymupdf.open(out); pg = doc[idx]
    pm = pg.get_pixmap(dpi=int(dpi)); arr = np.frombuffer(pm.samples, np.uint8).reshape(pm.height, pm.width, pm.n)[:, :, :3]
    # 红框像素：R 高 G/B 低
    red = (arr[:, :, 0] > 180) & (arr[:, :, 1] < 120) & (arr[:, :, 2] < 120)
    ys, xs = np.nonzero(red)
    print("=== p%d rot=%d mb=%s" % (idx, rot, mb))
    if len(xs) == 0:
        print("   红框不可见"); doc.close(); continue
    # 逐 span 比对：真值 bbox_px vs 对应红框
    for order, span in enumerate(sl["spans"]):
        t = span["bbox_px"]
        m = (xs >= t[0]-6) & (xs <= t[2]+6) & (ys >= t[1]-6) & (ys <= t[3]+6)
        if not m.any():
            print("   span%d 无红框覆盖" % order); continue
        print("   span%d truth=(%.0f,%.0f,%.0f,%.0f) 红框覆盖=(%.0f,%.0f,%.0f,%.0f)" % (
            order, t[0], t[1], t[2], t[3], xs[m].min(), ys[m].min(), xs[m].max(), ys[m].max()))
    doc.close()
