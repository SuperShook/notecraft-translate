# -*- coding: utf-8 -*-
"""ocrpdf.ocr 自测（契约 §4.2 / A7）。

用法::

    python selftest.py            # 五档图 + clean_text + rot=90 页（winocr 通道）
    python selftest.py --rapid    # 单独进程验证 rapidocr 通道（避免与 winrt 同进程）

所有产物落在本目录 _selftest_out/。
"""
from __future__ import annotations

import io
import json
import os
import sys
import time

for _key in ("TMP", "TEMP"):
    os.environ[_key] = r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

from PIL import Image, ImageDraw, ImageFilter, ImageFont

import ocrpdf.ocr as ocr

#: import 完立即快照：证明引擎依赖是惰性的（不能拉起 onnxruntime）。
LAZY_IMPORT = {
    "winrt_in_sys_modules": "winrt" in sys.modules,
    "onnxruntime_in_sys_modules": "onnxruntime" in sys.modules,
}

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "_selftest_out")
FONT_PATH = r"C:\Windows\Fonts\simhei.ttf"

LINE1 = "合同编号 HT2026-0187 甲乙丙"
LINE2 = "Date 2026-01-15 signed both"


# ---------------------------------------------------------------- 造图

def _draw(width, height, font_size, dpi_scale=1.0):
    image = Image.new("RGB", (width, height), "white")
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype(FONT_PATH, int(font_size * dpi_scale))
    draw.text((10 * dpi_scale, 10 * dpi_scale), LINE1, font=font, fill="black")
    draw.text((10 * dpi_scale, 10 * dpi_scale + font_size * 1.5 * dpi_scale), LINE2, font=font, fill="black")
    return image


def make_degraded():
    """五档退化图：清晰 / 小字低清 / 模糊 / JPEG 压缩 / 歪斜。"""
    os.makedirs(OUT, exist_ok=True)
    cases = {}

    cases["1_clean"] = _draw(900, 150, 26)

    small = _draw(900, 150, 26)
    cases["2_small"] = small.resize((300, 50), Image.LANCZOS).resize((900, 150), Image.LANCZOS)

    cases["3_blur"] = _draw(900, 150, 26).filter(ImageFilter.GaussianBlur(1.6))

    jpeg_buffer = io.BytesIO()
    _draw(900, 150, 26).save(jpeg_buffer, format="JPEG", quality=18)
    jpeg_buffer.seek(0)
    cases["4_jpeg"] = Image.open(jpeg_buffer).convert("RGB")

    cases["5_skew"] = _draw(900, 150, 26).rotate(-3.0, resample=Image.BICUBIC, fillcolor="white", expand=True)

    paths = {}
    for name, image in cases.items():
        path = os.path.join(OUT, name + ".png")
        image.save(path)
        paths[name] = path
    return paths


# ---------------------------------------------------------------- 造 rot=90 的 PDF

def make_rot90_pdf():
    """造一页 /Rotate=90：内容在页面空间里是倒着的，显示方向才是正的。

    做法：先在「显示尺寸 842x595 pt」的画布上正着画字，整体逆时针转 90°
    得到 1653x2339 的竖图（正好等于 595x842 pt 的页面比例），再写进页面并
    标 /Rotate 90。这样渲染出来的位图（= 人眼看到的）就是正的。
    """
    from fpdf import FPDF
    import pikepdf

    plain = os.path.join(OUT, "rot90_plain.pdf")
    rotated = os.path.join(OUT, "rot90.pdf")

    display = _draw(2339, 1653, 150)
    portrait = display.rotate(90, expand=True)
    portrait_path = os.path.join(OUT, "rot90_content.png")
    portrait.save(portrait_path)

    pdf = FPDF(unit="pt", format=(595, 842))
    pdf.add_page()
    pdf.image(portrait_path, x=0, y=0, w=595, h=842)
    pdf.output(plain)

    with pikepdf.open(plain) as document:
        document.pages[0]["/Rotate"] = 90
        document.save(rotated)
    return rotated


# ---------------------------------------------------------------- clean_text 用例

CLEAN_CASES = [
    ("合 同 编 号", "合同编号", "CJK 逐字空格必须去掉（契约 A7）"),
    ("PDF 隐形", "PDF 隐形", "CJK 与拉丁之间的空格必须保留"),
    ("合 同 编 号 HT2026", "合同编号 HT2026", "混合：CJK 去空格，CJK↔拉丁留空格"),
    ("HT2026 一 0187", "HT2026-0187", "数字间的「一」→ 连字符"),
    ("2026 一 01 一 15", "2026-01-15", "日期多段连字符归一"),
    ("2026．01．15", "2026-01-15", "全角句点当连字符"),
    ("2026·01·15", "2026-01-15", "间隔号当连字符"),
    ("合同 编号 ： 第一 条", "合同编号：第一条", "CJK 标点两侧空格也要去"),
    ("  合 同 编 号  ", "合同编号", "首尾空白"),
    ("甲乙丙  ABC  def", "甲乙丙 ABC def", "纯拉丁内部空格只折叠不删除"),
    ("第一 条 一 见 如故", "第一条一见如故", "非数字位置的「一」不得被改成连字符"),
    ("", "", "空串"),
    ("合同\u3000编号", "合同编号", "全角空格"),
]


