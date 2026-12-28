# -*- coding: utf-8 -*-
"""隐形文字层注入核心（契约 §4.1）。

流程：
  1. 读入 PDF，逐页判断是否已有文字（> min_text_chars 则跳过，保证幂等）
  2. 收集全部待写字符 -> 运行时子集化母字体（必须嵌子集，契约 §1.3）
  3. 每个字符一个绝对定位的 Tm ... Tj，3 Tr 隐形
  4. 用契约 §3.2 的矩阵把 overlay 嫁接进原页，叠加 MediaBox 原点平移
"""
from __future__ import annotations

import logging
import os
from typing import Iterable, Sequence

import pikepdf

from ._font import FontSubset, build_pdf_font
from ._geom import display_to_user_matrix, expected_display_size, px_to_pt
from ._layout import layout_span

log = logging.getLogger(__name__)

__all__ = ["inject_text_layer"]

# overlay XObject 在页面 /Resources/XObject 里的键名（固定，便于重复运行不叠加）
_XOBJECT_KEY = "/OcrpdfTextLayer"
_FONT_KEY = "OcrpdfFont"


def inject_text_layer(
    pdf_in: str,
    pages: list[dict],
    pdf_out: str,
    font_path: str,
    *,
    min_text_chars: int = 25,
    max_stretch_ratio: float = 3.0,
) -> dict:
    """把 SpanList 里的文字作为隐形文字层叠加到扫描 PDF 上。

    Args:
        pdf_in: 输入 PDF（扫描件）。
        pages: 每项是一个 SpanList（契约 §2），按 page_index 对应。
        pdf_out: 输出 PDF 路径。
        font_path: TTF/TTC 母字体路径，运行时子集化后嵌入。
        min_text_chars: 页面已有文字超过该长度则跳过，不重复叠加。
        max_stretch_ratio: 逐字铺宽允许的最大拉伸比，超阈值退回自然宽度 + 左对齐。

    Returns:
        {"pages_total", "pages_stamped", "pages_skipped", "bytes_in",
         "bytes_out", "warnings"}
    """
    warnings: list[str] = []

    if not os.path.isfile(pdf_in):
        raise FileNotFoundError(pdf_in)
    if not os.path.isfile(font_path):
        raise FileNotFoundError(font_path)
    if max_stretch_ratio <= 0:
        raise ValueError("max_stretch_ratio must be positive, got %r" % (max_stretch_ratio,))

    bytes_in = os.path.getsize(pdf_in)
    plan = _plan(pages, warnings)

    with pikepdf.Pdf.open(pdf_in) as pdf:
        total = len(pdf.pages)
        by_index = {int(p.get("page_index", i)): p for i, p in enumerate(plan)}

        skipped: list[int] = []
        to_stamp: list[tuple[int, dict, object]] = []
        for i, page in enumerate(pdf.pages):
            info = by_index.get(i)
            if info is None or not info["spans"]:
                skipped.append(i)
                continue
            existing = _existing_text_len(page)
            if existing > min_text_chars:
                skipped.append(i)
                warnings.append(
                    "page %d skipped: already has %d chars of text "
                    "(min_text_chars=%d)" % (i, existing, min_text_chars)
                )
                continue
            to_stamp.append((i, info, page))

        if not to_stamp:
            if os.path.abspath(pdf_in) != os.path.abspath(pdf_out):
                pdf.save(pdf_out)
            else:
                pdf.save(pdf_out, linearize=False)
            return {
                "pages_total": total,
                "pages_stamped": 0,
                "pages_skipped": len(skipped),
                "bytes_in": bytes_in,
                "bytes_out": os.path.getsize(pdf_out),
                "warnings": warnings,
            }

        # 逐页排版（此时还不知道要嵌哪些字符，先按 span 里的全字符集收集）
        chars: list[str] = []
        seen: set[str] = set()
        for _idx, info, _page in to_stamp:
            for span in info["spans"]:
                for ch in str(span.get("text", "")):
                    if ch in seen:
                        continue
                    seen.add(ch)
                    chars.append(ch)

        subset = FontSubset(font_path, chars)
        font_obj = build_pdf_font(pdf, subset)

        for idx, info, page in to_stamp:
            _stamp_page(pdf, page, info, subset, font_obj, warnings, idx, max_stretch_ratio)

        pdf.save(pdf_out)

    return {
        "pages_total": total,
        "pages_stamped": len(to_stamp),
        "pages_skipped": len(skipped),
        "bytes_in": bytes_in,
        "bytes_out": os.path.getsize(pdf_out),
        "warnings": warnings,
    }


