# -*- coding: utf-8 -*-
"""坐标换算 —— 契约 §3 的权威实现（tests 侧唯一实现，两个方向都有）。

三个坐标系，全文只用这三个名字，不再引入别名：

  PX       显示方向位图像素，原点左上，y 向下，由 source.dpi 渲染得到
  DISPLAY  显示空间 pt（应用 /Rotate 之后），原点左上，y 向下
  USER     用户空间（未旋转，/MediaBox 坐标系），原点左下，y 向上

契约 §3.1 给 PX -> DISPLAY，§3.2 给 DISPLAY -> USER（含 MediaBox 原点平移）。
反向函数 USER -> DISPLAY 由 §3.2 的 M 逆变换解析求得，本文件末尾有往返自检。
"""

ROTATIONS = (0, 90, 180, 270)


def norm_media_box(media_box):
    """(x0, y0, W, H)：W/H 是 MediaBox 的宽高，不含原点平移。"""
    x0, y0, x1, y1 = (float(v) for v in media_box)
    return x0, y0, x1 - x0, y1 - y0


def display_size(media_box, rotation):
    """应用 /Rotate 之后的显示尺寸 (width_pt, height_pt)。rot=90/270 宽高互换。"""
    _, _, w, h = norm_media_box(media_box)
    rot = int(rotation) % 360
    if rot not in ROTATIONS:
        raise ValueError("rotation 必须是 0/90/180/270，实际 %r" % (rotation,))
    return (h, w) if rot in (90, 270) else (w, h)


def px_to_display_pt(bbox_px, dpi):
    """PX -> DISPLAY（§3.1）。bbox 为 (x0, y0, x1, y1)，y 向下。"""
    scale = float(dpi) / 72.0
    x0, y0, x1, y1 = (float(v) / scale for v in bbox_px)
    return (x0, y0, x1, y1)


def display_pt_to_px(bbox_pt, dpi):
    """DISPLAY -> PX（§3.1 逆）。"""
    scale = float(dpi) / 72.0
    x0, y0, x1, y1 = (float(v) * scale for v in bbox_pt)
    return (x0, y0, x1, y1)


