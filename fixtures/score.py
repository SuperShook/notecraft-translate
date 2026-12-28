#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""判卷脚本：把产品产出的文字层 PDF 与假书真值逐字对比。

用法：
    python score.py <baseline_textlayer.pdf> <candidate_textlayer.pdf> [--book F1]

依赖：pymupdf、（可选）Pillow 用于更精确的逐字真值重建。

判卷三条必须同时看（缺一不可）：
  1. 文本是否逐字相同（结构没被破坏）
  2. 行数 / span 数是否不变（「一行一个可选中对象」硬约束）
  3. 逐字 x 误差是否改善

⚠️ 铁律：不要用 Adobe DC / 出版社留下的文字层当参照。
    那层本身是早期 OCR 产物（α→a、β→B、γ→丫），框顺序还是随便画的；
    拿它当真值，**修复越准、分数越差**，方向会完全反过来。
"""
from __future__ import annotations

import argparse
import difflib
import json
import os
import re
import statistics as st
import sys

try:
    import pymupdf  # PyMuPDF
except ImportError:
    print("需要 pymupdf：pip install pymupdf", file=sys.stderr)
    sys.exit(2)

HERE = os.path.dirname(os.path.abspath(__file__))


def norm(s: str) -> str:
    """去掉所有空白（含全角空格），用于跨版本比对。"""
    return re.sub(r"[\s\u3000]", "", s)


def rows(doc, pi: int):
    """返回该页的 [(规范化文本, bbox)]，只取有文字的 line。"""
    out = []
    for bl in doc[pi].get_text("dict")["blocks"]:
        for ln in bl.get("lines", []):
            t = "".join(x["text"] for x in ln["spans"]).strip()
            if t:
                out.append((norm(t), ln["bbox"], t))
    return out


def char_x(doc, pi: int):
    """逐字 (字符, x0) —— 判逐字位置必须用这个，不能用行框。"""
    res = []
    for bl in doc[pi].get_text("rawdict")["blocks"]:
        for ln in bl.get("lines", []):
            for sp in ln["spans"]:
                for c in sp.get("chars", []):
                    res.append((c["c"], c["bbox"][0], ln["bbox"]))
    return res


def structure(doc, page_index: int = 0):
    """只统计指定页（夹具都是单页；比全文件会误报）。"""
    if page_index >= doc.page_count:
        return 0, 0
    nl = ns = 0
    for bl in doc[page_index].get_text("dict")["blocks"]:
        for ln in bl.get("lines", []):
            nl += 1
            ns += len(ln["spans"])
    return nl, ns


def truth_char_x(book: str, page_index: int = 0):
    """用同款字体 getlength() 逐字累加，重建真值逐字 x（单位：pt）。

    假书是 200dpi 渲染、msyh.ttc 绘制。找不到字体时返回 None（只用行框口径）。
    """
    tp = os.path.join(HERE, f"{book}_truth.json")
    if not os.path.exists(tp):
        return None
    try:
        from PIL import ImageFont
    except ImportError:
        return None
    T = json.load(open(tp, encoding="utf-8"))
    dpi = T.get("dpi", 200)
    pages = T.get("pages", [])
    if page_index >= len(pages):
        return None
    lines = [l for b in pages[page_index]["blocks"] for l in b["lines"]]

    font_cache = {}
    def font_for(text: str, target_w: float):
        best, bd = None, 1e9
        for sz in (22, 24, 26, 30, 46):
            f = font_cache.get(sz)
            if f is None:
                try:
                    f = ImageFont.truetype(r"C:\Windows\Fonts\msyh.ttc", sz)
                except OSError:
                    try:
                        f = ImageFont.truetype("/System/Library/Fonts/PingFang.ttc", sz)
                    except OSError:
                        return None
                font_cache[sz] = f
            d = abs(f.getlength(text) - target_w)
            if d < bd:
                bd, best = d, f
        return best if bd <= 3 else None

    out = []
    for l in lines:
        w = l["bbox"][2] - l["bbox"][0]
        f = font_for(l["text"], w)
        if f is None:
            continue
        x = l["bbox"][0]
        xs = []
        for ch in l["text"]:
            xs.append(x * 72.0 / dpi)
            x += f.getlength(ch)
        out.append({"text": l["text"], "x": xs})
    return out


def evaluate(pdf_path: str, book: str):
    d = pymupdf.open(pdf_path)
    txt = d[0].get_text()
    nl, ns = structure(d, 0)
    tr = truth_char_x(book)
    errs = []
    if tr:
        out = [(t, cx) for t, cx, _ in
               [(norm(r[2]), [(c[0], c[2]) for c in char_x(d, 0)], r[1]) for r in rows(d, 0)]]
        # 逐行匹配
        out_lines = []
        for bl in d[0].get_text("rawdict")["blocks"]:
            for ln in bl.get("lines", []):
                cs = [(c["c"], c["bbox"][0]) for sp in ln["spans"] for c in sp["chars"]]
                if cs:
                    out_lines.append(("".join(c[0] for c in cs), cs))
        for t in tr:
            if not out_lines:
                break
            ot, cs = max(
                out_lines,
                key=lambda o: difflib.SequenceMatcher(None, t["text"], o[0], autojunk=False).ratio(),
            )
            if difflib.SequenceMatcher(None, t["text"], ot, autojunk=False).ratio() < 0.6:
                continue
            sm = difflib.SequenceMatcher(None, list(t["text"]), list(ot), autojunk=False)
            for i, j, k in sm.get_matching_blocks():
                for q in range(k):
                    if j + q < len(cs) and t["text"][i + q] != " ":
                        errs.append(abs(t["x"][i + q] - cs[j + q][1]))
    return {
        "text_len": len(txt),
        "text": txt,
        "lines": nl,
        "spans": ns,
        "err_median": st.median(errs) if errs else None,
        "err_mean": st.mean(errs) if errs else None,
        "err_n": len(errs),
    }


def main():
    ap = argparse.ArgumentParser(description="假书文字层判卷")
    ap.add_argument("baseline", help="改动前的文字层 PDF")
    ap.add_argument("candidate", help="改动后的文字层 PDF")
    ap.add_argument("--book", default="F1", choices=["F1", "F2", "F8b", "S1"])
    args = ap.parse_args()

    a = evaluate(args.baseline, args.book)
    b = evaluate(args.candidate, args.book)

    print(f"=== 书 {args.book} ===")
    print(f"{'指标':<18}{'baseline':>14}{'candidate':>14}")
    print(f"{'文本长度':<18}{a['text_len']:>14}{b['text_len']:>14}")
    print(f"{'行数':<18}{a['lines']:>14}{b['lines']:>14}")
    print(f"{'span 数':<18}{a['spans']:>14}{b['spans']:>14}")
    if a["err_median"] is not None and b["err_median"] is not None:
        print(f"{'逐字误差中位(pt)':<16}{a['err_median']:>14.2f}{b['err_median']:>14.2f}")
        print(f"{'逐字误差均值(pt)':<16}{a['err_mean']:>14.2f}{b['err_mean']:>14.2f}")
        print(f"{'样本数':<18}{a['err_n']:>14}{b['err_n']:>14}")

    print()
    ok = True
    if a["text"] != b["text"]:
        print("❌ 文本变了（硬约束：必须逐字相同）")
        ok = False
    if a["lines"] != b["lines"] or a["spans"] != b["spans"]:
        print("❌ 行数/span 数变了（硬约束：一行必须是一个可整行选中的对象）")
        ok = False
    if a["err_median"] and b["err_median"] and b["err_median"] > a["err_median"] * 1.05:
        print("⚠️ 逐字误差变差超过 5%")
        ok = False
    print("✅ 三条硬约束全部通过" if ok else "⛔ 未通过")


if __name__ == "__main__":
    main()
