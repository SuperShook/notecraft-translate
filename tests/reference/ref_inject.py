# -*- coding: utf-8 -*-
"""测试专用参考合成器 —— 只用来验证验收套件本身，不是产品实现。

存在的理由：ocrpdf.inject 未就绪时，A1–A7 全都会 SKIP，套件就等于没被验证过。
这个文件按契约 §3.2 走一遍最小可行路径，让 A1–A7 至少有一条已知能过的样本。

严禁被产品代码 import。产品路径在 src/ocrpdf/inject/。
"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(
    os.path.abspath(__file__))), "acceptance"))

import env  # noqa: F401,E402

import coords  # noqa: E402

# 字号不再用固定的「框高 × 系数」猜：SpanList 的 bbox 是**墨迹框**（OCR 给出的
# 就是笔画外接框），而字号是 em 尺寸。CJK 字形墨迹通常只占 em 的 ~0.86，
# 直接乘 0.78 会让字整体偏小且下沉。这里改成按字体真实字形度量反解，见 _fit_metrics()。
FALLBACK_INK_HEIGHT = 0.86  # 取不到字形度量时的兜底墨迹高/em
FALLBACK_INK_DESCENT = -0.12  # 兜底：墨迹底相对基线的位置/em


# ---------------------------------------------------------------- 字体子集

def _subset_font(font_path, chars, out_path):
    """子集化并返回 {char: (gid, width_units)} 与 upem。

    先子集再读 cmap：fontTools 默认会重排 GID，用子集后的 cmap 才能拿到真实 GID。
    """
    from fontTools import subset
    from fontTools.ttLib import TTFont

    options = subset.Options()
    options.set(layout_features=[])
    options.name_IDs = []
    options.name_legacy = False
    options.name_languages = []
    options.notdef_outline = True
    options.recalc_bounds = True
    options.drop_tables += ["GSUB", "GPOS", "GDEF", "DSIG"]
    options.retain_gids = False

    font = TTFont(font_path)
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(text="".join(sorted(chars)))
    subsetter.subset(font)
    font.save(out_path)
    font.close()

    sub = TTFont(out_path)
    upem = sub["head"].unitsPerEm
    cmap = sub.getBestCmap() or {}
    hmtx = sub["hmtx"]
    glyph_order = sub.getGlyphOrder()
    gid_of = {name: i for i, name in enumerate(glyph_order)}
    info = {}
    for ch in chars:
        gname = cmap.get(ord(ch))
        if gname is None:
            continue
        gid = gid_of.get(gname, 0)
        width = hmtx[gname][0] if gname in hmtx.metrics else upem
        info[ch] = (gid, width)
    bbox = [int(v) for v in sub["head"].unitsPerEm and
            [sub["head"].xMin, sub["head"].yMin, sub["head"].xMax, sub["head"].yMax]]
    ascent = int(sub["hhea"].ascent)
    descent = int(sub["hhea"].descent)
    sub.close()
    return info, upem, bbox, ascent, descent


def _glyph_ink_bounds(font, gname, upem):
    """返回 (yMin, yMax) 相对基线的墨迹范围（em 单位）；取不到返回 None。"""
    try:
        if "glyf" in font:
            glyph = font["glyf"][gname]
            if glyph.numberOfContours == 0:
                return None
            glyph.recalcBounds(font["glyf"])
            return (glyph.yMin / upem, glyph.yMax / upem)
        if "CFF " in font:
            cff = font["CFF "].cff
            td = cff[cff.fontNames[0]].CharStrings[gname]
            bounds = td.calcBounds(cff[cff.fontNames[0]].CharStrings)
            if bounds:
                return (bounds[1] / upem, bounds[3] / upem)
    except Exception:
        return None
    return None


def _fit_metrics(subset_path, info):
    """按字体真实字形度量反解「墨迹框 -> 字号 / 基线」。

    返回 (ink_height_em, ink_descent_em)：CJK 字形墨迹高占 em 的比例，
    以及墨迹底相对基线的位置（负数表示在基线下方）。
    """
    from fontTools.ttLib import TTFont

    font = TTFont(subset_path, fontNumber=0)
    upem = font["head"].unitsPerEm
    heights = []
    descents = []
    # 用子集里真实存在的 CJK 字形统计，取中位数抗异常字形
    cmap = font.getBestCmap() or {}
    for ch in info:
        if not ("一" <= ch <= "鿿"):
            continue
        gname = cmap.get(ord(ch))
        if not gname:
            continue
        bounds = _glyph_ink_bounds(font, gname, upem)
        if bounds:
            heights.append(bounds[1] - bounds[0])
            descents.append(bounds[0])
    font.close()
    if heights:
        heights.sort()
        descents.sort()
        return heights[len(heights) // 2], descents[len(descents) // 2]
    return FALLBACK_INK_HEIGHT, FALLBACK_INK_DESCENT


def _build_tounicode(info):
    lines = []
    for ch, (gid, _w) in sorted(info.items(), key=lambda kv: kv[1][0]):
        lines.append("<%04X> <%04X>" % (gid, ord(ch)))
    body = "\n".join(lines)
    return ("""/CIDInit /ProcSet findresource begin
