# -*- coding: utf-8 -*-
"""inject 模块自测：4 种 /Rotate x 2 种 MediaBox 原点 = 8 组。

跑法：
  & <python> <this file>

产物落在 selftest_out/ 下。pymupdf 只在这里（测试侧）用于回读校验，
产品实现路径完全不依赖它。

坐标期望值用**测试侧独立实现**的宽度模型重算（CJK=1.0em / ASCII=0.5em），
不复用产品代码的 layout，避免自证。
"""
from __future__ import annotations

import io
import json
import os
import sys

for _k in ("TMP", "TEMP"):
    os.environ[_k] = r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, r"G:\OCRPDF\src")

import numpy as np
import pikepdf
import pymupdf as fitz  # 仅测试可用（AGPL），绝不进产品路径
from PIL import Image, ImageDraw, ImageFont

from ocrpdf.inject import inject_text_layer

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "selftest_out")
FONT = r"C:\Windows\Fonts\simhei.ttf"
RENDER_FONT = r"C:\Windows\Fonts\msyh.ttc"
DPI = 200.0
SC = DPI / 72.0

CASES = [
    (0, (0.0, 0.0)), (90, (0.0, 0.0)), (180, (0.0, 0.0)), (270, (0.0, 0.0)),
    (0, (20.0, 20.0)), (90, (20.0, 20.0)), (180, (20.0, 20.0)), (270, (20.0, 20.0)),
]

BASE_W, BASE_H = 595.0, 842.0

SPANS_TEMPLATE = [
    "合同编号HT2026-0187双方签署",
    "第一条 项目名称与交付范围说明",
    "Signed and delivered on 2026-01-15 by both",
]


def build_scan_pdf(path, rotation, origin, texts):
    """造一页扫描 PDF：位图整页铺满，再设 /Rotate 与 /MediaBox。"""
    ox, oy = origin
    mb = [ox, oy, ox + BASE_W, oy + BASE_H]
    if rotation in (90, 270):
        disp_w, disp_h = BASE_H, BASE_W
    else:
        disp_w, disp_h = BASE_W, BASE_H
    px_w = int(round(disp_w * SC))
    px_h = int(round(disp_h * SC))

    im = Image.new("RGB", (px_w, px_h), (247, 247, 244))
    d = ImageDraw.Draw(im)
    f = ImageFont.truetype(RENDER_FONT, 56)
    y = 150
    boxes = []
    for t in texts:
        d.text((120, y), t, font=f, fill=(18, 18, 18))
        l, tp, r, b = d.textbbox((120, y), t, font=f)
        boxes.append((l, tp, r, b))
        y += 300

    png = io.BytesIO()
    im.save(png, format="PNG")
    png.seek(0)

    fp = fitz.open()
    page = fp.new_page(width=BASE_W, height=BASE_H)
    page.insert_image(fitz.Rect(0, 0, BASE_W, BASE_H), stream=png.getvalue())
    fp.save(path)
    fp.close()

    pdf = pikepdf.Pdf.open(path)
    pg = pdf.pages[0]
    pg["/MediaBox"] = pikepdf.Array(mb)
    if rotation:
        pg["/Rotate"] = int(rotation)
    pdf.save(path + ".tmp")
    pdf.close()
    os.replace(path + ".tmp", path)
    return boxes, (disp_w, disp_h), mb


def spanlist(rotation, media_box, display, boxes, texts):
    spans = []
    for (l, tp, r, b), t in zip(boxes, texts):
        spans.append({"text": t, "bbox_px": [float(l), float(tp), float(r), float(b)], "conf": 0.99})
    return {
        "schema": "ocrpdf.spans/1",
        "page_index": 0,
        "source": {"kind": "pdf", "dpi": DPI},
        "media_box": [float(v) for v in media_box],
        "rotation": int(rotation),
        "display": {"width_pt": float(display[0]), "height_pt": float(display[1])},
        "spans": spans,
    }


def render_array(pdf_path, dpi=DPI):
    doc = fitz.open(pdf_path)
    pm = doc[0].get_pixmap(dpi=int(round(dpi)))
    arr = np.frombuffer(pm.samples, dtype=np.uint8).reshape(pm.height, pm.width, pm.n)[:, :, :3].copy()
    doc.close()
    return arr


def histogram_diff(a, b):
    if a.shape != b.shape:
        return None
    ha = Image.fromarray(a).convert("L").histogram()
    hb = Image.fromarray(b).convert("L").histogram()
    return int(sum(abs(ha[i] - hb[i]) for i in range(256)))


def char_weight(ch):
    """测试侧独立宽度模型：CJK 全角 1.0em，其余 0.5em。"""
    cp = ord(ch)
    if 0x2E80 <= cp <= 0x9FFF or 0xF900 <= cp <= 0xFAFF or 0xFF00 <= cp <= 0xFFEF:
        return 1.0
    return 0.5


