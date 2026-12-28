# -*- coding: utf-8 -*-
"""inject 修复的独立验证（不依赖 tests/run_acceptance.py 的任何断言）。

四组断言：
  1. 字体轮廓：用 struct 直接解析输出 PDF 里 FontFile2 的 head/maxp/loca/glyf，
     断言 withContours > 0（证明轮廓没被清空）。
  2. 四解析器一致：MuPDF / PDFium / pypdf / pdfminer 去空白后互相一致，且含原文。
  3. 幂等：连跑两次，第二次 pages_skipped == pages_total 且字节数不增。
  4. 体积：每页增量 <= 40 KB。

坐标提示：MuPDF 的 get_text/search_for 返回页面坐标（y 向下），PDF 用户空间
y 向上，两者不能直接相减。本脚本只做「命中与否」与「同一解析器内部」的比较，
不做跨坐标系位置相减。

用法：python fix_check.py
退出码 0 = 全过；1 = 有失败。
"""
from __future__ import annotations

import os
import struct
import sys

for _k in ("TMP", "TEMP"):
    os.environ[_k] = r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, r"G:\OCRPDF\src")

import pikepdf
import pypdfium2 as pdfium
import pymupdf as fitz
from pdfminer.high_level import extract_text as pdfminer_extract
from pypdf import PdfReader

from ocrpdf.inject import inject_text_layer

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "fix_check_out")
# HERE = src/ocrpdf/inject -> 项目根是上三级
PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
FIXTURES = os.path.join(PROJECT_ROOT, "tests", "fixtures")
FONT = r"C:\Windows\Fonts\simhei.ttf"
SIZE_LIMIT_KB = 40.0


def norm(s):
    return "".join((s or "").split())


# ---------------------------------------------------------------- 1. TTF 轮廓

def _ttf_tables(data):
    num_tables = struct.unpack(">H", data[4:6])[0]
    tables = {}
    for i in range(num_tables):
        off = 12 + i * 16
        tag, _csum, toff, tlen = struct.unpack(">4sIII", data[off:off + 16])
        tables[tag.decode("latin-1")] = (toff, tlen)
    return tables


def glyph_outline_stats(data):
    """直接解析 glyf/loca，返回字形轮廓统计。不依赖 fontTools。"""
    t = _ttf_tables(data)
    for need in ("glyf", "loca", "maxp", "head"):
        if need not in t:
            return {"error": "missing table %s" % need, "tables": sorted(t)}

    head_off = t["head"][0]
    index_to_loc = struct.unpack(">h", data[head_off + 50:head_off + 52])[0]
    num_glyphs = struct.unpack(">H", data[t["maxp"][0] + 4:t["maxp"][0] + 6])[0]

    loca_off = t["loca"][0]
    if index_to_loc == 0:
        raw = data[loca_off:loca_off + (num_glyphs + 1) * 2]
        loca = [v * 2 for v in struct.unpack(">%dH" % (num_glyphs + 1), raw)]
    else:
        raw = data[loca_off:loca_off + (num_glyphs + 1) * 4]
        loca = list(struct.unpack(">%dI" % (num_glyphs + 1), raw))

    glyf_off, glyf_len = t["glyf"]
    with_contours = 0
    empty = 0
    contour_total = 0
    for gid in range(num_glyphs):
        start, end = loca[gid], loca[gid + 1]
        if end <= start:
            empty += 1
            continue
        n_cont = struct.unpack(">h", data[glyf_off + start:glyf_off + start + 2])[0]
        if n_cont > 0:
            with_contours += 1
            contour_total += n_cont
    return {
        "numGlyphs": num_glyphs,
        "withContours": with_contours,
        "emptyGlyphs": empty,
        "contourTotal": contour_total,
        "glyf_len": glyf_len,
        "font_bytes": len(data),
        "tables": sorted(t),
    }


def fontfile2_stats(pdf_path):
    """取出所有 /FontFile2 的轮廓统计。"""
    out = []
    with pikepdf.Pdf.open(pdf_path) as pdf:
        for obj in pdf.objects:
            try:
                if not isinstance(obj, pikepdf.Dictionary):
                    continue
                if str(obj.get("/Type", "")) != "/FontDescriptor":
                    continue
                if "/FontFile2" not in obj.keys():
                    continue
                raw = bytes(obj["/FontFile2"].read_bytes())
                st = glyph_outline_stats(raw)
                st["font_name"] = str(obj.get("/FontName", "?"))
                out.append(st)
            except Exception:
                continue
    return out