12 dict begin
begincmap
/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
/CMapName /Adobe-Identity-UCS def
/CMapType 2 def
1 begincodespacerange
<0000> <FFFF>
endcodespacerange
%d beginbfchar
%s
endbfchar
endcmap
CMapName currentdict /CMap defineresource pop
end
end""" % (len(lines), body)).encode("ascii")


def _install_font(pdf, info, upem, bbox, ascent, descent, subset_path):
    """在 PDF 里装一个 Type0 / Identity-H 字体，返回 /F1 的引用。"""
    import pikepdf

    font_file = pdf.make_indirect(pikepdf.Stream(pdf, open(subset_path, "rb").read()))
    font_file["/Length1"] = os.path.getsize(subset_path)

    descriptor = pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/FontDescriptor"),
        FontName=pikepdf.Name("/ABCDEF+OCRPDFSub"),
        Flags=4,
        FontBBox=pikepdf.Array(bbox),
        ItalicAngle=0,
        Ascent=ascent,
        Descent=descent,
        CapHeight=int(ascent * 0.7),
        StemV=80,
        FontFile2=font_file,
    ))

    # /W：每个 CID 的真实宽度，缺了它 search_for 的框会和字形对不上
    widths = []
    for ch, (gid, width) in sorted(info.items(), key=lambda kv: kv[1][0]):
        widths.append(gid)
        widths.append([int(round(width * 1000.0 / upem))])
    cid_font = pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/Font"),
        Subtype=pikepdf.Name("/CIDFontType2"),
        BaseFont=pikepdf.Name("/ABCDEF+OCRPDFSub"),
        CIDSystemInfo=pikepdf.Dictionary(
            Registry=pikepdf.String("Adobe"),
            Ordering=pikepdf.String("Identity"),
            Supplement=0),
        FontDescriptor=descriptor,
        CIDToGIDMap=pikepdf.Name("/Identity"),
        DW=1000,
        W=pikepdf.Array(widths),
    ))
    to_unicode = pdf.make_indirect(pikepdf.Stream(pdf, _build_tounicode(info)))
    return pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/Font"),
        Subtype=pikepdf.Name("/Type0"),
        BaseFont=pikepdf.Name("/ABCDEF+OCRPDFSub"),
        Encoding=pikepdf.Name("/Identity-H"),
        DescendantFonts=pikepdf.Array([cid_font]),
        ToUnicode=to_unicode,
    ))


# ---------------------------------------------------------------- 内容流

def _overlay_ops(spanlist, info, upem, ink_height=0.86, ink_descent=-0.12,
                 max_stretch_ratio=3.0, rotation=0):
    """在「显示空间 y 向上」里逐字写隐形文字，返回内容流 bytes。

    bbox 是**墨迹框**，字号必须由墨迹高反解，不能拿框高乘系数猜。

    旋转会翻转字形的垂直墨迹方向：嫁接矩阵 M 的 d 分量为负时（rot=180），
    字形在显示空间里上下颠倒，此时 ink_height / ink_descent 的角色互换。
    不处理这一条，rot=180 的页会整体下沉约一个字高（实测 10.2 pt）。
    """
    dpi = float(spanlist["source"]["dpi"])
    dw = float(spanlist["display"]["width_pt"])
    dh = float(spanlist["display"]["height_pt"])
    _a, _b, _c, d_comp, _e, _f = coords.stamp_matrix(spanlist["media_box"], rotation)
    if d_comp < 0:
        ink_height, ink_descent = -ink_descent, -ink_height
    ink_span = max(ink_height - ink_descent, 0.1)

    ops = ["BT", "3 Tr"]
    for span in spanlist.get("spans") or []:
        text = span.get("text", "")
        chars = [c for c in text if c in info]
        if not chars:
            continue
        x0, y0, x1, y1 = coords.px_to_display_pt(span["bbox_px"], dpi)
        box_h = max(y1 - y0, 1.0)
        font_size = box_h / ink_span
        y_bu = dh - y0 - ink_height * font_size

        natural = sum(info[c][1] for c in chars) / upem * font_size
        target = max(x1 - x0, 1.0)
        stretch = target / natural if natural > 0 else 1.0
        stretch = min(stretch, max_stretch_ratio)

        ops.append("/F1 %.3f Tf" % font_size)
        x = x0
        for ch in chars:
            gid, width = info[ch]
            adv = width / upem * font_size * stretch
            ops.append("1 0 0 1 %.4f %.4f Tm <%04X> Tj" % (x, y_bu, gid))
            x += adv
    ops.append("ET")
    return ("\n".join(ops)).encode("ascii")


def _existing_text_lens(pdf_path):
    """每页已有文字量（去空白后的字符数）。用 pypdf 判断，避免引入 pymupdf。

    注意：pikepdf.Page 没有 extract_text()，必须对**文件路径**用 pypdf 读；
    早期版本在 pikepdf 的 page 上调 extract_text 会静默返回空串，
    结果第二遍把每一页都重新盖了一层（A5 幂等直接失败）。
    """
    from pypdf import PdfReader

    try:
        reader = PdfReader(pdf_path)
        out = []
        for page in reader.pages:
            try:
                text = page.extract_text() or ""
            except Exception:
                text = ""
            out.append(len("".join(text.split())))
        return out
    except Exception:
        return []


# ---------------------------------------------------------------- 主入口

def inject_text_layer(pdf_in, pages, pdf_out, font_path, *,
                      min_text_chars=25, max_stretch_ratio=3.0):
    """契约 §4.1 的参考实现（测试专用）。"""
    import pikepdf

    spanlists = {}
    for item in pages:
        spanlists[int(item["page_index"])] = item

    chars = set()
    for spanlist in spanlists.values():
        for span in spanlist.get("spans") or []:
            chars.update(c for c in span.get("text", "") if not c.isspace())
    if not chars:
        chars = set(" ")

    subset_path = os.path.join(env.OUT_DIR, "_ref_subset.ttf")
    info, upem, bbox, ascent, descent = _subset_font(font_path, chars, subset_path)
    ink_height, ink_descent = _fit_metrics(subset_path, info)

    bytes_in = os.path.getsize(pdf_in)
    warnings = []
    pages_total = 0
    pages_stamped = 0
    pages_skipped = 0

    existing_lens = _existing_text_lens(pdf_in)

    with pikepdf.Pdf.open(pdf_in) as pdf:
        font_ref = _install_font(pdf, info, upem, bbox, ascent, descent, subset_path)
        for index, page in enumerate(pdf.pages):
            pages_total += 1
            spanlist = spanlists.get(index)
            if not spanlist or not spanlist.get("spans"):
                pages_skipped += 1
                warnings.append("page %d: 无 span，跳过" % index)
                continue
            existing = existing_lens[index] if index < len(existing_lens) else 0
            if existing >= min_text_chars:
                pages_skipped += 1
                warnings.append("page %d: 已有文字层，跳过" % index)
                continue

            media_box = [float(v) for v in page.mediabox]
            rotation = int(page.obj.get("/Rotate", 0)) % 360
            dw, dh = coords.display_size(media_box, rotation)

            ops = _overlay_ops(spanlist, info, upem, ink_height, ink_descent,
                               max_stretch_ratio, rotation)
            overlay = pdf.make_stream(ops)
            overlay["/Type"] = pikepdf.Name("/XObject")
            overlay["/Subtype"] = pikepdf.Name("/Form")
            overlay["/BBox"] = pikepdf.Array([0, 0, dw, dh])
            overlay["/Resources"] = pikepdf.Dictionary(
                Font=pikepdf.Dictionary(F1=font_ref))
            overlay = pdf.make_indirect(overlay)

            if "/Resources" not in page.obj.keys():
                page.obj["/Resources"] = pikepdf.Dictionary()
            res = page.obj["/Resources"]
            if "/XObject" not in res.keys():
                res["/XObject"] = pikepdf.Dictionary()
            res["/XObject"]["/OvL"] = overlay

            a, b, c, d, e, f = coords.stamp_matrix(media_box, rotation)
            frag = ("\nq %.6f %.6f %.6f %.6f %.6f %.6f cm /OvL Do Q\n"
                    % (a, b, c, d, e, f)).encode("ascii")

            contents = page.obj.Contents
            parts = list(contents) if isinstance(contents, pikepdf.Array) else [contents]
            raw = b"".join(p.read_bytes() for p in parts)
            page.obj["/Contents"] = pikepdf.Stream(pdf, raw + frag)
            pages_stamped += 1

        pdf.save(pdf_out)

    return {
        "pages_total": pages_total,
        "pages_stamped": pages_stamped,
        "pages_skipped": pages_skipped,
        "bytes_in": bytes_in,
        "bytes_out": os.path.getsize(pdf_out),
        "warnings": warnings,
    }
