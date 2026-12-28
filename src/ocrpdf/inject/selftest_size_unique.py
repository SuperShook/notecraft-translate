# -*- coding: utf-8 -*-
"""A3 压力版：1000 个**互不相同**的 CJK 字（子集字体最坏情况）。"""
import os, sys, io, json
for k in ("TMP","TEMP"): os.environ[k]=r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, r"G:\OCRPDF\src")
import pikepdf, pymupdf as fitz
from PIL import Image, ImageDraw, ImageFont
from ocrpdf.inject import inject_text_layer

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "selftest_out")
FONT = r"C:\Windows\Fonts\simhei.ttf"
DPI = 200.0; SC = DPI / 72.0


def main():
    os.makedirs(OUT, exist_ok=True)
    # 1000 个互不相同的 CJK
    uniq = [chr(0x4E00 + i) for i in range(1000)]

    im = Image.new("RGB", (int(595*SC), int(842*SC)), (250, 250, 247))
    d = ImageDraw.Draw(im)
    f = ImageFont.truetype(r"C:\Windows\Fonts\msyh.ttc", 26)
    boxes = []
    y = 30
    for r in range(50):
        line = "".join(uniq[r*20:(r+1)*20])
        d.text((30, y), line, font=f, fill=(30, 30, 30))
        boxes.append((line, d.textbbox((30, y), line, font=f)))
        y += 16
    buf = io.BytesIO(); im.save(buf, format="JPEG", quality=70); buf.seek(0)

    src = os.path.join(OUT, "a3u_scan.pdf")
    fp = fitz.open(); pg = fp.new_page(width=595, height=842)
    pg.insert_image(fitz.Rect(0, 0, 595, 842), stream=buf.getvalue())
    fp.save(src); fp.close()

    base = os.path.join(OUT, "a3u_base.pdf")
    p = pikepdf.Pdf.open(src); p.save(base); p.close()

    spans = [{"text": t, "bbox_px": [float(b[0]), float(b[1]), float(b[2]), float(b[3])],
              "conf": 0.99} for t, b in boxes]
    sl = {"schema": "ocrpdf.spans/1", "page_index": 0,
          "source": {"kind": "pdf", "dpi": DPI},
          "media_box": [0.0, 0.0, 595.0, 842.0], "rotation": 0,
          "display": {"width_pt": 595.0, "height_pt": 842.0}, "spans": spans}

    dst = os.path.join(OUT, "a3u_layered.pdf")
    res = inject_text_layer(src, [sl], dst, FONT)
    delta = os.path.getsize(dst) - os.path.getsize(base)
    print("unique chars     : %d" % len(uniq))
    print("baseline         : %8d B" % os.path.getsize(base))
    print("layered          : %8d B" % os.path.getsize(dst))
    print("A3 delta         : %d B (%.2f KB)  limit 40960 B  ->  %s" % (
        delta, delta/1024.0, "PASS" if delta <= 40960 else "FAIL"))

    # 四解析器抽验
    import pypdfium2 as pdfium
    from pypdf import PdfReader
    from pdfminer.high_level import extract_text as pmx
    pdf = pdfium.PdfDocument(dst); t_pdfium = pdf[0].get_textpage().get_text_bounded(); pdf.close()
    d2 = fitz.open(dst); t_mupdf = d2[0].get_text(); d2.close()
    t_pypdf = PdfReader(dst).pages[0].extract_text() or ""
    t_miner = pmx(dst)
    norm = lambda s: "".join((s or "").split())
    want = norm("".join(uniq))
    for name, t in (("mupdf", t_mupdf), ("pdfium", t_pdfium), ("pypdf", t_pypdf), ("pdfminer", t_miner)):
        n = norm(t)
        print("  %-9s len=%-5d contains_all=%s" % (name, len(n), set(uniq) <= set(n)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
