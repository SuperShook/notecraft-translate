# -*- coding: utf-8 -*-
"""判定产品嵌入的子集字体是否合法（PDFium 读不到中文的疑似根因）。"""
import sys, io
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, pikepdf
from fontTools.ttLib import TTFont

for label, path in (("产品输出", r"G:\OCRPDF\tests\out\acceptance_scan4.pdf"),
                    ("参考合成器", r"G:\OCRPDF\tests\out\ref_scan4.pdf")):
    with pikepdf.Pdf.open(path) as pdf:
        page = pdf.pages[0]
        for k, v in page.obj["/Resources"]["/XObject"].items():
            if str(v.get("/Subtype", "")) != "/Form":
                continue
            for fk, fv in v["/Resources"]["/Font"].items():
                d = fv["/DescendantFonts"][0]
                ff = d["/FontDescriptor"].get("/FontFile2")
                if ff is None:
                    print(label, "无 FontFile2"); continue
                data = ff.read_bytes()
                print("=== %s  FontFile2 = %d bytes  /Length1=%s" % (label, len(data), ff.get("/Length1")))
                try:
                    f = TTFont(io.BytesIO(data))
                    upem = f["head"].unitsPerEm
                    n_glyphs = f["maxp"].numGlyphs
                    cmap = f.getBestCmap() or {}
                    print("    OK: upem=%d numGlyphs=%d cmap_entries=%d" % (upem, n_glyphs, len(cmap)))
                    print("    head.yMin/yMax=%s/%s hhea.ascent=%s descent=%s" % (
                        f["head"].yMin, f["head"].yMax, f["hhea"].ascent, f["hhea"].descent))
                    cids = [c for c in range(1, 60)]
                    print("    has glyf=%s has CFF=%s" % ("glyf" in f, "CFF " in f))
                    f.close()
                except Exception as e:
                    print("    FONT PARSE FAILED: %r" % (e,))
                break
    print()
