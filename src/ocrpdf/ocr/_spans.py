"""SpanList 组装（契约 §2）。"""
from __future__ import annotations

from ._clean import clean_text, is_cjk

SCHEMA = "ocrpdf.spans/1"

#: 同一行内相邻词的空隙超过「行高 × 该比例」就切一个新 span（分栏/表头）。
#: 1.2 是实测选出的：普通词间距在 0.5~0.9 倍行高（不能切），分栏空隙远大于 1.2。
SPLIT_GAP_RATIO = 1.2

#: 同一 span 内相邻词的空隙小于「行高 × 该比例」时不插空格。
#: WinOCR 会把 "signed" 切成 s|i|gned（空隙约 0.35 倍行高），不合并就得到
#: "s i gned"，写进文字层后搜 "signed" 命中不了。
JOIN_GAP_RATIO = 0.45


def display_size(media_box, rotation):
    """应用 /Rotate 之后的显示尺寸（pt）；rot=90/270 宽高互换。"""
    width = float(media_box[2]) - float(media_box[0])
    height = float(media_box[3]) - float(media_box[1])
    if int(rotation) % 180 == 90:
        return height, width
    return width, height


def _needs_space(prev_text, next_text, gap, line_h):
    """两个相邻词之间要不要补空格。

    跨 CJK/拉丁边界一律补空格（契约要求 "PDF 隐形" 保留那个空格）；
    同属 CJK 一律不补；同属拉丁/数字时按实际空隙判断。
    """
    prev_ch = prev_text[-1]
    next_ch = next_text[0]
    prev_cjk = is_cjk(prev_ch)
    next_cjk = is_cjk(next_ch)
    if prev_cjk != next_cjk:
        return True
    if prev_cjk and next_cjk:
        return False
    return gap > JOIN_GAP_RATIO * line_h


def _make_span(group, line_h):
    parts = []
    for prev, cur in zip([None] + group, group):
        if prev is not None:
            gap = float(cur["x"]) - (float(prev["x"]) + float(prev["w"]))
            if _needs_space(str(prev["text"]), str(cur["text"]), gap, line_h):
                parts.append(" ")
        parts.append(str(cur["text"]))
    text = clean_text("".join(parts))
    if not text:
        return None
    x0 = min(float(w["x"]) for w in group)
    y0 = min(float(w["y"]) for w in group)
    x1 = max(float(w["x"]) + float(w["w"]) for w in group)
    y1 = max(float(w["y"]) + float(w["h"]) for w in group)
    conf = min(float(w.get("conf", 1.0)) for w in group)
    return {
        "text": text,
        "bbox_px": [round(x0, 2), round(y0, 2), round(x1, 2), round(y1, 2)],
        "conf": round(conf, 4),
    }


def words_to_spans(lines):
    """把「行 -> 词」结构合并成 SpanList.spans。

    WinOCR 的中文是一个字一个 word，逐字建 span 会让 inject 无法还原连续
    字形；按行内空隙合并后，每个 span 至少是一段连续的 CJK/拉丁片段。
    """
    spans = []
    for words in lines:
        words = [w for w in words if w.get("text")]
        if not words:
            continue
        heights = sorted(float(w["h"]) for w in words if float(w["h"]) > 0)
        line_h = heights[len(heights) // 2] if heights else 1.0
        gap_limit = max(SPLIT_GAP_RATIO * line_h, 1.0)
        group = [words[0]]
        for prev, cur in zip(words, words[1:]):
            gap = float(cur["x"]) - (float(prev["x"]) + float(prev["w"]))
            if gap > gap_limit:
                span = _make_span(group, line_h)
                if span is not None:
                    spans.append(span)
                group = [cur]
            else:
                group.append(cur)
        span = _make_span(group, line_h)
        if span is not None:
            spans.append(span)
    return spans


def build_span_list(*, page_index, kind, dpi, media_box, rotation, display_width, display_height, spans):
    """按契约 §2 拼出 SpanList。字段名与顺序都是契约的一部分。"""
    return {
        "schema": SCHEMA,
        "page_index": int(page_index),
        "source": {"kind": kind, "dpi": float(dpi)},
        "media_box": [float(v) for v in media_box],
        "rotation": int(rotation),
        "display": {"width_pt": float(display_width), "height_pt": float(display_height)},
        "spans": list(spans),
    }