# ---------------------------------------------------------------- 2. 四解析器

def extract_all(pdf_path, page_index):
    d = fitz.open(pdf_path)
    try:
        mu = d[page_index].get_text()
    finally:
        d.close()

    doc = pdfium.PdfDocument(pdf_path)
    try:
        tp = doc[page_index].get_textpage()
        pium = tp.get_text_bounded()
        n_chars = tp.count_chars()
    finally:
        doc.close()

    pp = PdfReader(pdf_path).pages[page_index].extract_text() or ""
    pm = pdfminer_extract(pdf_path, page_numbers=[page_index]) or ""
    return {"mupdf": mu, "pdfium": pium, "pypdf": pp, "pdfminer": pm}, n_chars


# ---------------------------------------------------------------- 3. 幂等

def check_idempotent(pdf_in, pages):
    p1 = os.path.join(OUT, "idem1.pdf")
    p2 = os.path.join(OUT, "idem2.pdf")
    r1 = inject_text_layer(pdf_in, pages, p1, FONT)
    r2 = inject_text_layer(p1, pages, p2, FONT)
    b1, b2 = os.path.getsize(p1), os.path.getsize(p2)

    total = int(r2.get("pages_total", 0))
    skipped = int(r2.get("pages_skipped", 0))
    stamped2 = int(r2.get("pages_stamped", 0))

    dup = 0
    for idx in range(total):
        d = fitz.open(p2)
        try:
            txt = norm(d[idx].get_text())
        finally:
            d.close()
        for pl in pages:
            if int(pl.get("page_index", -1)) != idx:
                continue
            for sp in pl.get("spans") or []:
                needle = norm(sp.get("text", ""))
                if needle and txt.count(needle) > 1:
                    dup += 1

    return {
        "pass1": {k: r1.get(k) for k in ("pages_total", "pages_stamped", "pages_skipped")},
        "pass2": {k: r2.get(k) for k in ("pages_total", "pages_stamped", "pages_skipped")},
        "bytes_pass1": b1,
        "bytes_pass2": b2,
        "byte_growth": b2 - b1,
        "duplicated_spans": dup,
        "ok": total > 0 and skipped == total and stamped2 == 0 and (b2 - b1) <= 0 and dup == 0,
    }


# ---------------------------------------------------------------- 4. 像素差

def gray_hist_diff(a_path, b_path, page_index, dpi=110):
    import numpy as np

    def hist(path):
        with fitz.open(path) as doc:
            pm = doc[page_index].get_pixmap(dpi=dpi, colorspace=fitz.csGRAY, alpha=False)
            arr = np.frombuffer(pm.samples, dtype=np.uint8).copy()
        return np.bincount(arr.ravel(), minlength=256).astype(np.int64)

    ha, hb = hist(a_path), hist(b_path)
    return int(np.abs(ha - hb).sum())


# ---------------------------------------------------------------- 主流程

