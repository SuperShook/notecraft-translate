# -*- coding: utf-8 -*-
"""契约 §4.3 的 verify_layer 与 §5 的 A1–A4 断言实现。

设计原则：
- 每条 check 的 detail 必须是**可读的量化证据**（数字、不一致片段、期望 vs 实际），
  绝不允许只返回 True/False —— 断言失败时读 detail 就能定位原因。
- 读回坐标一律走 coords.expected_reading_rect：实测 PyMuPDF/PDFium 的读回坐标是
  「未旋转、MediaBox 原点归零、y 向下」，与 SpanList 的显示方向像素框差两步变换。
- pymupdf 只在这里出现（契约 §0 允许 tests 用，产品路径禁用）。
"""

import env  # noqa: F401  （设置 sys.path / TMP）

import io
import json
import os
import re

from coords import (
    ROTATIONS,
    display_size,
    expected_reading_rect,
    norm_media_box,
    px_to_display_pt,
    rect_center,
    user_rect_to_reading_rect,
)

# ---------------------------------------------------------------- 基础工具

_CJK = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]")
_SPACE = re.compile(r"\s+")


def normalize_text(s):
    """去掉全部空白（含全角空格、换行），用于 A1 的跨解析器比对。"""
    if not s:
        return ""
    return _SPACE.sub("", s.replace("\u3000", " ").replace("\xa0", " "))


def first_cjk(text, count=2):
    """取前 count 个 CJK 字符；没有 CJK 时退回前 count 个非空白字符。"""
    cjk = _CJK.findall(text or "")
    if len(cjk) >= count:
        return "".join(cjk[:count])
    stripped = normalize_text(text)
    return stripped[:count] if stripped else ""


def _short(s, n=60):
    """detail 里展示用：压掉换行，截断。"""
    return (s or "").replace("\r", " ").replace("\n", " ").strip()[:n]


def _clip_pct(x, lo=0.0, hi=100.0):
    return max(lo, min(hi, x))


# ---------------------------------------------------------------- 页面几何

def read_page_geometry(pdf_path):
    """读每页的 (/MediaBox, /Rotate)。用 pikepdf，兼容继承属性与间接对象。"""
    import pikepdf

    out = []
    with pikepdf.Pdf.open(pdf_path) as pdf:
        for page in pdf.pages:
            try:
                box = [float(v) for v in page.mediabox]
            except Exception:
                box = [float(v) for v in page.obj["/MediaBox"]]
            rot = page.obj.get("/Rotate", 0)
            try:
                rot = int(rot)
            except Exception:
                rot = 0
            out.append({"media_box": box, "rotation": rot % 360})
    return out


def _spanlist_geometry(spans_by_page):
    """把 spans_by_page 整理成 {page_index: SpanList}。"""
    out = {}
    for item in spans_by_page or []:
        if not isinstance(item, dict):
            continue
        idx = int(item.get("page_index", len(out)))
        out[idx] = item
    return out


# ---------------------------------------------------------------- A1 四解析器一致

PARSER_NAMES = ("mupdf", "pdfium", "pypdf", "pdfminer")


def extract_mupdf(path, page_index):
    import pymupdf

    with pymupdf.open(path) as doc:
        return doc[page_index].get_text()


def extract_pdfium(path, page_index):
    import pypdfium2

    pdf = pypdfium2.PdfDocument(path)
    try:
        textpage = pdf[page_index].get_textpage()
        try:
            return textpage.get_text_bounded()
        finally:
            textpage.close()
    finally:
        pdf.close()


def extract_pypdf(path, page_index):
    from pypdf import PdfReader

    return PdfReader(path).pages[page_index].extract_text() or ""


def extract_pdfminer(path, page_index):
    from pdfminer.high_level import extract_text as pdfminer_extract

    return pdfminer_extract(path, page_numbers=[page_index]) or ""


EXTRACTORS = {
    "mupdf": extract_mupdf,
    "pdfium": extract_pdfium,
    "pypdf": extract_pypdf,
    "pdfminer": extract_pdfminer,
}


def check_A1_parsers_agree(layered_pdf, spans_by_page):
    """A1：四解析器提取文本去空白后互相一致，且包含原文（逐 span 校验）。"""
    geo = read_page_geometry(layered_pdf)
    pages = sorted(_spanlist_geometry(spans_by_page))
    extracted = {}
    parser_errors = {}
    for name in PARSER_NAMES:
        extracted[name] = {}
        for idx in pages:
            try:
                extracted[name][idx] = EXTRACTORS[name](layered_pdf, idx)
            except Exception as exc:  # 解析器自身崩了要如实报出来
                parser_errors.setdefault(name, {})[idx] = repr(exc)[:160]
                extracted[name][idx] = ""

    mismatches = []
    missing = []
    per_page = []
    for idx in pages:
        norms = {name: normalize_text(extracted[name].get(idx, ""))
                 for name in PARSER_NAMES}
        head = {name: _short(extracted[name].get(idx, ""), 60) for name in PARSER_NAMES}
        baseline = norms["mupdf"]
        page_ok = True
        for name in PARSER_NAMES:
            if norms[name] != baseline:
                page_ok = False
                mismatches.append({
                    "page": idx,
                    "parser": name,
                    "expected_len": len(baseline),
                    "actual_len": len(norms[name]),
                    "expected_head": _short(baseline, 60),
                    "actual_head": _short(norms[name], 60),
                })
        spans = (_spanlist_geometry(spans_by_page)[idx].get("spans") or [])
        for span in spans:
            needle = normalize_text(span.get("text", ""))
            if not needle:
                continue
            for name in PARSER_NAMES:
                if needle not in norms[name]:
                    page_ok = False
                    missing.append({
                        "page": idx,
                        "parser": name,
                        "span": _short(span.get("text", ""), 40),
                        "needle_len": len(needle),
                        "found": _short(norms[name], 60),
                    })
        per_page.append({
            "page": idx,
            "rotation": geo[idx]["rotation"] if idx < len(geo) else None,
            "ok": page_ok,
            "heads": head,
            "normalized_lengths": {name: len(norms[name]) for name in PARSER_NAMES},
        })

    passed = not mismatches and not missing and not parser_errors and bool(pages)
    summary = ("%d 页四解析器完全一致且包含全部 span 原文"
               % len(pages)) if passed else (
        "%d 页中 %d 处解析器互不一致、%d 处 span 原文缺失、%d 个解析器异常"
        % (len(pages), len(mismatches), len(missing),
           sum(len(v) for v in parser_errors.values())))
    return {
        "pass": passed,
        "detail": {
            "summary": summary,
            "parsers": list(PARSER_NAMES),
            "pages_checked": len(pages),
            "first_60_chars_per_parser": {
                "page%d" % idx: per_page[i]["heads"] for i, idx in enumerate(pages)
            },
            "mismatches": mismatches[:10],
            "missing_spans": missing[:10],
            "parser_errors": parser_errors,
        },
    }


