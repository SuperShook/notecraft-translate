# -*- coding: utf-8 -*-
"""A3 体积验收：公平基线 = 同一输入经 pikepdf 原样保存 vs 叠加文字层。

直接拿 os.path.getsize(in) 与 out 比会被 pikepdf 重压缩图片污染
（实测 11.5 MB 输入 -> 22 KB 输出，delta 为负）。所以基线必须是
「pikepdf 无操作往返」的字节数。
"""
import os, sys, io, json
for k in ("TMP","TEMP"): os.environ[k]=r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, r"G:\OCRPDF\src")
import pikepdf, pymupdf as fitz
from PIL import Image
from ocrpdf.inject import inject_text_layer

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "selftest_out")
FONT = r"C:\Windows\Fonts\simhei.ttf"
DPI = 200.0; SC = DPI / 72.0


def make_scan(path, lines):
    """一页 595x842 扫描件：灰色底 + 若干行文字位图（模拟真实扫描页）。"""
    im = Image.new("RGB", (int(595*SC), int(842*SC)), (250, 250, 247))
    from PIL import ImageDraw, ImageFont
    d = ImageDraw.Draw(im)
    f = ImageFont.truetype(r"C:\Windows\Fonts\msyh.ttc", 40)
    y = 80
    boxes = []
    for t in lines:
        d.text((60, y), t, font=f, fill=(30, 30, 30))
        boxes.append(d.textbbox((60, y), t, font=f))
        y += 46
    buf = io.BytesIO(); im.save(buf, format="JPEG", quality=70); buf.seek(0)
    fp = fitz.open(); pg = fp.new_page(width=595, height=842)
    pg.insert_image(fitz.Rect(0, 0, 595, 842), stream=buf.getvalue())
    fp.save(path); fp.close()
    return boxes


def baseline(path, out):
    """pikepdf 无操作往返，作为 A3 的公平基线。"""
    p = pikepdf.Pdf.open(path)
    p.save(out)
    p.close()
    return os.path.getsize(out)


def main():
    os.makedirs(OUT, exist_ok=True)
    chars = "合同编号项目名称交付范围说明甲乙双方签署日期金额付款方式违约责任争议解决条款附件"

    # 1000 字：50 行 x 20 字
    lines = []
    for r in range(50):
        lines.append("".join(chars[(r*7+i) % len(chars)] for i in range(20)))

    src = os.path.join(OUT, "a3_scan.pdf")
    base = os.path.join(OUT, "a3_base.pdf")
    dst = os.path.join(OUT, "a3_layered.pdf")

    boxes = make_scan(src, lines)
    base_bytes = baseline(src, base)

    spans = []
    for (l, tp, r, b) in boxes:
        pass
    # bbox 直接用位图 textbbox（真实几何），不用假坐标
    spans = [{"text": t, "bbox_px": [float(bx[0]), float(bx[1]), float(bx[2]), float(bx[3])],
              "conf": 0.99} for t, bx in zip(lines, boxes)]
    sl = {"schema": "ocrpdf.spans/1", "page_index": 0,
          "source": {"kind": "pdf", "dpi": DPI},
          "media_box": [0.0, 0.0, 595.0, 842.0], "rotation": 0,
          "display": {"width_pt": 595.0, "height_pt": 842.0}, "spans": spans}

    res = inject_text_layer(src, [sl], dst, FONT)
    out_bytes = os.path.getsize(dst)
    delta = out_bytes - base_bytes
    nchars = sum(len(s["text"]) for s in spans)

    print("input                : %8d B" % os.path.getsize(src))
    print("baseline (pikepdf rt): %8d B" % base_bytes)
    print("layered              : %8d B" % out_bytes)
    print("chars=%d spans=%d" % (nchars, len(spans)))
    print("A3 delta = %d B (%.2f KB)  limit 40960 B  ->  %s" % (
        delta, delta / 1024.0, "PASS" if delta <= 40960 else "FAIL"))
    print("result:", json.dumps(res, ensure_ascii=False))

    # 幂等：对产物再跑一次
    again = os.path.join(OUT, "a3_again.pdf")
    res2 = inject_text_layer(dst, [sl], again, FONT)
    print("idempotent 2nd run:", json.dumps(res2, ensure_ascii=False))
    print("  bytes:", out_bytes, "->", os.path.getsize(again),
          "same:", out_bytes == os.path.getsize(again))
    return 0


if __name__ == "__main__":
    sys.exit(main())