def _plan(pages: Iterable[dict], warnings: list[str]) -> list[dict]:
    """归一化 SpanList，算出每页的显示尺寸并剔除空 span。"""
    out: list[dict] = []
    for i, raw in enumerate(pages):
        if not isinstance(raw, dict):
            warnings.append("pages[%d] is not a dict, ignored" % i)
            continue
        spans = [s for s in (raw.get("spans") or []) if isinstance(s, dict) and s.get("text")]
        out.append({
            "page_index": int(raw.get("page_index", i)),
            "media_box": raw.get("media_box"),
            "rotation": int(raw.get("rotation", 0)),
            "display": raw.get("display") or {},
            "dpi": float((raw.get("source") or {}).get("dpi", 200.0)),
            "spans": spans,
        })
    return out


def _is_form_xobject(stream) -> bool:
    """只认 Form XObject：跳过图像(/Im*)等大二进制流。"""
    try:
        return str(stream.get("/Subtype")) == "/Form"
    except Exception:
        return False


def _collect_stream_bytes(obj, out: list, depth: int = 0) -> None:
    """递归收集内容流字节：页面 /Contents + 所有 Form XObject 的内容流。

    文字层是作为 Form XObject 嫁接进去的（见 _stamp_page），只扫页面级
    /Contents 会完全看不到它 —— 这正是 A5 幂等失效的根因。

    注意：/Resources /XObject 是个字典，其**值**才是 Stream，
    所以必须遍历字典所有值，不能只按固定键名取。
    """
    if depth > 8 or obj is None:
        return
    try:
        if isinstance(obj, pikepdf.Array):
            for item in obj:
                _collect_stream_bytes(item, out, depth + 1)
            return
        if isinstance(obj, pikepdf.Stream):
            # 只收内容类流：Form XObject 或页面内容流（后者无 /Subtype）
            subtype = obj.get("/Subtype")
            if subtype is None or str(subtype) == "/Form":
                out.append(bytes(obj.read_bytes()))
            res = obj.get("/Resources")
            if res is not None:
                _collect_stream_bytes(res, out, depth + 1)
            return
        if isinstance(obj, pikepdf.Dictionary):
            for key in obj.keys():
                if key == "/Font":
                    continue  # 字体字典里没有内容流，且可能很大
                child = obj.get(key)
                if child is not None:
                    _collect_stream_bytes(child, out, depth + 1)
            return
    except Exception:
        return


def _existing_text_len(page) -> int:
    """估计页面已有文字量，用于幂等判定。

    必须同时扫描：页面 /Contents + 所有 Form XObject 的内容流，
    否则嫁接进去的文字层对判定不可见，重复运行会叠加第二层（A5）。
    """
    chunks: list = []
    try:
        page_obj = page.obj
    except (AttributeError, KeyError):
        return 0
    _collect_stream_bytes(page_obj.get("/Contents"), chunks)
    res = page_obj.get("/Resources")
    if res is not None:
        _collect_stream_bytes(res.get("/XObject"), chunks)
    if not chunks:
        return 0
    return _count_show_strings(b"\n".join(chunks))


def _count_show_strings(data: bytes) -> int:
    """粗粒度统计 Tj/TJ 里的字符数（不追求精确，只用于幂等判定）。"""
    total = 0
    i = 0
    n = len(data)
    while i < n:
        b = data[i]
        if b == 0x28:  # "(" 字面字符串
            depth = 1
            i += 1
            start = i
            while i < n and depth:
                c = data[i]
                if c == 0x5C:  # 反斜杠转义
                    i += 2
                    continue
                if c == 0x28:
                    depth += 1
                elif c == 0x29:
                    depth -= 1
                    if depth == 0:
                        break
                i += 1
            total += max(0, i - start)
            i += 1
            continue
        if b == 0x3C and i + 1 < n and data[i + 1] != 0x3C:  # "<" 十六进制字符串
            j = data.find(b">", i + 1)
            if j < 0:
                break
            total += (j - i - 1) // 2
            i = j + 1
            continue
        i += 1
    return total


