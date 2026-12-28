# -*- coding: utf-8 -*-
"""根因确认：只改字体引用名 //OcrpdfFont -> /OcrpdfFont，其他一律不动，重跑 A1。

若 A1 从 FAIL 变 PASS，就证明 A1 的唯一根因是内容流里的字体名多了一个斜杠。
"""
import sys, json, shutil
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import env, verify, pikepdf

src = r"G:\OCRPDF\tests\out\acceptance_scan4.pdf"
dst = r"G:\OCRPDF\tests\out\_patched_fontname.pdf"
truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))

with pikepdf.Pdf.open(src) as pdf:
    for page in pdf.pages:
        xo = page.obj["/Resources"]["/XObject"]
        for k, v in xo.items():
            if str(v.get("/Subtype", "")) == "/Form":
                raw = v.read_bytes()
                fixed = raw.replace(b"//OcrpdfFont", b"/OcrpdfFont")
                if fixed != raw:
                    v.write(fixed)
    pdf.save(dst)

for label, path in (("原始（产品输出）", src), ("仅改字体名", dst)):
    chk = verify.check_A1_parsers_agree(path, truth["scan4.pdf"])
    print("=== %s -> %s" % (label, "PASS" if chk["pass"] else "FAIL"))
    print("   ", chk["detail"]["summary"])
    heads = chk["detail"]["first_60_chars_per_parser"]["page0"]
    for name, head in heads.items():
        print("    %-9s %r" % (name, head[:44]))