def run_clean_tests():
    rows = []
    passed = 0
    for raw, expected, note in CLEAN_CASES:
        got = ocr.clean_text(raw)
        ok = got == expected
        passed += int(ok)
        rows.append((raw, expected, got, ok, note))
    return rows, passed


# ---------------------------------------------------------------- winocr 五档

def run_winocr_cases(paths):
    rows = []
    for name in sorted(paths):
        with open(paths[name], "rb") as handle:
            data = handle.read()
        t0 = time.perf_counter()
        span_list = ocr.recognize_image(data, dpi=200.0, engine="winocr")
        ms = round((time.perf_counter() - t0) * 1000)
        words = 0
        try:
            from ocrpdf.ocr._winocr import recognize as _raw

            words = sum(len(line) for line in _raw(data))
        except Exception:  # noqa: BLE001
            words = -1
        text = " | ".join(span["text"] for span in span_list["spans"])
        rows.append(
            {
                "case": name,
                "ms": ms,
                "text": text,
                "spans": len(span_list["spans"]),
                "words": words,
                "display": span_list["display"],
            }
        )
    return rows


def make_offset_pdf():
    """造一页 MediaBox 非零原点（[20,20,615,862]）的 PDF，验证 §2 的 media_box 语义。"""
    from fpdf import FPDF
    import pikepdf

    plain = os.path.join(OUT, "offset_plain.pdf")
    shifted = os.path.join(OUT, "offset.pdf")
    pdf = FPDF(unit="pt", format=(595, 842))
    pdf.add_page()
    # 按原图 6:1 的宽高比放置，避免拉伸成不可读的窄条。
    pdf.image(os.path.join(OUT, "1_clean.png"), x=20, y=40, w=555, h=92.5)
    pdf.output(plain)
    with pikepdf.open(plain) as document:
        document.pages[0].MediaBox = [20, 20, 615, 862]
        document.save(shifted)
    return shifted


def run_edge_cases():
    """参数校验与异常路径，必须抛得明确而不是静默返回空。"""
    cases = []

    def expect(name, fn, exc_type):
        try:
            fn()
        except exc_type as exc:
            cases.append({"case": name, "raised": type(exc).__name__, "detail": str(exc)[:120], "ok": True})
            return
        except BaseException as exc:  # noqa: BLE001
            cases.append({"case": name, "raised": type(exc).__name__, "detail": str(exc)[:120], "ok": False})
            return
        cases.append({"case": name, "raised": None, "detail": "没有抛异常", "ok": False})

    expect("未知 engine", lambda: ocr.recognize_image(b"x", engine="tesseract"), ValueError)
    expect("空 image_bytes", lambda: ocr.recognize_image(b""), ValueError)
    expect("image_bytes 类型错", lambda: ocr.recognize_image("not-bytes"), TypeError)
    expect("dpi 为 0", lambda: ocr.recognize_image(b"x", dpi=0), ValueError)
    expect(
        "page_index 越界",
        lambda: ocr.recognize_pdf_page(os.path.join(OUT, "rot90.pdf"), 99),
        IndexError,
    )
    expect(
        "page_index 为负",
        lambda: ocr.recognize_pdf_page(os.path.join(OUT, "rot90.pdf"), -1),
        ValueError,
    )
    expect("clean_text 类型错", lambda: ocr.clean_text(None), TypeError)
    return cases


def check_span_list_shape(span_list, kind, page_index=0):
    """契约 §2 的字段/类型自检。"""
    problems = []
    required = ["schema", "page_index", "source", "media_box", "rotation", "display", "spans"]
    for key in required:
        if key not in span_list:
            problems.append("缺少字段 %s" % key)
    if span_list.get("schema") != "ocrpdf.spans/1":
        problems.append("schema 不是 ocrpdf.spans/1")
    if span_list.get("page_index") != page_index:
        problems.append("page_index 不符")
    if span_list.get("source", {}).get("kind") != kind:
        problems.append("source.kind 不是 %s" % kind)
    if not isinstance(span_list.get("rotation"), int):
        problems.append("rotation 不是 int")
    if len(span_list.get("media_box", [])) != 4:
        problems.append("media_box 长度不是 4")
    display = span_list.get("display", {})
    if set(display) != {"width_pt", "height_pt"}:
        problems.append("display 字段不匹配")
    for span in span_list.get("spans", []):
        if set(span) != {"text", "bbox_px", "conf"}:
            problems.append("span 字段不匹配：%r" % (sorted(span),))
            break
        if len(span["bbox_px"]) != 4:
            problems.append("bbox_px 长度不是 4")
            break
        x0, y0, x1, y1 = span["bbox_px"]
        if not (x0 <= x1 and y0 <= y1):
            problems.append("bbox_px 不是 [x0,y0,x1,y1] 递增序")
            break
    return problems