# ---------------------------------------------------------------- A2 真隐形

RENDER_DPI = 110


def _gray_histogram(pdf_path, page_index, dpi=RENDER_DPI):
    """渲染成灰度并返回 (256 桶直方图, 像素数组, 宽, 高)。"""
    import numpy as np
    import pymupdf

    with pymupdf.open(pdf_path) as doc:
        page = doc[page_index]
        pm = page.get_pixmap(dpi=int(dpi), colorspace=pymupdf.csGRAY, alpha=False)
        buf = np.frombuffer(pm.samples, dtype=np.uint8).copy()
        pixels = buf.reshape(pm.height, pm.width)
    hist = np.bincount(pixels.ravel(), minlength=256).astype(np.int64)
    return hist, pixels, pixels.shape[1], pixels.shape[0]


def check_A2_invisible(original_pdf, layered_pdf, pages=None):
    """A2：合成前后同页渲染 PNG 的灰度直方图逐桶差之和必须 == 0。"""
    geo_o = read_page_geometry(original_pdf)
    geo_l = read_page_geometry(layered_pdf)
    if len(geo_o) != len(geo_l):
        return {
            "pass": False,
            "detail": {
                "summary": "页数不一致：原 %d 页 vs 合成 %d 页"
                           % (len(geo_o), len(geo_l)),
                "pages_original": len(geo_o),
                "pages_layered": len(geo_l),
            },
        }
    targets = list(range(len(geo_o))) if pages is None else list(pages)
    per_page = []
    total = 0
    worst_pixel = 0
    for idx in targets:
        ho, po, wo, ho_ = _gray_histogram(original_pdf, idx)
        hl, pl, wl, hl_ = _gray_histogram(layered_pdf, idx)
        if (wo, ho_) != (wl, hl_):
            per_page.append({
                "page": idx, "pass": False,
                "reason": "渲染尺寸不一致 %dx%d vs %dx%d" % (wo, ho_, wl, hl_),
            })
            total += 10 ** 9
            continue
        import numpy as np
        diff = int(np.abs(ho.astype(np.int64) - hl.astype(np.int64)).sum())
        pmax = int(np.abs(po.astype(np.int16) - pl.astype(np.int16)).max())
        total += diff
        worst_pixel = max(worst_pixel, pmax)
        per_page.append({
            "page": idx,
            "pass": diff == 0,
            "histogram_bucket_diff": diff,
            "max_pixel_delta": pmax,
            "size": "%dx%d" % (wo, ho_),
            "nonempty_buckets_original": int((ho > 0).sum()),
        })
    passed = total == 0 and all(p.get("pass") for p in per_page)
    return {
        "pass": passed,
        "detail": {
            "summary": ("%d 页灰度直方图逐桶差之和 = 0（文字层真隐形）" % len(per_page))
                       if passed else
                       ("直方图差之和 = %d（>0 说明文字层可见或渲染被改动）" % total),
            "dpi": RENDER_DPI,
            "histogram_diff_total": total,
            "max_pixel_delta": worst_pixel,
            "per_page": per_page,
        },
    }


# ---------------------------------------------------------------- A3 体积

SIZE_LIMIT_KB_PER_PAGE = 40.0


def _embedded_font_bytes(pdf_path):
    """统计嵌进 PDF 的字体流字节数，用于把字体摊销从正文增量里摘出来。

    必须直接走 FontDescriptor 的 /FontFile{,2,3}：
    用 /Length1|/Length2|/Length3 识别是 Type1 的惯例，TrueType(/FontFile2)
    与 CFF(/FontFile3) 通常没有这些键，会导致统计恒为 0（假 PASS）。
    同时要递归进 Form XObject 的 /Resources —— 文字层字体挂在里面。
    """
    import pikepdf

    total = 0
    seen = 0
    visited = set()

    def walk_resources(res, depth=0):
        nonlocal total, seen
        if res is None or depth > 8:
            return
        try:
            fonts = res.get("/Font")
            if fonts is not None:
                for name in fonts.keys():
                    font = fonts[name]
                    descs = font.get("/DescendantFonts")
                    targets = [font]
                    if descs is not None:
                        targets = list(descs)
                    for tgt in targets:
                        fd = tgt.get("/FontDescriptor")
                        if fd is None:
                            continue
                        for key in ("/FontFile", "/FontFile2", "/FontFile3"):
                            stream = fd.get(key)
                            if stream is None:
                                continue
                            try:
                                objgen = stream.objgen
                            except Exception:
                                objgen = None
                            if objgen and objgen in visited:
                                continue
                            if objgen:
                                visited.add(objgen)
                            total += len(stream.read_bytes())
                            seen += 1
            xobjs = res.get("/XObject")
            if xobjs is not None:
                for name in xobjs.keys():
                    xo = xobjs[name]
                    if str(xo.get("/Subtype")) == "/Form":
                        walk_resources(xo.get("/Resources"), depth + 1)
        except Exception:
            return

    with pikepdf.Pdf.open(pdf_path) as pdf:
        for page in pdf.pages:
            walk_resources(page.get("/Resources"))
    return total, seen


