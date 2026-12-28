# -*- coding: utf-8 -*-
"""检查产品嵌入子集的字形轮廓是否被清空（FontFile2 仅 1368 字节，52 个字形）。"""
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
                ff = fv["/DescendantFonts"][0]["/FontDescriptor"].get("/FontFile2")
                data = ff.read_bytes()
                f = TTFont(io.BytesIO(data))
                glyf = f["glyf"]
                order = f.getGlyphOrder()
                empty = 0
                nonempty = 0
                sample = []
                for gname in order:
                    g = glyf[gname]
                    if g.numberOfContours == 0:
                        empty += 1
                    else:
                        nonempty += 1
                        if len(sample) < 3:
                            sample.append((gname, g.numberOfContours))
                print("=== %s: %d bytes, %d glyphs -> 有轮廓 %d / 空 %d" % (
                    label, len(data), len(order), nonempty, empty))
                print("    样例有轮廓字形:", sample)
                print("    tables:", sorted(f.keys()))
                f.close()
                break
    print()
