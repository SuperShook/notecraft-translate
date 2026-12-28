# -*- coding: utf-8 -*-
import sys, json
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import verify, pymupdf

truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))
sl = truth["scan4.pdf"][0]
path = r"G:\OCRPDF\tests\out\ref_scan4.pdf"
doc = pymupdf.open(path)
page = doc[0]
raw = page.get_text("rawdict")
for blk in raw["blocks"]:
    for ln in blk.get("lines", []):
        for sp in ln["spans"]:
            for ch in sp["chars"][:4]:
                print("char=%r origin=%s bbox=%s" % (ch["c"], [round(v,2) for v in ch["origin"]], [round(v,2) for v in ch["bbox"]]))
print()
print("search 采 ->", [[round(v,2) for v in r] for r in page.search_for("采")])
print("search 采购 ->", [[round(v,2) for v in r] for r in page.search_for("采购")])
print()
span = sl["spans"][0]
sr = verify.expected_reading_rect(span["bbox_px"], 200.0, sl["media_box"], 0)
print("span_rect", [round(v,2) for v in sr])
nr, sub = verify.expected_needle_rect(span, 200.0, sl["media_box"], 0, r"C:\Windows\Fonts\simhei.ttf")
print("needle_rect", [round(v,2) for v in nr], "sub_px", [round(v,2) for v in sub])
w = verify.char_advance_weights(span["text"], r"C:\Windows\Fonts\simhei.ttf")
print("weights first 6", [round(v,3) for v in w[:6]], "total", round(sum(w),3))
doc.close()