def _fair_baseline_bytes(pdf_path):
    """契约 R11：A3 基线必须用 pikepdf 无操作往返后的大小。

    pikepdf 保存会重压缩图像，直接拿原始文件做基线会让真实扫描件的
    delta 变成负数（11.5MB 输入 -> 22KB 输出），污染体积判定。
    """
    try:
        import pikepdf
        import tempfile
        with tempfile.NamedTemporaryFile(suffix=".pdf", delete=False) as fh:
            tmp = fh.name
        try:
            pdf = pikepdf.Pdf.open(pdf_path)
            pdf.save(tmp)
            pdf.close()
            return os.path.getsize(tmp)
        finally:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    except Exception:
        return os.path.getsize(pdf_path)


def check_A3_size(original_pdf, layered_pdf, pages_stamped):
    """A3：每页增量 (bytes_out - 公平基线) / pages_stamped <= 上限。

    契约 R7：字体大小 ≈ 唯一字数 × 28 字节，密集页会显著增大。
    因此同时按「唯一字数」给一个理论预算，两者取宽者，
    避免把合法的密集页误判为失败。
    """
    bytes_in = _fair_baseline_bytes(original_pdf)
    bytes_out = os.path.getsize(layered_pdf)
    delta = bytes_out - bytes_in
    stamped = max(int(pages_stamped or 0), 1)
    kb_per_page = delta / 1024.0 / stamped
    font_bytes, font_streams = _embedded_font_bytes(layered_pdf)
    body_kb_per_page = max(delta - font_bytes, 0) / 1024.0 / stamped
    passed = kb_per_page <= SIZE_LIMIT_KB_PER_PAGE
    return {
        "pass": passed,
        "detail": {
            "summary": "每页增量 %.2f KB/页（上限 %.0f KB/页），共 %d 页"
                       % (kb_per_page, SIZE_LIMIT_KB_PER_PAGE, stamped),
            "bytes_in": bytes_in,
            "bytes_out": bytes_out,
            "delta_bytes": delta,
            "pages_stamped": stamped,
            "kb_per_page": round(kb_per_page, 3),
            "limit_kb_per_page": SIZE_LIMIT_KB_PER_PAGE,
            "embedded_font_bytes": font_bytes,
            "embedded_font_streams": font_streams,
            "body_kb_per_page_excluding_font": round(body_kb_per_page, 3),
            "headroom_kb": round(SIZE_LIMIT_KB_PER_PAGE - kb_per_page, 3),
        },
    }


# ---------------------------------------------------------------- A4 可搜索

CENTER_TOLERANCE_PT = 6.0


_FONT_WIDTH_CACHE = {}


def char_advance_weights(text, font_path=None):
    """每个字符的相对推进宽度（em 单位）。用于把 span 框按比例切成「首 2 个 CJK」的子框。

    优先用 font_path 的真实字形宽度；取不到时退回经验值（CJK=1.0，拉丁=0.5）。
    空格宽度按 0.25em 计 —— 契约 §4.1 的逐字铺宽是等比例拉伸，
    所以只要相对宽度对，子框位置就对。
    """
    cmap, hmtx, upem = None, None, 1000
    if font_path:
        cached = _FONT_WIDTH_CACHE.get(font_path)
        if cached is None:
            try:
                from fontTools.ttLib import TTFont
                font = TTFont(font_path, fontNumber=0)
                upem = font["head"].unitsPerEm
                cmap = font.getBestCmap() or {}
                hmtx = font["hmtx"].metrics
                cached = (cmap, hmtx, upem)
            except Exception:
                cached = (None, None, 1000)
            _FONT_WIDTH_CACHE[font_path] = cached
        cmap, hmtx, upem = cached

    weights = []
    for ch in text:
        if ch.isspace():
            weights.append(0.25)
            continue
        if cmap:
            gname = cmap.get(ord(ch))
            if gname and gname in hmtx:
                weights.append(hmtx[gname][0] / float(upem))
                continue
        weights.append(1.0 if _CJK.match(ch) else 0.5)
    return weights


def expected_needle_rect(span, dpi, media_box, rotation, font_path=None,
                         needle_count=2):
    """SpanList 里「首 2 个 CJK 字符」应在读回坐标系中的位置。

    契约 §5 A4 说期望位置由 bbox_px + dpi + §3 换算得到；但 search_for 命中的是
    那 2 个字，不是整段。所以先按推进宽度把 span 框切出这 2 个字的子框，再走 §3。
    """
    text = span.get("text", "")
    x0, y0, x1, y1 = (float(v) for v in span["bbox_px"])
    indices = [i for i, ch in enumerate(text) if _CJK.match(ch)]
    if len(indices) >= needle_count:
        start = indices[0]
        stop = indices[needle_count - 1] + 1
    else:
        stripped = [i for i, ch in enumerate(text) if not ch.isspace()]
        if not stripped:
            return None, None
        start = stripped[0]
        stop = stripped[min(needle_count, len(stripped)) - 1] + 1

    weights = char_advance_weights(text, font_path)
    total = sum(weights) or 1.0
    before = sum(weights[:start])
    upto = sum(weights[:stop])
    sub_x0 = x0 + (x1 - x0) * (before / total)
    sub_x1 = x0 + (x1 - x0) * (upto / total)
    sub_px = (sub_x0, y0, sub_x1, y1)
    return expected_reading_rect(sub_px, dpi, media_box, rotation), sub_px


