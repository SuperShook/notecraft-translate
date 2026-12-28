# -*- coding: utf-8 -*-
"""决定性测试：把参考合成器的文字层改成可见（3 Tr -> 0 Tr），渲染后直接看墨迹。

完全不经过任何坐标换算：可见文字落点和扫描墨迹是否重合，一眼就能判定。
"""
import sys, json, re
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
sys.path.insert(0, r"G:\OCRPDF\tests\reference")
import env, coords, pikepdf, pymupdf
import numpy as np

truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))
src = r"G:\OCRPDF\tests\out\ref_scan4.pdf"
dpi = 200.0

for idx in range(4):
    sl = truth["scan4.pdf"][idx]
    with pikepdf.Pdf.open(src) as pdf:
        page = pdf.pages[idx]
        # 把 overlay 的 3 Tr 改成 0 Tr（可见），并染成红色便于区分
        ov = page.obj["/Resources"]["/XObject"]["/OvL"]
        raw = ov.read_bytes().decode("latin-1")
        raw = raw.replace("3 Tr", "0 Tr")
        raw = raw.replace("BT", "BT 1 0 0 rg", 1)
        ov.write(raw.encode("latin-1"))
        out = r"G:\OCRPDF\tests\out\_vis%d.pdf" % idx
        pdf.save(out)
    doc = pymupdf.open(out)
    pm = doc[idx].get_pixmap(dpi=int(dpi))
    arr = np.frombuffer(pm.samples, np.uint8).reshape(pm.height, pm.width, pm.n)[:, :, :3]
    doc.close()
    red = (arr[:, :, 0] > 150) & (arr[:, :, 1] < 110) & (arr[:, :, 2] < 110)
    ys, xs = np.nonzero(red)
    print("=== page %d rot=%d" % (idx, sl["rotation"]))
    if len(xs) == 0:
        print("   红色文字不可见"); continue
    print("   红字整体外接=(%d,%d,%d,%d)" % (xs.min(), ys.min(), xs.max(), ys.max()))
    for order, span in enumerate(sl["spans"]):
        t = span["bbox_px"]
        print("   span%d 真值=(%.0f,%.0f,%.0f,%.0f)" % (order, t[0], t[1], t[2], t[3]))
