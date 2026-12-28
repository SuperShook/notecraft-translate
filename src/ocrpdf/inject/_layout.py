# -*- coding: utf-8 -*-
"""逐字排版：把 SpanList 里的每个 span 展开成「每个字符一个绝对位置」。

契约要求**不依赖字体自身 advance 宽度**（实测会让整行右边界偏 -42.9%），
所以这里按「字体度量宽度」比例把一行字符铺满 bbox 宽度；当所需拉伸比
超过 max_stretch_ratio 时退回自然宽度 + 左对齐，避免单字行被拉爆。
"""
from __future__ import annotations

import logging
import unicodedata
from dataclasses import dataclass

from ._geom import px_to_pt

log = logging.getLogger(__name__)

__all__ = ["GlyphPlacement", "clean_span_text", "layout_span"]

# 字号相对 bbox 高度的比例。CJK 字形基本占满 em 框，取 1.0 时
# MuPDF 回读的字符框中心与 bbox 中心重合（见 selftest 的误差表）。
V_SIZE_RATIO = 1.0

_MIN_SIZE_PT = 0.5
_IDEOGRAPHIC_SPACE = chr(0x3000)


@dataclass(frozen=True)
class GlyphPlacement:
    """一个字符在**显示空间、y 向上**里的绝对位置。"""

    ch: str
    x_bu: float
    y_bu: float
    size_pt: float


def _is_cjk(ch: str) -> bool:
    if not ch:
        return False
    cp = ord(ch)
    return (
        0x4E00 <= cp <= 0x9FFF
        or 0x3400 <= cp <= 0x4DBF
        or 0xF900 <= cp <= 0xFAFF
        or 0x3000 <= cp <= 0x303F
        or 0xFF00 <= cp <= 0xFFEF
        or unicodedata.east_asian_width(ch) in ("W", "F")
    )


def clean_span_text(text: str) -> str:
    """去掉 CJK 字符之间的空格（WinOCR 逐字带空格的系统性缺陷）。

    与 ocr.clean_text 的职责有重叠，但写层前必须自查一遍：
    span 里残留「合 同 编 号」会让 search_for("合同") 直接命不中。
    """
    if not text:
        return ""
    out = []
    n = len(text)
    for i, ch in enumerate(text):
        if ch.isspace() or ch == _IDEOGRAPHIC_SPACE:
            prev = next((text[j] for j in range(i - 1, -1, -1)
                         if not text[j].isspace() and text[j] != _IDEOGRAPHIC_SPACE), "")
            nxt = next((text[j] for j in range(i + 1, n)
                        if not text[j].isspace() and text[j] != _IDEOGRAPHIC_SPACE), "")
            if prev and nxt and _is_cjk(prev) and _is_cjk(nxt):
                continue
            out.append(" ")
            continue
        out.append(ch)
    return " ".join("".join(out).split())


def layout_span(span: dict, *, dpi: float, display_h_pt: float, subset,
                max_stretch_ratio: float) -> list[GlyphPlacement]:
    """把一个 span 展开成逐字绝对位置列表（显示空间、y 向上）。"""
    text = clean_span_text(str(span.get("text", "")))
    if not text:
        return []

    bbox = span.get("bbox_px") or [0.0, 0.0, 0.0, 0.0]
    x0 = px_to_pt(float(bbox[0]), dpi)
    y0 = px_to_pt(float(bbox[1]), dpi)
    x1 = px_to_pt(float(bbox[2]), dpi)
    y1 = px_to_pt(float(bbox[3]), dpi)
    if x1 < x0:
        x0, x1 = x1, x0
    if y1 < y0:
        y0, y1 = y1, y0

    box_w = x1 - x0
    box_h = y1 - y0
    if box_h <= 0 or box_w <= 0:
        return []

    size = max(box_h * V_SIZE_RATIO, _MIN_SIZE_PT)

    widths = [subset.width_pt(ch, size) for ch in text]
    natural = sum(widths)

    k = 1.0
    if natural > 0:
        k = box_w / natural
        if k > max_stretch_ratio:
            # 单字行 / 过宽行框：拉伸会把字距拉爆，退回自然宽度 + 左对齐
            k = 1.0

    # 基线：bbox 底边往上收一个 descent，使字形墨迹落在 bbox 内
    descent_frac = -float(subset.descent1000) / 1000.0
    baseline_td = y1 - descent_frac * size
    y_bu = display_h_pt - baseline_td

    out: list[GlyphPlacement] = []
    x = x0
    for ch, w in zip(text, widths):
        out.append(GlyphPlacement(ch=ch, x_bu=x, y_bu=y_bu, size_pt=size))
        x += w * k
    return out
