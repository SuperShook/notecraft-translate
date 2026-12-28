# -*- coding: utf-8 -*-
"""PDFium 专项：对比产品输出与参考合成器输出，定位 PDFium 读不到中文的原因。"""
import sys, json
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, verify, pikepdf, pypdfium2

cands = [
    ("产品输出", r"G:\OCRPDF\tests\out\acceptance_scan4.pdf"),
    ("仅改字体名", r"G:\OCRPDF\tests\out\_patched_fontname.pdf"),
    ("参考合成器", r"G:\OCRPDF\tests\out\ref_scan4.pdf"),
]
for label, path in cands:
    pdf = pypdfium2.PdfDocument(path)
    tp = pdf[0].get_textpage()
    txt = tp.get_text_bounded()
    print("=== %-12s PDFium=%r" % (label, txt[:60]))
    tp.close(); pdf.close()
    with pikepdf.Pdf.open(path) as p:
        page = p.pages[0]
        for k, v in page.obj["/Resources"]["/XObject"].items():
            if str(v.get("/Subtype", "")) != "/Form":
                continue
            f = v["/Resources"]["/Font"]
            for fk, fv in f.items():
                d = fv["/DescendantFonts"][0]
                c2g = d.get("/CIDToGIDMap")
                fd = d["/FontDescriptor"]
                ff = fd.get("/FontFile2")
                print("    font=%s BaseFont=%s CIDToGIDMap=%s FontFile2_len=%s Flags=%s Ascent=%s Descent=%s FontBBox=%s" % (
                    fk, fv.get("/BaseFont"),
                    "Stream" if isinstance(c2g, pikepdf.Stream) else c2g,
                    len(ff.read_bytes()) if ff is not None else None,
                    fd.get("/Flags"), fd.get("/Ascent"), fd.get("/Descent"), fd.get("/FontBBox")))
                # CIDToGIDMap 前 16 字节
                if isinstance(c2g, pikepdf.Stream):
                    print("      CIDToGIDMap raw[:16]=", c2g.read_bytes()[:16])
                print("      W[:12]=", list(d.get("/W"))[:12] if "/W" in d else None)
    print()