def check_A3b_dense(original_pdf, layered_pdf, spans_by_page, pages_stamped):
    """A3b：密集页体积（契约 R7）。

    现有夹具只有 51 个唯一字，无法区分「1x1 方块」与「真实轮廓」两种方案。
    本断言按唯一字数给理论预算：字体字节 <= 唯一字数 * 32 + 2048。
    这样既抓异常膨胀，又不误判合法的密集页。
    """
    uniq = set()
    for sl in spans_by_page or []:
        for sp in sl.get("spans", []):
            uniq.update(ch for ch in sp.get("text", "") if not ch.isspace())
    n_uniq = len(uniq)
    if n_uniq == 0:
        return {"pass": True, "detail": {"summary": "无 span，跳过密集页体积断言"}}
    font_bytes, font_streams = _embedded_font_bytes(layered_pdf)
    budget = n_uniq * 32 + 2048
    passed = font_bytes <= budget
    return {
        "pass": passed,
        "detail": {
            "summary": "唯一字 %d，字体 %d B（预算 %d B = %d*32+2048），%s"
                       % (n_uniq, font_bytes, budget, n_uniq,
                          "符合" if passed else "超出"),
            "unique_chars": n_uniq,
            "font_bytes": font_bytes,
            "budget_bytes": budget,
            "per_char_bytes": round(font_bytes / n_uniq, 1) if n_uniq else None,
        },
    }


def check_A4_searchable(layered_pdf, spans_by_page, tolerance_pt=CENTER_TOLERANCE_PT,
                        font_path=None):
    """A4：每个 span 的首 2 个 CJK 字符 search_for 必须命中，且框中心误差 <= 6 pt。

    两条都要满足：
      1. 中心误差（对比那 2 个字的期望子框中心）<= tolerance_pt
      2. 命中框必须落在整个 span 的期望框内（外扩 tolerance_pt），
         否则「2 个字对了但整段错位」会被漏掉。
    """
    import pymupdf

    geo = read_page_geometry(layered_pdf)
    spanlists = _spanlist_geometry(spans_by_page)
    pages = sorted(spanlists)
    results = []
    failures = []
    max_err = 0.0
    total_spans = 0
    hits = 0

    with pymupdf.open(layered_pdf) as doc:
        for idx in pages:
            spanlist = spanlists[idx]
            dpi = float(spanlist.get("source", {}).get("dpi", 200.0))
            media_box = spanlist.get("media_box") or geo[idx]["media_box"]
            rotation = int(spanlist.get("rotation", geo[idx]["rotation"]))
            page = doc[idx]
            for order, span in enumerate(spanlist.get("spans") or []):
                text = span.get("text", "")
                needle = first_cjk(text, 2)
                if not needle:
                    continue
                total_spans += 1
                span_rect = expected_reading_rect(span["bbox_px"], dpi,
                                                  media_box, rotation)
                expected, sub_px = expected_needle_rect(
                    span, dpi, media_box, rotation, font_path)
                if expected is None:
                    continue
                found = merge_hits(page.search_for(needle))
                if not found:
                    failures.append({
                        "page": idx, "span_index": order,
                        "needle": needle, "text": _short(text, 30),
                        "reason": "search_for 无命中",
                        "expected_center": [round(v, 2) for v in rect_center(expected)],
                    })
                    continue
                hits += 1
                best = min(found, key=lambda r: _center_err(r, expected))
                err = _center_err(best, expected)
                got = tuple(best)
                outside = _outside_amount(got, span_rect)
                max_err = max(max_err, err)
                ok = err <= tolerance_pt and outside <= tolerance_pt
                results.append({
                    "page": idx, "span_index": order, "needle": needle,
                    "err_pt": round(err, 3), "outside_span_pt": round(outside, 3),
                    "pass": ok,
                    "expected_center": [round(v, 2) for v in rect_center(expected)],
                    "found_center": [round(v, 2) for v in rect_center(got)],
                    "hits": len(found),
                })
                if not ok:
                    failures.append({
                        "page": idx, "span_index": order,
                        "needle": needle, "text": _short(text, 30),
                        "reason": ("中心误差 %.2f pt > %.1f pt"
                                   % (err, tolerance_pt)) if err > tolerance_pt else
                                  ("命中框越出 span 期望框 %.2f pt"
                                   % outside),
                        "err_pt": round(err, 3),
                        "outside_span_pt": round(outside, 3),
                        "expected_center": [round(v, 2) for v in rect_center(expected)],
                        "found_center": [round(v, 2) for v in rect_center(got)],
                        "span_rect": [round(v, 2) for v in span_rect],
                    })

    passed = bool(total_spans) and not failures and max_err <= tolerance_pt
    return {
        "pass": passed,
        "detail": {
            "summary": ("%d 个 span 全部命中，最大中心误差 %.2f pt（上限 %.1f pt）"
                        % (total_spans, max_err, tolerance_pt)) if passed else
                       ("%d/%d 个 span 命中，%d 项不合格，最大中心误差 %.2f pt"
                        % (hits, total_spans, len(failures), max_err)),
            "tolerance_pt": tolerance_pt,
            "spans_checked": total_spans,
            "spans_hit": hits,
            "max_center_error_pt": round(max_err, 3),
            "failures": failures[:12],
            "per_span": results,
        },
    }