def main():
    os.makedirs(OUT, exist_ok=True)
    import json
    with open(os.path.join(FIXTURES, "truth.json"), encoding="utf-8") as fh:
        truth = json.load(fh)

    scan4 = os.path.join(FIXTURES, "scan4.pdf")
    roto8 = os.path.join(FIXTURES, "roto8.pdf")
    failures = []

    # ---- A1–A4 矩阵（rot x origin，8 组）
    layered8 = os.path.join(OUT, "roto8_layered.pdf")
    pages8 = truth["roto8.pdf"]
    rep8 = inject_text_layer(roto8, pages8, layered8, FONT)

    rows = []
    for pl in pages8:
        idx = int(pl["page_index"])
        rot = int(pl["rotation"])
        origin = (round(float(pl["media_box"][0]), 1), round(float(pl["media_box"][1]), 1))
        texts, n_chars = extract_all(layered8, idx)
        lens = {k: len(norm(v)) for k, v in texts.items()}
        base = lens["mupdf"]
        agree = all(lens[k] == base for k in lens)
        head = norm(texts["mupdf"])[:60]
        missing = []
        for sp in pl.get("spans") or []:
            needle = norm(sp.get("text", ""))
            if needle and needle not in norm(texts["mupdf"]):
                missing.append(sp.get("text")[:20])
            for k in ("pdfium", "pypdf", "pdfminer"):
                if needle and needle not in norm(texts[k]):
                    missing.append("%s:%s" % (k, sp.get("text")[:12]))
        hist = gray_hist_diff(roto8, layered8, idx)
        stats = fontfile2_stats(layered8)
        with_contours = sum(s.get("withContours", 0) for s in stats)

        rows.append({
            "rot": rot, "origin": origin,
            "mu": lens["mupdf"], "pium": lens["pdfium"],
            "pypdf": lens["pypdf"], "pdfminer": lens["pdfminer"],
            "withContours": with_contours, "pixdiff": hist,
            "pdfium_count_chars": n_chars,
            "agree": agree, "missing": missing,
        })
        if not agree or missing or hist != 0:
            failures.append("page %d (rot=%d, origin=%s): agree=%s missing=%s pixdiff=%d"
                            % (idx, rot, origin, agree, missing[:3], hist))

    # ---- 体积（8 页合计 / pages_stamped）
    delta = os.path.getsize(layered8) - os.path.getsize(roto8)
    stamped = max(int(rep8.get("pages_stamped") or 1), 1)
    kb_per_page = delta / 1024.0 / stamped
    size_ok = kb_per_page <= SIZE_LIMIT_KB
    if not size_ok:
        failures.append("A3 size: %.2f KB/页 > %.0f KB" % (kb_per_page, SIZE_LIMIT_KB))

    # ---- 字体轮廓（scan4 产物也查一遍）
    layered4 = os.path.join(OUT, "scan4_layered.pdf")
    inject_text_layer(scan4, truth["scan4.pdf"], layered4, FONT)
    stats4 = fontfile2_stats(layered4)
    if not stats4:
        failures.append("font: scan4 产物里没有 FontFile2")
    for s in stats4:
        if s.get("withContours", 0) <= 0:
            failures.append("font: %s withContours=%s（轮廓被清空）"
                            % (s.get("font_name"), s.get("withContours")))

    # ---- 幂等
    idem = check_idempotent(scan4, truth["scan4.pdf"])
    if not idem["ok"]:
        failures.append("A5 idempotent: %s" % idem)

    # ---- 输出
    print("=" * 100)
    print("独立验证 fix_check.py —— 全部数字为本脚本实测")
    print("=" * 100)
    hdr = ("rot", "origin", "mu字符数", "pdfium字符数", "pypdf字符数", "pdfminer字符数",
           "轮廓数", "像素差", "增量KB")
    fmt = "%-5s %-10s %-9s %-12s %-11s %-13s %-7s %-7s %-8s"
    print(fmt % hdr)
    print("-" * 100)
    # 8 页共享同一份字体子集，字体只能整体摊销一次，故每页增量 = 文档总增量 / pages_stamped
    for r in rows:
        print(fmt % (
            r["rot"], "%g,%g" % r["origin"],
            r["mu"], r["pium"], r["pypdf"], r["pdfminer"],
            r["withContours"], r["pixdiff"], "%.2f" % kb_per_page,
        ))
    print("-" * 100)
    print()
    print("字体轮廓（struct 直接解析 FontFile2）：")
    for s in stats4:
        print("  %s: bytes=%d numGlyphs=%d withContours=%d emptyGlyphs=%d contourTotal=%d glyf_len=%d"
              % (s.get("font_name"), s.get("font_bytes", 0), s.get("numGlyphs", 0),
                 s.get("withContours", 0), s.get("emptyGlyphs", 0),
                 s.get("contourTotal", 0), s.get("glyf_len", 0)))
        print("    tables: %s" % ",".join(s.get("tables") or []))
    print()
    print("体积：bytes_in=%d bytes_out=%d delta=%d (%.2f KB) pages_stamped=%d => %.2f KB/页 (上限 %.0f)"
          % (os.path.getsize(roto8), os.path.getsize(layered8), delta, delta / 1024.0,
             stamped, kb_per_page, SIZE_LIMIT_KB))
    print()
    print("幂等：pass1=%s pass2=%s bytes %d -> %d (%+d) 重复span=%d => %s"
          % (idem["pass1"], idem["pass2"], idem["bytes_pass1"], idem["bytes_pass2"],
             idem["byte_growth"], idem["duplicated_spans"], "OK" if idem["ok"] else "FAIL"))
    print()
    if failures:
        print("FAIL (%d 项):" % len(failures))
        for f in failures:
            print("  - %s" % f)
        return 1
    print("全部通过：轮廓保留 / 四解析器一致 / 幂等 / 体积 <= 40KB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
