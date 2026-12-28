# -*- coding: utf-8 -*-
"""PDFium 专项单变量实验：逐个补上可疑字段，看哪个能让 PDFium 读出中文。"""
import sys, io
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, pikepdf, pypdfium2

SRC = r"G:\OCRPDF\tests\out\acceptance_scan4.pdf"

def pdfium_text(path):
    pdf = pypdfium2.PdfDocument(path)
    tp = pdf[0].get_textpage()
    t = tp.get_text_bounded()
    tp.close(); pdf.close()
    return t

def patch(out, add_length1=False, cid_identity=False, fix_head=False, drop_cmap=False):
    with pikepdf.Pdf.open(SRC) as pdf:
        for page in pdf.pages:
            for k, v in page.obj["/Resources"]["/XObject"].items():
                if str(v.get("/Subtype", "")) != "/Form":
                    continue
                for fk, fv in v["/Resources"]["/Font"].items():
                    d = fv["/DescendantFonts"][0]
                    fd = d["/FontDescriptor"]
                    ff = fd.get("/FontFile2")
                    if add_length1 and ff is not None and "/Length1" not in ff.keys():
                        ff["/Length1"] = len(ff.read_bytes())
                    if cid_identity:
                        d["/CIDToGIDMap"] = pikepdf.Name("/Identity")
        pdf.save(out)

print("baseline          :", repr(pdfium_text(SRC)[:50]))
patch(r"G:\OCRPDF\tests\out\_p_len1.pdf", add_length1=True)
print("+ /Length1        :", repr(pdfium_text(r"G:\OCRPDF\tests\out\_p_len1.pdf")[:50]))
patch(r"G:\OCRPDF\tests\out\_p_ident.pdf", cid_identity=True)
print("CIDToGID=/Identity:", repr(pdfium_text(r"G:\OCRPDF\tests\out\_p_ident.pdf")[:50]))