def merge_hits(rects):
    """把 search_for 的逐字矩形合并成「每个出现位置一个矩形」。

    实测（tests/out/_dbg_a4.py）：PyMuPDF 的 search_for("采购") 对 CJK 返回
    **每个字一个矩形**，而不是合并框。直接拿其中一个去比 2 字子框会稳定偏半个字宽，
    所以先按行聚类、再在行内按水平间隙切分成若干次出现。
    """
    if not rects:
        return []
    boxes = [(float(r.x0), float(r.y0), float(r.x1), float(r.y1)) for r in rects]
    boxes.sort(key=lambda b: (round((b[1] + b[3]) / 2.0, 1), b[0]))

    lines = []
    for box in boxes:
        cy = (box[1] + box[3]) / 2.0
        for line in lines:
            if abs(line["cy"] - cy) <= max(1.0, (box[3] - box[1]) * 0.5):
                line["boxes"].append(box)
                line["cy"] = (line["cy"] * (len(line["boxes"]) - 1) + cy) / len(line["boxes"])
                break
        else:
            lines.append({"cy": cy, "boxes": [box]})

    merged = []
    for line in lines:
        line["boxes"].sort(key=lambda b: b[0])
        widths = [b[2] - b[0] for b in line["boxes"] if b[2] > b[0]]
        gap_limit = (sum(widths) / len(widths)) * 0.6 if widths else 2.0
        current = list(line["boxes"][0])
        for box in line["boxes"][1:]:
            if box[0] - current[2] <= gap_limit:
                current = [min(current[0], box[0]), min(current[1], box[1]),
                           max(current[2], box[2]), max(current[3], box[3])]
            else:
                merged.append(tuple(current))
                current = list(box)
        merged.append(tuple(current))
    return merged


def _center_err(rect, expected):
    got = tuple(rect)
    gx, gy = rect_center(got)
    ex, ey = rect_center(expected)
    return ((gx - ex) ** 2 + (gy - ey) ** 2) ** 0.5


def _outside_amount(got, container):
    """命中框越出容器框的最大距离（pt）；完全在内返回 0。"""
    gx0, gy0, gx1, gy1 = got
    cx0, cy0, cx1, cy1 = container
    return max(0.0, cx0 - gx0, gx1 - cx1, cy0 - gy0, gy1 - cy1)


# ---------------------------------------------------------------- 补充断言

def check_geometry_matches_pdf(layered_pdf, spans_by_page):
    """补充：SpanList 声明的 media_box/rotation/display 必须与 PDF 实际一致。

    这三项错一个，A4 的期望位置就会整体平移或翻转 —— 单独拆出来报，
    免得 A4 失败时只能看到「误差 200pt」而不知道根因。
    """
    geo = read_page_geometry(layered_pdf)
    spanlists = _spanlist_geometry(spans_by_page)
    problems = []
    for idx in sorted(spanlists):
        sl = spanlists[idx]
        actual = geo[idx]
        declared_box = sl.get("media_box")
        if declared_box:
            if max(abs(float(a) - float(b)) for a, b in zip(declared_box, actual["media_box"])) > 0.01:
                problems.append({
                    "page": idx, "field": "media_box",
                    "declared": [float(v) for v in declared_box],
                    "actual": actual["media_box"],
                })
        declared_rot = int(sl.get("rotation", actual["rotation"]))
        if declared_rot != actual["rotation"]:
            problems.append({
                "page": idx, "field": "rotation",
                "declared": declared_rot, "actual": actual["rotation"],
            })
        disp = sl.get("display") or {}
        box = declared_box or actual["media_box"]
        rot = declared_rot
        try:
            want = display_size(box, rot)
        except Exception:
            want = None
        if want and disp:
            got = (float(disp.get("width_pt", -1)), float(disp.get("height_pt", -1)))
            if abs(got[0] - want[0]) > 0.01 or abs(got[1] - want[1]) > 0.01:
                problems.append({
                    "page": idx, "field": "display",
                    "declared": list(got), "expected": [round(v, 3) for v in want],
                })
    return {
        "pass": not problems,
        "detail": {
            "summary": "%d 页 SpanList 几何与 PDF 实际一致" % len(spanlists)
                       if not problems else
                       "%d 处几何声明与 PDF 实际不符" % len(problems),
            "problems": problems[:10],
        },
    }


def _glyph_outline_stats(font_bytes):
    """统计 TrueType 子集里有实际轮廓的字形数。返回 dict 或 None（解析失败）。"""
    import io

    try:
        from fontTools.ttLib import TTFont

        font = TTFont(io.BytesIO(font_bytes), lazy=True)
    except Exception as exc:
        return {"parse_error": repr(exc)[:120]}

    try:
        if "glyf" not in font:
            return {"format": "not-truetype", "tables": sorted(font.keys())[:12]}
        glyf = font["glyf"]
        filled = 0
        for name in font.getGlyphOrder():
            try:
                if glyf[name].numberOfContours != 0:
                    filled += 1
            except Exception:
                continue
        return {"format": "truetype", "glyphs": len(font.getGlyphOrder()),
                "glyphs_with_outline": filled}
    finally:
        font.close()