def _content_stream(subset, placements) -> bytes:
    """生成 overlay 页的内容流：每个字符一个 Tm ... Tj，全部 3 Tr 隐形。"""
    parts = [b"q", b"3 Tr"]
    current_size = None
    for pl in placements:
        if pl.size_pt != current_size:
            parts.append(("/%s %.3f Tf" % (_FONT_KEY, pl.size_pt)).encode("ascii"))
            current_size = pl.size_pt
        cid = subset.cid(pl.ch)
        if cid == 0:
            continue
        parts.append(b"1 0 0 1 %.4f %.4f Tm <%04X> Tj" % (pl.x_bu, pl.y_bu, cid))
    parts.append(b"Q")
    return b"\n".join(parts)



def _font_dict(font_obj):
    """构造 /Font 资源字典。pikepdf.Dictionary({Name: obj}) 会 bad cast，
    必须用 setitem 逐个写入。"""
    d = pikepdf.Dictionary()
    d["/" + _FONT_KEY] = font_obj
    return d

def _stamp_page(pdf, page, info, subset, font_obj, warnings, idx, max_stretch_ratio) -> None:
    media_box = _media_box(page, info)
    rotation = _rotation(page, info)
    try:
        disp_w, disp_h = expected_display_size(rotation, media_box)
    except ValueError as exc:
        warnings.append("page %d skipped: %s" % (idx, exc))
        return

    declared = info.get("display") or {}
    if declared:
        dw = declared.get("width_pt")
        dh = declared.get("height_pt")
        if dw is not None and dh is not None:
            if abs(float(dw) - disp_w) > 0.5 or abs(float(dh) - disp_h) > 0.5:
                warnings.append(
                    "page %d: declared display %.2fx%.2f != derived %.2fx%.2f; "
                    "using derived" % (idx, float(dw), float(dh), disp_w, disp_h)
                )

    dpi = info["dpi"]
    placements = []
    for span in info["spans"]:
        placements.extend(layout_span(
            span, dpi=dpi, display_h_pt=disp_h, subset=subset,
            max_stretch_ratio=max_stretch_ratio,
        ))

    if not placements:
        return

    # 体积模型（契约 R7）：字体大小 ≈ 唯一字数 × 28 字节，
    # 密集页（>1500 唯一字）会显著增大，主动告警而不是静默膨胀。
    _uniq = len({p.ch for p in placements})
    if _uniq > 1500:
        warnings.append(
            "page %d: %d unique chars -> text layer font ~%.0f KB (contract R7: "
            "~28 B/unique char); consider splitting or accepting larger output"
            % (idx, _uniq, _uniq * 28 / 1024.0)
        )

    content = _content_stream(subset, placements)

    # overlay 页尺寸必须等于 display.width_pt x display.height_pt（契约 §3.2 末尾提醒）
    overlay = pikepdf.Dictionary(
        Type=pikepdf.Name("/XObject"),
        Subtype=pikepdf.Name("/Form"),
        FormType=1,
        BBox=pikepdf.Array([0.0, 0.0, disp_w, disp_h]),
        Matrix=pikepdf.Array([1, 0, 0, 1, 0, 0]),
        Resources=pikepdf.Dictionary(Font=_font_dict(font_obj)),
    )
    overlay_stream = pdf.make_indirect(pikepdf.Stream(pdf, content, overlay))

    resources = page.obj.get("/Resources")
    if resources is None:
        page.obj["/Resources"] = pikepdf.Dictionary()
        resources = page.obj["/Resources"]
    xobjects = resources.get("/XObject")
    if xobjects is None:
        resources["/XObject"] = pikepdf.Dictionary()
        xobjects = resources["/XObject"]
    xobjects[_XOBJECT_KEY] = overlay_stream

    a, b, c, d, e, f = display_to_user_matrix(rotation, media_box)
    fragment = ("\nq %.6f %.6f %.6f %.6f %.6f %.6f cm %s Do Q\n" % (
        a, b, c, d, e, f, _XOBJECT_KEY)).encode("ascii")
    page.contents_add(pikepdf.Stream(pdf, fragment))


def _media_box(page, info) -> list[float]:
    box = None
    try:
        mb = page.obj.get("/MediaBox")
        if mb is not None:
            box = [float(v) for v in mb]
    except Exception:
        box = None
    if box is None:
        box = info.get("media_box")
    if box is None:
        raise ValueError("page has no /MediaBox")
    return [float(v) for v in box]


def _rotation(page, info) -> int:
    try:
        rot = page.obj.get("/Rotate")
        if rot is not None:
            return int(rot) % 360
    except Exception:
        pass
    return int(info.get("rotation", 0)) % 360