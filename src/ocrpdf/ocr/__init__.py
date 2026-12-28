"""ocrpdf.ocr — 识别适配层（契约 §4.2）。

对外只暴露三个函数::

    recognize_image(image_bytes, *, dpi=200.0, engine="winocr") -> dict
    recognize_pdf_page(pdf_path, page_index, *, dpi=200.0, engine="winocr") -> dict
    clean_text(s) -> str

返回值是契约 §2 的 SpanList。引擎按参数惰性导入：import 本模块既不会拉起
winrt，也不会拉起 onnxruntime。
"""
from __future__ import annotations

import io

from ._clean import clean_text
from ._render import render_page
from ._spans import build_span_list, display_size, words_to_spans

__all__ = ["recognize_image", "recognize_pdf_page", "clean_text", "__version__"]
__version__ = "1.0.0"

ENGINES = ("winocr", "rapidocr")


def _check_engine(engine):
    if engine not in ENGINES:
        raise ValueError("engine 必须是 %s 之一，收到 %r" % ("/".join(ENGINES), engine))
    return engine


def _to_bytes(image_bytes):
    if isinstance(image_bytes, bytes):
        data = image_bytes
    elif isinstance(image_bytes, (bytearray, memoryview)):
        data = bytes(image_bytes)
    else:
        raise TypeError("image_bytes 必须是 bytes / bytearray / memoryview")
    if not data:
        raise ValueError("image_bytes 为空")
    return data


def _image_size(data):
    from PIL import Image

    with Image.open(io.BytesIO(data)) as image:
        return int(image.size[0]), int(image.size[1])


def _run_engine(engine, data):
    if engine == "winocr":
        from ._winocr import recognize as win_recognize

        return win_recognize(data)
    from ._rapidocr import recognize as rapid_recognize

    return rapid_recognize(data)


def recognize_image(image_bytes, *, dpi=200.0, engine="winocr"):
    """识别一张位图，返回 SpanList（source.kind='image'）。

    图像的 MediaBox 取 [0, 0, w_pt, h_pt]，其中 pt = px * 72 / dpi。
    """
    _check_engine(engine)
    dpi = float(dpi)
    if dpi <= 0:
        raise ValueError("dpi 必须为正数")
    data = _to_bytes(image_bytes)
    width_px, height_px = _image_size(data)
    lines = _run_engine(engine, data)

    scale = dpi / 72.0
    width_pt = width_px / scale
    height_pt = height_px / scale
    return build_span_list(
        page_index=0,
        kind="image",
        dpi=dpi,
        media_box=[0.0, 0.0, width_pt, height_pt],
        rotation=0,
        display_width=width_pt,
        display_height=height_pt,
        spans=words_to_spans(lines),
    )


def recognize_pdf_page(pdf_path, page_index, *, dpi=200.0, engine="winocr"):
    """渲染该页（尊重 /Rotate）后识别，返回 SpanList（source.kind='pdf'）。"""
    _check_engine(engine)
    dpi = float(dpi)
    if dpi <= 0:
        raise ValueError("dpi 必须为正数")
    page_index = int(page_index)
    if page_index < 0:
        raise ValueError("page_index 不能为负")

    page = render_page(pdf_path, page_index, dpi)
    lines = _run_engine(engine, page["png"])
    width_pt, height_pt = display_size(page["media_box"], page["rotation"])
    return build_span_list(
        page_index=page_index,
        kind="pdf",
        dpi=dpi,
        media_box=page["media_box"],
        rotation=page["rotation"],
        display_width=width_pt,
        display_height=height_pt,
        spans=words_to_spans(lines),
    )