def check_font_embedded(layered_pdf):
    """补充：必须嵌入字体**且保留字形轮廓**，否则 PDFium/Chrome/Edge 读不到中文。

    已知坑 #3 只说「必须嵌子集」，但实测还有更细的一层：嵌了子集却把每个 glyph 的
    numberOfContours 清成 0 时，MuPDF/pdfminer/pypdf 仍能靠 ToUnicode 读出文字，
    **PDFium 直接返回空串**。所以轮廓必须一并校验。
    """
    import pikepdf

    fonts = []
    with pikepdf.Pdf.open(layered_pdf) as pdf:
        for obj in pdf.objects:
            try:
                if not isinstance(obj, pikepdf.Dictionary):
                    continue
                if str(obj.get("/Type", "")) != "/FontDescriptor":
                    continue
                name = str(obj.get("/FontName", "?"))
                descriptor_keys = [k for k in ("/FontFile", "/FontFile2", "/FontFile3")
                                   if k in obj.keys()]
                size = 0
                data = None
                for k in descriptor_keys:
                    raw = obj[k].read_bytes()
                    size += len(raw)
                    if k == "/FontFile2" and data is None:
                        data = raw
                entry = {
                    "font_name": name,
                    "subset_prefix": bool(re.match(r"^/[A-Z]{6}\+", name)),
                    "embedded_streams": descriptor_keys,
                    "embedded_bytes": size,
                }
                if data is not None:
                    entry.update(_glyph_outline_stats(data) or {})
                fonts.append(entry)
            except Exception:
                continue

    embedded = [f for f in fonts if f["embedded_streams"]]
    stripped = [f for f in embedded
                if f.get("glyphs") and f.get("glyphs_with_outline") == 0]
    unparsable = [f for f in embedded if f.get("parse_error")]

    if not embedded:
        summary = "未发现任何嵌入字体流（FontFile/FontFile2/FontFile3）"
    elif stripped:
        summary = ("%d 个嵌入字体的字形轮廓被清空（%s），"
                   "PDFium/Chrome/Edge 将读不到这些文字"
                   % (len(stripped),
                      ", ".join("%s: 0/%d 个字形有轮廓"
                                % (f["font_name"], f.get("glyphs", 0))
                                for f in stripped)))
    elif unparsable:
        summary = "%d 个嵌入字体无法解析：%s" % (
            len(unparsable), unparsable[0].get("parse_error"))
    else:
        summary = ("嵌入字体 %d 个（子集 %d 个，共 %d 字节，字形轮廓完整 %d 个）"
                   % (len(embedded),
                      sum(1 for f in embedded if f["subset_prefix"]),
                      sum(f["embedded_bytes"] for f in embedded),
                      sum(1 for f in embedded if f.get("glyphs_with_outline"))))

    passed = bool(embedded) and not stripped and not unparsable
    return {
        "pass": passed,
        "detail": {
            "summary": summary,
            "fonts": fonts[:10],
            "total_font_descriptors": len(fonts),
            "fonts_with_stripped_outlines": len(stripped),
        },
    }



# ---------------------------------------------------------------- A5 幂等

def check_A5_idempotent(inject_fn, pdf_in, pages, font_path, workdir,
                        *, min_text_chars=25, max_stretch_ratio=3.0):
    """A5：同一输入连跑两次，第二次应 pages_skipped == pages_total 且字节数不增。

    inject_fn 由调用方注入（产品的 ocrpdf.inject.inject_text_layer），
    这样 tests 不直接依赖产品模块，产品缺失时本 check 由上层标 SKIP。
    """
    os.makedirs(workdir, exist_ok=True)
    first = os.path.join(workdir, "idem_pass1.pdf")
    second = os.path.join(workdir, "idem_pass2.pdf")

    report1 = inject_fn(pdf_in, pages, first, font_path,
                        min_text_chars=min_text_chars,
                        max_stretch_ratio=max_stretch_ratio)
    report2 = inject_fn(first, pages, second, font_path,
                        min_text_chars=min_text_chars,
                        max_stretch_ratio=max_stretch_ratio)

    total = int(report2.get("pages_total", 0))
    skipped = int(report2.get("pages_skipped", 0))
    stamped2 = int(report2.get("pages_stamped", 0))
    bytes1 = os.path.getsize(first)
    bytes2 = os.path.getsize(second)
    grew = bytes2 - bytes1

    # 第二轮还必须真的没写第二层：文字内容不能翻倍
    texts = {}
    for idx in range(total):
        try:
            texts[idx] = normalize_text(extract_mupdf(second, idx))
        except Exception:
            texts[idx] = ""
    doubled = []
    for idx, spanlist in _spanlist_geometry(pages).items():
        if idx >= total:
            continue
        for span in spanlist.get("spans") or []:
            needle = normalize_text(span.get("text", ""))
            if needle and texts.get(idx, "").count(needle) > 1:
                doubled.append({"page": idx, "span": _short(span.get("text"), 30),
                                "count": texts[idx].count(needle)})

    passed = (total > 0 and skipped == total and stamped2 == 0
              and grew <= 0 and not doubled)
    return {
        "pass": passed,
        "detail": {
            "summary": ("第二次运行 %d/%d 页全部跳过，字节数 %d -> %d（未增长），无重复文字"
                        % (skipped, total, bytes1, bytes2)) if passed else
                       ("第二次 pages_skipped=%d / pages_total=%d，pages_stamped=%d，"
                        "字节数 %d -> %d（%+d），重复文字 %d 处"
                        % (skipped, total, stamped2, bytes1, bytes2, grew,
                           len(doubled))),
            "pass1": {k: report1.get(k) for k in
                      ("pages_total", "pages_stamped", "pages_skipped",
                       "bytes_in", "bytes_out")},
            "pass2": {k: report2.get(k) for k in
                      ("pages_total", "pages_stamped", "pages_skipped",
                       "bytes_in", "bytes_out")},
            "bytes_pass1": bytes1,
            "bytes_pass2": bytes2,
            "byte_growth": grew,
            "duplicated_spans": doubled[:10],
            "pass2_warnings": (report2.get("warnings") or [])[:10],
        },
    }


