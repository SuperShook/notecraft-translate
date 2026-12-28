"""Windows.Media.Ocr 通道（默认引擎）。

两个硬约束来自实测：
- WinRT 的文件 API 读本机 G: 盘会 E_ACCESSDENIED，所以位图字节一律走
  InMemoryRandomAccessStream + DataWriter 喂进去，绝不落盘再打开；
- winrt 的异步 API 需要一个事件循环，这里每次调用开一个新循环（若调用方
  已经在事件循环里，则挪到独立线程，避免 "loop already running"）。

模块顶层不导入 winrt，也不导入 onnxruntime。
"""
from __future__ import annotations

import asyncio
import io
import threading

#: Windows.Media.Ocr.OcrEngine.MaxImageDimension 在本机实测为 10000。
MAX_IMAGE_DIMENSION = 10000

_LANG_CANDIDATES = ("zh-Hans-CN", "zh-Hans", "en-US")


def _run_async(factory):
    try:
        asyncio.get_running_loop()
    except RuntimeError:
        return asyncio.run(factory())

    box = {}

    def _target():
        try:
            box["value"] = asyncio.run(factory())
        except BaseException as exc:  # noqa: BLE001 - 原样抛回调用线程
            box["error"] = exc

    thread = threading.Thread(target=_target, name="ocrpdf-winocr")
    thread.start()
    thread.join()
    if "error" in box:
        raise box["error"]
    return box["value"]


def _pick_engine():
    from winrt.windows.globalization import Language
    from winrt.windows.media.ocr import OcrEngine

    for tag in _LANG_CANDIDATES:
        try:
            engine = OcrEngine.try_create_from_language(Language(tag))
        except Exception:  # noqa: BLE001 - 语言包缺失时换下一个
            engine = None
        if engine is not None:
            return engine
    engine = OcrEngine.try_create_from_user_profile_languages()
    if engine is None:
        raise RuntimeError("Windows.Media.Ocr 没有可用识别语言包，请安装中文(简体)或英文 OCR 语言功能")
    return engine


async def _recognize_async(data):
    from winrt.windows.graphics.imaging import BitmapDecoder
    from winrt.windows.storage.streams import DataWriter, InMemoryRandomAccessStream

    stream = InMemoryRandomAccessStream()
    writer = DataWriter(stream.get_output_stream_at(0))
    writer.write_bytes(data)
    await writer.store_async()
    await writer.flush_async()
    stream.seek(0)

    decoder = await BitmapDecoder.create_async(stream)
    bitmap = await decoder.get_software_bitmap_async()

    engine = _pick_engine()
    result = await engine.recognize_async(bitmap)

    lines = []
    for line in result.lines:
        words = []
        for word in line.words:
            rect = word.bounding_rect
            words.append(
                {
                    "text": str(word.text),
                    "x": float(rect.x),
                    "y": float(rect.y),
                    "w": float(rect.width),
                    "h": float(rect.height),
                    # WinRT 不提供逐词置信度，用 1.0 占位（契约字段必须存在）。
                    "conf": 1.0,
                }
            )
        if words:
            lines.append(words)
    return lines


def _fit(data):
    """超过 MaxImageDimension 时等比缩小，返回 (新字节, 缩放回原像素的倍数)。"""
    try:
        from PIL import Image
    except Exception:  # noqa: BLE001
        return data, 1.0
    try:
        with Image.open(io.BytesIO(data)) as image:
            width, height = image.size
            if max(width, height) <= MAX_IMAGE_DIMENSION:
                return data, 1.0
            factor = MAX_IMAGE_DIMENSION / float(max(width, height))
            resized = image.convert("RGB").resize(
                (max(1, int(width * factor)), max(1, int(height * factor))),
                Image.LANCZOS,
            )
            buffer = io.BytesIO()
            resized.save(buffer, format="PNG")
            return buffer.getvalue(), 1.0 / factor
    except Exception:  # noqa: BLE001 - 解不开就原样交给 WinRT
        return data, 1.0


def recognize(image_bytes):
    """返回「行 -> 词」结构，坐标是入参位图的像素坐标（原点左上，y 向下）。"""
    payload, scale_back = _fit(image_bytes)
    lines = _run_async(lambda: _recognize_async(payload))
    if scale_back != 1.0:
        for words in lines:
            for word in words:
                for key in ("x", "y", "w", "h"):
                    word[key] *= scale_back
    return lines