# ---------------------------------------------------------------- main

def main():
    rapid = "--rapid" in sys.argv
    report = {"mode": "rapidocr" if rapid else "winocr"}

    rows, passed = run_clean_tests()
    report["clean"] = {
        "passed": passed,
        "total": len(CLEAN_CASES),
        "rows": [
            {"in": r[0], "expect": r[1], "got": r[2], "ok": r[3], "note": r[4]} for r in rows
        ],
    }

    paths = make_degraded()
    if rapid:
        engine_rows = []
        for name in sorted(paths):
            with open(paths[name], "rb") as handle:
                data = handle.read()
            t0 = time.perf_counter()
            span_list = ocr.recognize_image(data, dpi=200.0, engine="rapidocr")
            ms = round((time.perf_counter() - t0) * 1000)
            engine_rows.append(
                {
                    "case": name,
                    "ms": ms,
                    "text": " | ".join(s["text"] for s in span_list["spans"]),
                    "spans": len(span_list["spans"]),
                    "problems": check_span_list_shape(span_list, "image"),
                }
            )
        report["engine_rows"] = engine_rows
    else:
        report["engine_rows"] = run_winocr_cases(paths)

    # ---- rot=90 ----
    rot_pdf = make_rot90_pdf()
    span_list = ocr.recognize_pdf_page(rot_pdf, 0, dpi=200.0, engine="rapidocr" if rapid else "winocr")

    media_box = span_list["media_box"]
    width_pt = media_box[2] - media_box[0]
    height_pt = media_box[3] - media_box[1]
    scale = 200.0 / 72.0
    bitmap_w = round(span_list["display"]["width_pt"] * scale)
    bitmap_h = round(span_list["display"]["height_pt"] * scale)

    outside = []
    for span in span_list["spans"]:
        x0, y0, x1, y1 = span["bbox_px"]
        if x0 < -1 or y0 < -1 or x1 > bitmap_w + 1 or y1 > bitmap_h + 1:
            outside.append({"text": span["text"], "bbox_px": span["bbox_px"]})

    report["rot90"] = {
        "pdf": rot_pdf,
        "rotation": span_list["rotation"],
        "media_box": media_box,
        "media_box_w_h": [width_pt, height_pt],
        "display": span_list["display"],
        "display_swapped": abs(span_list["display"]["width_pt"] - height_pt) < 1e-6
        and abs(span_list["display"]["height_pt"] - width_pt) < 1e-6,
        "bitmap_px_expected": [bitmap_w, bitmap_h],
        "spans": len(span_list["spans"]),
        "text": " | ".join(s["text"] for s in span_list["spans"]),
        "out_of_bitmap": outside,
        "shape_problems": check_span_list_shape(span_list, "pdf", 0),
    }

    # ---- MediaBox 非零原点 ----
    offset_pdf = make_offset_pdf()
    offset_list = ocr.recognize_pdf_page(
        offset_pdf, 0, dpi=200.0, engine="rapidocr" if rapid else "winocr"
    )
    report["offset_media_box"] = {
        "media_box": offset_list["media_box"],
        "rotation": offset_list["rotation"],
        "display": offset_list["display"],
        "display_matches_media_extent": abs(
            (offset_list["media_box"][2] - offset_list["media_box"][0])
            - offset_list["display"]["width_pt"]
        )
        < 1e-6
        and abs(
            (offset_list["media_box"][3] - offset_list["media_box"][1])
            - offset_list["display"]["height_pt"]
        )
        < 1e-6,
        "spans": len(offset_list["spans"]),
        "shape_problems": check_span_list_shape(offset_list, "pdf", 0),
    }

    # ---- 每张图都要满足契约 §2 的形状 ----
    for row in report["engine_rows"]:
        path = paths[row["case"]]
        with open(path, "rb") as handle:
            data = handle.read()
        span_list = ocr.recognize_image(
            data, dpi=200.0, engine="rapidocr" if rapid else "winocr"
        )
        row["shape_problems"] = check_span_list_shape(span_list, "image")

    # ---- 参数与异常 ----
    report["edge_cases"] = run_edge_cases()

    report["lazy_import"] = LAZY_IMPORT

    text = json.dumps(report, ensure_ascii=False, indent=1)
    out_path = os.path.join(OUT, "selftest_report_%s.json" % report["mode"])
    with open(out_path, "w", encoding="utf-8") as handle:
        handle.write(text)
    print(text)
    print("\nREPORT WRITTEN:", out_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