def _rotation_matrix(rotation, w, h):
    """契约 §3.2 的 M = (a, b, c, d, e, f)，映射 (x_bu, y_bu) -> USER 相对坐标。

    x_bu/y_bu 是 overlay XObject 内部坐标：显示空间、y 向上。
    """
    rot = int(rotation) % 360
    if rot == 0:
        return (1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
    if rot == 90:
        return (0.0, 1.0, -1.0, 0.0, w, 0.0)
    if rot == 180:
        return (-1.0, 0.0, 0.0, -1.0, w, h)
    if rot == 270:
        return (0.0, -1.0, 1.0, 0.0, 0.0, h)
    raise ValueError("rotation 必须是 0/90/180/270，实际 %r" % (rotation,))


def stamp_matrix(media_box, rotation):
    """契约 §3.2 的最终嫁接矩阵：M 之后再叠加 MediaBox 原点平移。"""
    x0, y0, w, h = norm_media_box(media_box)
    a, b, c, d, e, f = _rotation_matrix(rotation, w, h)
    return (a, b, c, d, e + x0, f + y0)


def display_pt_to_user(x_pt, y_pt, media_box, rotation):
    """DISPLAY（y 向下）-> USER（y 向上，含 MediaBox 原点）。契约 §3.2 正向。"""
    x0, y0, w, h = norm_media_box(media_box)
    dw, dh = display_size(media_box, rotation)
    x_bu = float(x_pt)
    y_bu = dh - float(y_pt)
    a, b, c, d, e, f = _rotation_matrix(rotation, w, h)
    return (a * x_bu + c * y_bu + e + x0, b * x_bu + d * y_bu + f + y0)


def user_to_display_pt(x_user, y_user, media_box, rotation):
    """USER（y 向上）-> DISPLAY（y 向下）。§3.2 的解析逆变换。"""
    x0, y0, w, h = norm_media_box(media_box)
    ux = float(x_user) - x0
    uy = float(y_user) - y0
    rot = int(rotation) % 360
    dw, dh = display_size(media_box, rotation)
    if rot == 0:
        x_pt, y_pt = ux, h - uy
    elif rot == 90:
        x_pt, y_pt = uy, ux
    elif rot == 180:
        x_pt, y_pt = w - ux, uy
    elif rot == 270:
        x_pt, y_pt = h - uy, w - ux
    else:
        raise ValueError("rotation 必须是 0/90/180/270，实际 %r" % (rotation,))
    return (x_pt, y_pt)


def display_rect_to_user_rect(rect_pt, media_box, rotation):
    """DISPLAY 矩形 -> USER 矩形。返回 (x0, y0, x1, y1)，y 向上，已归一化为 x0<x1,y0<y1。"""
    x0, y0, x1, y1 = (float(v) for v in rect_pt)
    corners = [
        display_pt_to_user(x0, y0, media_box, rotation),
        display_pt_to_user(x1, y0, media_box, rotation),
        display_pt_to_user(x0, y1, media_box, rotation),
        display_pt_to_user(x1, y1, media_box, rotation),
    ]
    xs = [c[0] for c in corners]
    ys = [c[1] for c in corners]
    return (min(xs), min(ys), max(xs), max(ys))


def user_rect_to_display_rect(rect_user, media_box, rotation):
    """USER 矩形 -> DISPLAY 矩形（y 向下，已归一化）。"""
    x0, y0, x1, y1 = (float(v) for v in rect_user)
    corners = [
        user_to_display_pt(x0, y0, media_box, rotation),
        user_to_display_pt(x1, y0, media_box, rotation),
        user_to_display_pt(x0, y1, media_box, rotation),
        user_to_display_pt(x1, y1, media_box, rotation),
    ]
    xs = [c[0] for c in corners]
    ys = [c[1] for c in corners]
    return (min(xs), min(ys), max(xs), max(ys))


def user_rect_to_reading_rect(rect_user, media_box):
    """USER（y 向上，含原点）-> PyMuPDF/PDFium 的「未旋转、原点归零、y 向下」读回坐标系。

    实测（tests/fixtures/_probe_rot.py）：PyMuPDF 的 Page.search_for 在 rot=0/90/180/270
    下都返回同一组未旋转坐标，且 MediaBox 原点被平移到 0 —— 所以读回比较必须先走这一步。
    """
    x0, y0, w, h = norm_media_box(media_box)
    ux0, uy0, ux1, uy1 = (float(v) for v in rect_user)
    rx0 = ux0 - x0
    rx1 = ux1 - x0
    ry0 = h - (uy1 - y0)
    ry1 = h - (uy0 - y0)
    return (min(rx0, rx1), min(ry0, ry1), max(rx0, rx1), max(ry0, ry1))


def rect_center(rect):
    x0, y0, x1, y1 = rect
    return ((x0 + x1) / 2.0, (y0 + y1) / 2.0)


def center_distance(a, b):
    ax, ay = rect_center(a)
    bx, by = rect_center(b)
    return ((ax - bx) ** 2 + (ay - by) ** 2) ** 0.5


def expected_reading_rect(bbox_px, dpi, media_box, rotation):
    """SpanList.bbox_px -> 读回坐标系里的期望矩形（A4 用这个和 search_for 比）。"""
    disp = px_to_display_pt(bbox_px, dpi)
    user = display_rect_to_user_rect(disp, media_box, rotation)
    return user_rect_to_reading_rect(user, media_box)


def _selftest():
    bad = 0
    for rot in ROTATIONS:
        for mb in ([0, 0, 595, 842], [20, 20, 615, 862]):
            dw, dh = display_size(mb, rot)
            for x in (0.0, dw / 2.0, dw):
                for y in (0.0, dh / 2.0, dh):
                    ux, uy = display_pt_to_user(x, y, mb, rot)
                    bx, by = user_to_display_pt(ux, uy, mb, rot)
                    if abs(bx - x) > 1e-9 or abs(by - y) > 1e-9:
                        bad += 1
                        print("ROUNDTRIP FAIL rot=%s mb=%s (%s,%s)->(%s,%s)->(%s,%s)"
                              % (rot, mb, x, y, ux, uy, bx, by))
    # 显示空间的四个角必须整体落在 USER 空间的四个角上（不重不漏）
    for rot in ROTATIONS:
        for mb in ([0, 0, 200, 400], [20, 20, 215, 415]):
            x0, y0, w, h = norm_media_box(mb)
            dw, dh = display_size(mb, rot)
            got = {display_pt_to_user(x, y, mb, rot)
                   for x in (0.0, dw) for y in (0.0, dh)}
            want = {(x0, y0), (x0 + w, y0), (x0, y0 + h), (x0 + w, y0 + h)}
            if got != want:
                bad += 1
                print("CORNER FAIL rot=%s mb=%s got=%s want=%s" % (rot, mb, got, want))
    # 读回坐标（未旋转、原点归零、y 向下）与 USER 的四角也必须一一对应
    for rot in ROTATIONS:
        mb = [20, 20, 220, 420]
        x0, y0, w, h = norm_media_box(mb)
        dw, dh = display_size(mb, rot)
        got = {user_rect_to_reading_rect((ux, uy, ux, uy), mb)[:2]
               for ux, uy in (display_pt_to_user(x, y, mb, rot)
                              for x in (0.0, dw) for y in (0.0, dh))}
        want = {(0.0, 0.0), (w, 0.0), (0.0, h), (w, h)}
        if got != want:
            bad += 1
            print("READBACK FAIL rot=%s got=%s want=%s" % (rot, got, want))
    print("coords selftest: %s" % ("OK" if bad == 0 else "%d FAILURES" % bad))
    return bad == 0


if __name__ == "__main__":
    import sys
    sys.exit(0 if _selftest() else 1)