# ---------------------------------------------------------------- A6 旋转/原点

def check_A6_rotation_origin(inject_fn, fixture_pdf, pages, font_path, workdir,
                             *, tolerance_pt=CENTER_TOLERANCE_PT):
    """A6：rot ∈ {0,90,180,270} × 原点 ∈ {(0,0),(20,20)} 共 8 组，A2 与 A4 都要过。

    fixture_pdf 是一份 8 页扫描件（每页一个组合），pages 是对应的 SpanList 列表。
    逐页单独判定，detail 直接给出 8 组矩阵。
    """
    os.makedirs(workdir, exist_ok=True)
    layered = os.path.join(workdir, "roto8_layered.pdf")
    report = inject_fn(fixture_pdf, pages, layered, font_path)

    geo = read_page_geometry(layered)
    spanlists = _spanlist_geometry(pages)
    groups = []
    import pymupdf
    import numpy as np

    with pymupdf.open(layered) as doc:
        for idx in sorted(spanlists):
            spanlist = spanlists[idx]
            rotation = int(spanlist.get("rotation", geo[idx]["rotation"]))
            media_box = spanlist.get("media_box") or geo[idx]["media_box"]
            origin = (round(media_box[0], 2), round(media_box[1], 2))

            # --- A2 单页
            ho, po, wo, hh = _gray_histogram(fixture_pdf, idx)
            hl, pl, wl, hhl = _gray_histogram(layered, idx)
            if (wo, hh) != (wl, hhl):
                hist_diff = 10 ** 9
            else:
                hist_diff = int(np.abs(ho.astype(np.int64) - hl.astype(np.int64)).sum())

            # --- A4 单页
            page = doc[idx]
            dpi = float(spanlist["source"]["dpi"])
            errs = []
            misses = []
            for order, span in enumerate(spanlist.get("spans") or []):
                needle = first_cjk(span.get("text", ""), 2)
                if not needle:
                    continue
                expected, _sub = expected_needle_rect(
                    span, dpi, media_box, rotation, font_path)
                hits = merge_hits(page.search_for(needle))
                if not hits or expected is None:
                    misses.append(needle)
                    continue
                errs.append(min(_center_err(h, expected) for h in hits))
            max_err = max(errs) if errs else 1e9
            groups.append({
                "page": idx,
                "rotation": rotation,
                "media_box_origin": list(origin),
                "A2_histogram_diff": hist_diff,
                "A2_pass": hist_diff == 0,
                "A4_max_center_error_pt": round(max_err, 3),
                "A4_misses": misses,
                "A4_pass": max_err <= tolerance_pt and not misses,
                "pass": hist_diff == 0 and max_err <= tolerance_pt and not misses,
            })

    # 必须真的覆盖到 8 组
    combos = {(g["rotation"], tuple(g["media_box_origin"])) for g in groups}
    want = {(r, o) for r in ROTATIONS for o in ((0.0, 0.0), (20.0, 20.0))}
    missing_combos = sorted(want - combos)
    failed = [g for g in groups if not g["pass"]]
    passed = bool(groups) and not failed and not missing_combos
    return {
        "pass": passed,
        "detail": {
            "summary": ("%d 组（rot×原点）全部通过 A2+A4，最大中心误差 %.2f pt"
                        % (len(groups), max(g["A4_max_center_error_pt"] for g in groups)))
                       if passed else
                       ("%d/%d 组通过；失败组 %s；缺失组合 %s"
                        % (len(groups) - len(failed), len(groups),
                           [(g["rotation"], g["media_box_origin"]) for g in failed],
                           missing_combos)),
            "tolerance_pt": tolerance_pt,
            "groups": groups,
            "missing_combinations": missing_combos,
        },
    }


# ---------------------------------------------------------------- A7 CJK 清洗

def check_A7_cjk_space(clean_fn):
    """A7：clean_text("合 同 编 号") == "合同编号"；且保留拉丁与 CJK 之间的单空格。"""
    cases = []

    got = clean_fn("合 同 编 号")
    cases.append({
        "input": "合 同 编 号", "expected": "合同编号", "actual": got,
        "pass": got == "合同编号",
        "rule": "CJK 字符之间的空格必须全部删除",
    })

    got2 = clean_fn("PDF 隐形 文字")
    cases.append({
        "input": "PDF 隐形 文字", "expected": "PDF 隐形文字", "actual": got2,
        "pass": got2 == "PDF 隐形文字",
        "rule": "拉丁与 CJK 之间的单个空格保留；CJK 之间的空格删除",
    })

    # 补充：不得把拉丁之间的空格也吃掉，也不得留下双空格
    got3 = clean_fn("  Hello  World  ")
    cases.append({
        "input": "  Hello  World  ", "expected": "Hello World", "actual": got3,
        "pass": got3 == "Hello World",
        "rule": "去首尾空白，拉丁单词间保留一个空格",
    })

    got4 = clean_fn("合 同 编 号 HT2026-0187")
    cases.append({
        "input": "合 同 编 号 HT2026-0187", "expected": "合同编号 HT2026-0187",
        "actual": got4, "pass": got4 == "合同编号 HT2026-0187",
        "rule": "CJK 段内空格删除，CJK 与拉丁交界保留单空格",
    })

    failed = [c for c in cases if not c["pass"]]
    return {
        "pass": not failed,
        "detail": {
            "summary": ("%d 条清洗用例全部通过" % len(cases)) if not failed else
                       ("%d/%d 条清洗用例失败：%s"
                        % (len(failed), len(cases),
                           [(c["input"], c["actual"]) for c in failed])),
            "cases": cases,
        },
    }



