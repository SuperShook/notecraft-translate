# -*- coding: utf-8 -*-
"""生成 P0 验收素材：扫描 PDF（rot/原点组合）、5 档退化图、每页 span 真值。

素材是「扫描件」：页面上只有一张位图，没有任何文字层。真值 bbox_px 是
**显示方向**位图里的像素框（契约 §2），所以造图时先在显示方向画字拿到 bbox，
再把位图预旋转成 media 方向嵌进 PDF —— 这样 /Rotate 显示出来就是正的。
"""

import io
import json
import os
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "acceptance"))
import env  # noqa: E402  （设置 sys.path / TMP，必须最先）
FIXTURES = HERE
DPI = 200.0
SCALE = DPI / 72.0
FONT = r"C:\Windows\Fonts\simhei.ttf"

PAGE_W_PT = 595.0
PAGE_H_PT = 842.0

# 每页 3 个 span，中英混排，中文 >= 8 字
TEXT_ROWS = [
    ("采购合同编号确认无误HT2026-0187", 0.10, 0.14),
    ("甲方代表签字盖章即日生效", 0.10, 0.34),
    ("Delivery Date 2026-01-15 单据已全部核验完成", 0.10, 0.54),
]

FONT_PX = 42


def _pil():
    from PIL import Image, ImageDraw, ImageFont
    return Image, ImageDraw, ImageFont


def render_display_bitmap(rows=TEXT_ROWS, w_pt=PAGE_W_PT, h_pt=PAGE_H_PT,
                          dpi=DPI, font_px=FONT_PX, bg=(250, 250, 248)):
    """按显示方向画一张「扫描页」位图，返回 (PIL.Image, spans)。"""
    Image, ImageDraw, ImageFont = _pil()
    w_px = int(round(w_pt * dpi / 72.0))
    h_px = int(round(h_pt * dpi / 72.0))
    img = Image.new("RGB", (w_px, h_px), bg)
    draw = ImageDraw.Draw(img)
    font = ImageFont.truetype(FONT, font_px)
    spans = []
    for text, fx, fy in rows:
        x = int(w_px * fx)
        y = int(h_px * fy)
        draw.text((x, y), text, font=font, fill=(18, 18, 22))
        bx0, by0, bx1, by1 = draw.textbbox((x, y), text, font=font)
        spans.append({
            "text": text,
            "bbox_px": [float(bx0), float(by0), float(bx1), float(by1)],
            "conf": 1.0,
        })
    return img, spans


def _media_image(display_img, rotation):
    """显示方向位图 -> media 方向位图（抵消 /Rotate 的顺时针显示旋转）。"""
    rot = int(rotation) % 360
    if rot == 0:
        return display_img
    if rot == 90:
        return display_img.rotate(90, expand=True)
    if rot == 180:
        return display_img.rotate(180, expand=True)
    if rot == 270:
        return display_img.rotate(270, expand=True)
    raise ValueError(rotation)


def build_scan_pdf(path, combos, dpi=DPI, w_pt=PAGE_W_PT, h_pt=PAGE_H_PT,
                   rows=TEXT_ROWS, font_px=FONT_PX):
    """combos: [(rotation, (ox, oy)), ...]，每项一页。返回 truth 列表。"""
    import pikepdf
    from coords import display_size, norm_media_box

    pdf = pikepdf.Pdf.new()
    truth = []
    for page_index, (rotation, (ox, oy)) in enumerate(combos):
        dw, dh = display_size([0, 0, w_pt, h_pt], rotation)
        disp_img, spans = render_display_bitmap(rows=rows, w_pt=dw, h_pt=dh,
                                                dpi=dpi, font_px=font_px)
        media_img = _media_image(disp_img, rotation)

        # 直接写 raw RGB + FlateDecode：PDF 的 /Filter 语义与 PNG 容器无关，
        # 存 PNG 字节再声明 FlateDecode 会让解析器 zlib 报错。
        raw = media_img.tobytes()
        flate = zlib.compress(raw, 6)

        # media 方向的页面尺寸：rot=90/270 时显示宽高互换
        if rotation in (0, 180):
            W, H = dw, dh
        else:
            W, H = dh, dw
        pdf.add_blank_page(page_size=(W, H))
        page = pdf.pages[page_index]
        page["/MediaBox"] = pikepdf.Array([ox, oy, ox + W, oy + H])
        if rotation:
            page["/Rotate"] = int(rotation)

        img_obj = pdf.make_stream(flate)
        img_obj["/Type"] = pikepdf.Name("/XObject")
        img_obj["/Subtype"] = pikepdf.Name("/Image")
        img_obj["/Width"] = media_img.width
        img_obj["/Height"] = media_img.height
        img_obj["/ColorSpace"] = pikepdf.Name("/DeviceRGB")
        img_obj["/BitsPerComponent"] = 8
        img_obj["/Filter"] = pikepdf.Name("/FlateDecode")
        img_obj = pdf.make_indirect(img_obj)

        page["/Resources"] = pikepdf.Dictionary(
            XObject=pikepdf.Dictionary(Im0=img_obj))
        ops = ("q %.4f 0 0 %.4f %.4f %.4f cm /Im0 Do Q"
               % (W, H, ox, oy)).encode()
        page["/Contents"] = pikepdf.Stream(pdf, ops)

        truth.append({
            "schema": "ocrpdf.spans/1",
            "page_index": page_index,
            "source": {"kind": "pdf", "dpi": dpi},
            "media_box": [float(ox), float(oy), float(ox + W), float(oy + H)],
            "rotation": int(rotation),
            "display": {"width_pt": dw, "height_pt": dh},
            "spans": spans,
        })
    pdf.save(path)
    pdf.close()
    return truth


