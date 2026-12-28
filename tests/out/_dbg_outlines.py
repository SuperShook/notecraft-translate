# -*- coding: utf-8 -*-
"""决定性确认：产品输出只把 FontFile2 换成「保留轮廓」的同一子集，其余不动。

若 PDFium 从 '' 变成能读中文，就证明 PDFium 失败的唯一根因是 _font.py 清空了字形轮廓。
"""
import sys, io, json
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, pikepdf, pypdfium2
from fontTools import subset as fts
from fontTools.ttLib import TTFont

SRC = r"G:\OCRPDF\tests\out\acceptance_scan4.pdf"
DST = r"G:\OCRPDF\tests\out\_p_outlines.pdf"
truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))
chars = sorted({c for sl in truth["scan4.pdf"] for sp in sl["spans"]
                for c in sp["text"] if not c.isspace()})

# 用与产品相同字符集子集化，但保留轮廓
opt = fts.Options()
opt.notdef_outline = True
opt.hinting = False
opt.drop_tables = tuple(opt.drop_tables)
tt = TTFont(r"C:\Windows\Fonts\simhei.ttf", lazy=True)
sub = fts.Subsetter(options=opt)
sub.populate(unicodes=[ord(c) for c in chars])
sub.subset(tt)
buf = io.BytesIO(); tt.save(buf)
outline_bytes = buf.getvalue()
print("保留轮廓子集 = %d bytes（产品当前为 1368 bytes）" % len(outline_bytes))

with pikepdf.Pdf.open(SRC) as pdf:
    for page in pdf.pages:
        for k, v in page.obj["/Resources"]["/XObject"].items():
            if str(v.get("/Subtype", "")) != "/Form":
                continue
            for fk, fv in v["/Resources"]["/Font"].items():
                d = fv["/DescendantFonts"][0]
                fd = d["/FontDescriptor"]
                newff = pdf.make_stream(outline_bytes)
                newff["/Length1"] = len(outline_bytes)
                fd["/FontFile2"] = pdf.make_indirect(newff)
    pdf.save(DST)

def pdfium_text(p):
    pdf = pypdfium2.PdfDocument(p)
    tp = pdf[0].get_textpage()
    t = tp.get_text_bounded()
    tp.close(); pdf.close()
    return t

print("产品原样        PDFium:", repr(pdfium_text(SRC)[:52]))
print("仅换保留轮廓字体 PDFium:", repr(pdfium_text(DST)[:52]))