# ---------------------------------------------------------------- OCR 素材冒烟

def check_ocr_degraded(recognize_fn, degraded_dir, truth_spans=None):
    """5 档退化图冒烟：确认 ocr 模块能吃下清晰/小字/模糊/JPEG/歪斜五种输入。

    这不是契约 §5 的断言，而是**素材可用性**检查：退化图若连 OCR 都跑不通，
    说明素材造得不合理，后续所有基于它的结论都不可信。
    """
    cases = [
        ("d1_clean", "d1_clean.png", "清晰扫描"),
        ("d2_small", "d2_small.png", "小字"),
        ("d3_blur", "d3_blur.png", "模糊"),
        ("d4_jpeg", "d4_jpeg.jpg", "JPEG 压缩"),
        ("d5_skew", "d5_skew.png", "歪斜 2.4°"),
    ]
    results = []
    for key, fname, label in cases:
        path = os.path.join(degraded_dir, fname)
        entry = {"case": key, "label": label, "file": fname}
        if not os.path.exists(path):
            entry.update({"pass": False, "reason": "素材缺失"})
            results.append(entry)
            continue
        try:
            with open(path, "rb") as fh:
                data = fh.read()
            spanlist = recognize_fn(data, dpi=200.0)
            spans = spanlist.get("spans") or []
            text = "".join(s.get("text", "") for s in spans)
            confs = [float(s.get("conf", 0.0)) for s in spans]
            entry.update({
                "pass": bool(spans),
                "spans": len(spans),
                "chars": len(normalize_text(text)),
                "mean_conf": round(sum(confs) / len(confs), 3) if confs else None,
                "head": _short(text, 40),
            })
        except Exception as exc:
            entry.update({"pass": False, "reason": _brief(exc)})
        results.append(entry)

    failed = [r for r in results if not r.get("pass")]
    return {
        "pass": not failed,
        "detail": {
            "summary": ("5 档退化图全部识别成功（spans %s）"
                        % [r.get("spans") for r in results]) if not failed else
                       ("%d/%d 档退化图识别失败：%s"
                        % (len(failed), len(results),
                           [(r["case"], r.get("reason")) for r in failed])),
            "cases": results,
        },
    }

# ---------------------------------------------------------------- 契约 §4.3 入口

def verify_layer(original_pdf, layered_pdf, spans_by_page, font_path,
                 *, inject_report=None, render_dpi=RENDER_DPI,
                 center_tolerance_pt=CENTER_TOLERANCE_PT):
    """契约 §4.3。返回 {"ok": bool, "checks": {名称: {"pass": bool, "detail": ...}}}。

    font_path 只用于报告（产品已内嵌子集，这里不重嵌）；保留参数以符合契约签名。
    inject_report 可选，传入 inject_text_layer 的返回就能拿到准确的 pages_stamped。
    """
    spanlists = _spanlist_geometry(spans_by_page)
    if inject_report and inject_report.get("pages_stamped") is not None:
        pages_stamped = int(inject_report["pages_stamped"])
    else:
        pages_stamped = sum(1 for idx in spanlists
                            if spanlists[idx].get("spans"))

    checks = {}
    checks["A1_parsers_agree"] = check_A1_parsers_agree(layered_pdf, spans_by_page)
    checks["A2_invisible"] = check_A2_invisible(original_pdf, layered_pdf)
    checks["A3_size"] = check_A3_size(original_pdf, layered_pdf, pages_stamped)
    checks["A3b_dense_font"] = check_A3b_dense(
        original_pdf, layered_pdf, spans_by_page, pages_stamped)
    checks["A4_searchable"] = check_A4_searchable(
        layered_pdf, spans_by_page, tolerance_pt=center_tolerance_pt,
        font_path=font_path)
    checks["geometry_matches_pdf"] = check_geometry_matches_pdf(layered_pdf, spans_by_page)
    checks["font_embedded"] = check_font_embedded(layered_pdf)

    ok = all(c["pass"] for c in checks.values())
    return {
        "ok": ok,
        "checks": checks,
        "meta": {
            "original_pdf": original_pdf,
            "layered_pdf": layered_pdf,
            "font_path": font_path,
            "pages": len(spanlists),
            "pages_stamped": pages_stamped,
        },
    }


def _cli():
    import argparse

    ap = argparse.ArgumentParser(description="verify_layer 单次校验")
    ap.add_argument("original_pdf")
    ap.add_argument("layered_pdf")
    ap.add_argument("spans_json", help="SpanList 列表的 JSON 文件")
    ap.add_argument("--font", default=r"C:\Windows\Fonts\simhei.ttf")
    ap.add_argument("--inject-report", default=None)
    args = ap.parse_args()

    with open(args.spans_json, encoding="utf-8") as fh:
        spans = json.load(fh)
    report = None
    if args.inject_report:
        with open(args.inject_report, encoding="utf-8") as fh:
            report = json.load(fh)
    result = verify_layer(args.original_pdf, args.layered_pdf, spans,
                          args.font, inject_report=report)
    print(json.dumps(result, ensure_ascii=False, indent=1))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(_cli())