def first_cjk_run(text, want=2):
    """返回 (起始下标, 匹配到的字符串)。找不到足够 CJK 时退回前 want 个非空白字符。"""
    idx = []
    for i, ch in enumerate(text):
        if 0x4E00 <= ord(ch) <= 0x9FFF:
            idx.append(i)
            if len(idx) == want:
                return idx[0], text[idx[0]:idx[-1] + 1]
    nonspace = [i for i, ch in enumerate(text) if not ch.isspace()]
    if len(nonspace) >= want:
        sel = nonspace[:want]
        return sel[0], text[sel[0]:sel[-1] + 1]
    return None, ""


def expected_char_rect(text, bbox_px, start, end):
    """按独立宽度模型算 text[start:end] 在**显示空间、y 向下**里的期望矩形。"""
    l, tp, r, b = bbox_px
    x0, y0, x1, y1 = l / SC, tp / SC, r / SC, b / SC
    weights = [char_weight(c) for c in text]
    total = sum(weights)
    if total <= 0:
        return None
    box_w = x1 - x0
    sx = x0 + box_w * (sum(weights[:start]) / total)
    ex = x0 + box_w * (sum(weights[:end]) / total)
    return (sx, y0, ex, y1)


def run_case(rotation, origin):
    tag = "rot%03d_org%02d" % (rotation, int(origin[0]))
    src = os.path.join(OUT, "scan_%s.pdf" % tag)
    dst = os.path.join(OUT, "layered_%s.pdf" % tag)
    boxes, display, mb = build_scan_pdf(src, rotation, origin, SPANS_TEMPLATE)
    sl = spanlist(rotation, mb, display, boxes, SPANS_TEMPLATE)

    res = inject_text_layer(src, [sl], dst, FONT, min_text_chars=25, max_stretch_ratio=3.0)

    hdiff = histogram_diff(render_array(src), render_array(dst))

    doc = fitz.open(dst)
    page = doc[0]
    hits = []
    for span, box in zip(sl["spans"], boxes):
        text = span["text"]
        start, key = first_cjk_run(text)
        if start is None:
            hits.append({"key": "", "hit": False, "err_pt": None})
            continue
        got = page.search_for(key)
        # MuPDF 的 search_for 返回**未旋转**的用户空间坐标；乘 rotation_matrix
        # 才落到「应用 /Rotate 之后」的显示空间，与 bbox_px 同一坐标系。
        rm = page.rotation_matrix
        got = [fitz.Rect(r) * rm for r in got]
        exp = expected_char_rect(text, box, start, start + len(key))
        if got and exp:
            r = got[0]
            cx, cy = (r.x0 + r.x1) / 2.0, (r.y0 + r.y1) / 2.0
            ex, ey = (exp[0] + exp[2]) / 2.0, (exp[1] + exp[3]) / 2.0
            err = ((cx - ex) ** 2 + (cy - ey) ** 2) ** 0.5
            hits.append({"key": key, "hit": True, "err_pt": round(err, 2)})
        else:
            hits.append({"key": key, "hit": False, "err_pt": None})
    doc.close()

    return {
        "case": tag,
        "rotation": rotation,
        "origin": list(origin),
        "media_box": mb,
        "display": list(display),
        "hits": hits,
        "all_hit": all(h["hit"] for h in hits),
        "max_err_pt": round(max((h["err_pt"] for h in hits if h["err_pt"] is not None), default=9e9), 2),
        "pixel_hist_diff": hdiff,
        "bytes_in": os.path.getsize(src),
        "bytes_out": os.path.getsize(dst),
        "delta_kb": round((os.path.getsize(dst) - os.path.getsize(src)) / 1024.0, 1),
        "result": res,
    }


def main():
    os.makedirs(OUT, exist_ok=True)
    rows = [run_case(rot, org) for rot, org in CASES]

    print("=" * 100)
    print("%-16s %-5s %-12s %-8s %-11s %-11s %-9s %-8s" % (
        "case", "rot", "origin", "all_hit", "max_err_pt", "pixel_diff", "delta_KB", "stamped"))
    print("-" * 100)
    for r in rows:
        print("%-16s %-5d %-12s %-8s %-11s %-11s %-9s %-8s" % (
            r["case"], r["rotation"], str(r["origin"]),
            "YES" if r["all_hit"] else "NO", r["max_err_pt"],
            r["pixel_hist_diff"], r["delta_kb"], r["result"]["pages_stamped"]))
    print("=" * 100)
    for r in rows:
        print(r["case"], "->", json.dumps(r["hits"], ensure_ascii=False))

    ok = all(r["all_hit"] and r["max_err_pt"] <= 6.0 and r["pixel_hist_diff"] == 0
             and r["delta_kb"] <= 40.0 for r in rows)
    print()
    print("A2(pixel==0) A3(<=40KB) A4(hit & <=6pt) A6(8 groups):", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())