def build_degraded_images(outdir, dpi=DPI):
    """5 档退化图：清晰 / 小字 / 模糊 / JPEG / 歪斜。均为显示方向 200dpi 位图。"""
    Image, ImageDraw, ImageFont = _pil()
    from PIL import ImageFilter

    os.makedirs(outdir, exist_ok=True)
    base, spans = render_display_bitmap()
    made = {}

    p = os.path.join(outdir, "d1_clean.png")
    base.save(p)
    made["d1_clean"] = p

    p = os.path.join(outdir, "d2_small.png")
    small, small_spans = render_display_bitmap(font_px=17)
    small.save(p)
    made["d2_small"] = p

    p = os.path.join(outdir, "d3_blur.png")
    base.filter(ImageFilter.GaussianBlur(2.2)).save(p)
    made["d3_blur"] = p

    p = os.path.join(outdir, "d4_jpeg.jpg")
    base.save(p, format="JPEG", quality=32)
    made["d4_jpeg"] = p

    p = os.path.join(outdir, "d5_skew.png")
    base.rotate(-2.4, resample=Image.BICUBIC, expand=False,
                fillcolor=(250, 250, 248)).save(p)
    made["d5_skew"] = p

    return made, spans


def _ink_bbox(img, threshold=128):
    """位图里墨迹的外接框（灰度阈值）。用于自检真值是否落在字上。"""
    import numpy as np
    arr = np.asarray(img.convert("L"))
    mask = arr < threshold
    if not mask.any():
        return None
    ys, xs = np.nonzero(mask)
    return (float(xs.min()), float(ys.min()), float(xs.max() + 1), float(ys.max() + 1))


def selfcheck(truth_by_file, dpi=DPI):
    """用 PyMuPDF 渲染每一页，验证真值框确实压在墨迹上、且方向正确。"""
    sys.path.insert(0, r"G:\OCRPDF\.deps")
    import numpy as np
    import pymupdf

    problems = []
    for name, truth in truth_by_file.items():
        path = os.path.join(FIXTURES, name)
        doc = pymupdf.open(path)
        for page_truth in truth:
            idx = page_truth["page_index"]
            page = doc[idx]
            pm = page.get_pixmap(dpi=int(dpi))
            arr = np.frombuffer(pm.samples, dtype=np.uint8)
            arr = arr.reshape(pm.height, pm.width, pm.n)[:, :, :3]
            gray = arr.mean(axis=2)
            mask = gray < 128
            if not mask.any():
                problems.append("%s p%d: 页面无墨迹" % (name, idx))
                continue
            ys, xs = np.nonzero(mask)
            ink = (xs.min(), ys.min(), xs.max() + 1, ys.max() + 1)
            span_boxes = [s["bbox_px"] for s in page_truth["spans"]]
            ux0 = min(b[0] for b in span_boxes)
            uy0 = min(b[1] for b in span_boxes)
            ux1 = max(b[2] for b in span_boxes)
            uy1 = max(b[3] for b in span_boxes)
            # 真值并集必须紧贴墨迹外接框（同源绘制，允许 3px 抗锯齿余量）
            err = max(abs(ink[0] - ux0), abs(ink[1] - uy0),
                      abs(ink[2] - ux1), abs(ink[3] - uy1))
            if err > 3:
                problems.append(
                    "%s p%d: 墨迹框 %s vs 真值并集 (%.0f,%.0f,%.0f,%.0f) 差 %.0fpx"
                    % (name, idx, ink, ux0, uy0, ux1, uy1, err))
            # 每页必须仍是「无文字层」的扫描件
            if page.get_text().strip():
                problems.append("%s p%d: 竟有文字层 %r"
                                % (name, idx, page.get_text()[:40]))
        doc.close()
    return problems


def main():
    sys.path.insert(0, HERE)
    os.makedirs(FIXTURES, exist_ok=True)

    scan4_combos = [(0, (0, 0)), (90, (20, 20)), (180, (0, 0)), (270, (0, 0))]
    roto8_combos = [(rot, org) for rot in (0, 90, 180, 270)
                    for org in ((0, 0), (20, 20))]

    truth = {}
    truth["scan4.pdf"] = build_scan_pdf(os.path.join(FIXTURES, "scan4.pdf"),
                                        scan4_combos)
    truth["roto8.pdf"] = build_scan_pdf(os.path.join(FIXTURES, "roto8.pdf"),
                                        roto8_combos)

    degraded, deg_spans = build_degraded_images(
        os.path.join(FIXTURES, "degraded"))
    truth["degraded"] = deg_spans

    with open(os.path.join(FIXTURES, "truth.json"), "w", encoding="utf-8") as fh:
        json.dump(truth, fh, ensure_ascii=False, indent=1)

    problems = selfcheck({k: truth[k] for k in ("scan4.pdf", "roto8.pdf")})
    for name, path in sorted(degraded.items()):
        print("  %-10s %8d bytes" % (name, os.path.getsize(path)))
    for name in ("scan4.pdf", "roto8.pdf"):
        p = os.path.join(FIXTURES, name)
        print("  %-10s %8d bytes  %d pages"
              % (name, os.path.getsize(p), len(truth[name])))
    if problems:
        print("SELFCHECK PROBLEMS:")
        for p in problems:
            print("  -", p)
        return 1
    print("fixtures selfcheck: OK（真值框贴墨迹、页面无文字层、rot 方向正确）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
