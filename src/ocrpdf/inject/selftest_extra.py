# -*- coding: utf-8 -*-
"""inject 模块的额外断言：A1 四解析器 / A3 千字页 / A5 幂等 / 字体真嵌入。"""
import os, sys, json
for k in ("TMP","TEMP"): os.environ[k]=r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, r"G:\OCRPDF\src")
import pikepdf, pymupdf as fitz, pypdfium2 as pdfium
from pypdf import PdfReader
from pdfminer.high_level import extract_text as pdfminer_text
from ocrpdf.inject import inject_text_layer

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "selftest_out")
FONT = r"C:\Windows\Fonts\simhei.ttf"
DPI = 200.0; SC = DPI / 72.0

def norm(s):
    return "".join((s or "").split())

def read_all(path):
    out = {}
    d = fitz.open(path); out["mupdf"] = d[0].get_text(); d.close()
    pdf = pdfium.PdfDocument(path); out["pdfium"] = pdf[0].get_textpage().get_text_bounded(); pdf.close()
    out["pypdf"] = PdfReader(path).pages[0].extract_text() or ""
    out["pdfminer"] = pdfminer_text(path)
    return out

def main():
    src = os.path.join(OUT, "scan_rot000_org00.pdf")
    dst = os.path.join(OUT, "layered_rot000_org00.pdf")
    want = "合同编号HT2026-0187双方签署第一条项目名称与交付范围说明Signedanddeliveredon2026-01-15byboth"

    print("--- A1 四解析器回读 ---")
    got = read_all(dst)
    ok_a1 = True
    for name, txt in got.items():
        n = norm(txt)
        # pdfminer / pdfium 在 CJK 子集字体上可能插空格，norm 已去空白
        match = n == want
        ok_a1 = ok_a1 and match
        print("  %-9s %s  %r" % (name, "MATCH" if match else "DIFF ", n[:70]))

    print()
    print("--- A3 千字页体积 ---")
    import io
    from PIL import Image, ImageDraw, ImageFont
    im = Image.new("RGB", (int(595*SC), int(842*SC)), (247,247,244))
    png = io.BytesIO(); im.save(png, format="PNG"); png.seek(0)
    big = os.path.join(OUT, "scan_big.pdf")
    fp = fitz.open(); pg = fp.new_page(width=595, height=842)
    pg.insert_image(fitz.Rect(0,0,595,842), stream=png.getvalue()); fp.save(big); fp.close()

    # 造一个 1000 字页：50 行 x 20 字，中英混排
    chars = "合同编号项目名称交付范围说明甲乙双方签署日期金额付款方式违约责任争议解决"
    spans = []
    y = 40
    for r in range(50):
        line = "".join(chars[(r*7+i) % len(chars)] for i in range(20))
        spans.append({"text": line, "bbox_px": [60.0, y*SC/1.0, 560.0*SC/1.0, (y+14)*SC/1.0], "conf": 0.99})
        y += 16
    sl = {"schema":"ocrpdf.spans/1","page_index":0,"source":{"kind":"pdf","dpi":DPI},
          "media_box":[0.0,0.0,595.0,842.0],"rotation":0,
          "display":{"width_pt":595.0,"height_pt":842.0},"spans":spans}
    big_out = os.path.join(OUT, "layered_big.pdf")
    res = inject_text_layer(big, [sl], big_out, FONT)
    delta = os.path.getsize(big_out) - os.path.getsize(big)
    print("  spans=%d chars=%d  delta=%d B (%.1f KB)  limit=40960 B  %s" % (
        len(spans), sum(len(s["text"]) for s in spans), delta, delta/1024.0,
        "PASS" if delta <= 40960 else "FAIL"))
    print("  result:", json.dumps(res, ensure_ascii=False))

    print()
    print("--- A5 幂等（对已叠层文件再跑一次）---")
    again = os.path.join(OUT, "layered_again.pdf")
    res2 = inject_text_layer(dst, [json.loads(open(os.path.join(OUT,"span_rot000_org00.json"), encoding="utf-8").read())] if os.path.exists(os.path.join(OUT,"span_rot000_org00.json")) else [], again, FONT)
    print("  second run result:", json.dumps(res2, ensure_ascii=False))
    t1 = norm(read_all(dst)["mupdf"]); t2 = norm(read_all(again)["mupdf"])
    print("  text identical:", t1 == t2, "| len", len(t1), len(t2))
    print("  bytes:", os.path.getsize(dst), "->", os.path.getsize(again))

    print()
    print("--- 字体真嵌入检查 ---")
    pk = pikepdf.Pdf.open(dst)
    pg = pk.pages[0]
    # 字体挂在 overlay XObject 的 /Resources 里（页面级只留 /XObject）
    xo = pg.Resources.XObject["/OcrpdfTextLayer"]
    fonts = xo.Resources.Font
    print("  page /Resources keys:", list(pg.Resources.keys()))
    print("  overlay /Resources keys:", list(xo.Resources.keys()))
    for key, f in fonts.items():
        desc = f.DescendantFonts[0] if "/DescendantFonts" in f else None
        if desc is None:
            print("  %s: not Type0" % key); continue
        fd = desc.FontDescriptor
        emb = "/FontFile2" in fd or "/FontFile3" in fd
        n = len(bytes(fd.FontFile2.read_bytes())) if "/FontFile2" in fd else 0
        print("  %s %s BaseFont=%s embedded=%s fontfile2=%dB ToUnicode=%s" % (
            key, f.Subtype, f.BaseFont, emb, n, "/ToUnicode" in f))
    pk.close()

    print()
    print("A1:", "PASS" if ok_a1 else "FAIL")
    return 0

if __name__ == "__main__":
    sys.exit(main())