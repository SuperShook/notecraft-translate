# -*- coding: utf-8 -*-
"""坐标换算：像素 -> 显示空间 -> 用户空间（契约 §3.1 / §3.2）。

本模块是纯函数集合，不做 IO。所有矩阵按契约 §3.2 的表格实现，
overlay 的 XObject 内部坐标 = 显示空间、y 向上，原点在显示左下角。
"""
from __future__ import annotations

__all__ = [
    "px_to_pt",
    "expected_display_size",
    "display_to_user_matrix",
]


def px_to_pt(value_px: float, dpi: float) -> float:
    """契约 §3.1：scale = dpi / 72.0；pt = px / scale。"""
    if dpi <= 0:
        raise ValueError("dpi must be positive, got %r" % (dpi,))
    return value_px * 72.0 / dpi


def expected_display_size(rotation: int, media_box) -> tuple[float, float]:
    """返回该 /Rotate 下应有的显示尺寸 (width_pt, height_pt)。

    rot=0/180 与 MediaBox 同向；rot=90/270 宽高互换。
    """
    w = float(media_box[2]) - float(media_box[0])
    h = float(media_box[3]) - float(media_box[1])
    rot = int(rotation) % 360
    if rot in (0, 180):
        return w, h
    if rot in (90, 270):
        return h, w
    raise ValueError("unsupported /Rotate %r (expected 0/90/180/270)" % (rotation,))


def display_to_user_matrix(rotation: int, media_box) -> tuple[float, float, float, float, float, float]:
    """契约 §3.2 的嫁接矩阵 M = [a b c d e f]。

    映射 (x_bu, y_bu) -> (a*x_bu + c*y_bu + e, b*x_bu + d*y_bu + f)。
    其中 (x_bu, y_bu) 是 overlay 内部坐标（显示空间、y 向上）。
    末尾叠加 MediaBox 原点平移：e += media_box[0]，f += media_box[1]。
    """
    w = float(media_box[2]) - float(media_box[0])
    h = float(media_box[3]) - float(media_box[1])
    rot = int(rotation) % 360

    if rot == 0:
        a, b, c, d, e, f = 1.0, 0.0, 0.0, 1.0, 0.0, 0.0
    elif rot == 90:
        a, b, c, d, e, f = 0.0, 1.0, -1.0, 0.0, w, 0.0
    elif rot == 180:
        a, b, c, d, e, f = -1.0, 0.0, 0.0, -1.0, w, h
    elif rot == 270:
        a, b, c, d, e, f = 0.0, -1.0, 1.0, 0.0, 0.0, h
    else:
        raise ValueError("unsupported /Rotate %r (expected 0/90/180/270)" % (rotation,))

    e += float(media_box[0])
    f += float(media_box[1])
    return a, b, c, d, e, f
