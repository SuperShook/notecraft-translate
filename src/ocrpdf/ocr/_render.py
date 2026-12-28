"""PDF 页渲染（pypdfium2）。位图方向 = 人眼看到的显示方向（已应用 /Rotate）。"""
from __future__ import annotations

import io


def render_page(pdf_path, page_index, dpi):
    """把第 page_index 页渲染成 PNG 字节，并带回 media_box / rotation / 像素尺寸。

    返回的 png 已经是显示方向：pdfium 渲染时应用了页面的 /Rotate，
    rot=90 的 A4 出来就是横向位图，这正是 bbox_px 所在的坐标系。
    """
    import pypdfium2 as pdfium

    scale = float(dpi) / 72.0
    if scale <= 0:
        raise ValueError("dpi 必须为正数")

    document = pdfium.PdfDocument(pdf_path)
    try:
        total = len(document)
        if not (0 <= int(page_index) < total):
            raise IndexError("page_index %r 越界（该 PDF 共 %d 页）" % (page_index, total))
        page = document[int(page_index)]
        # ⚠️ pypdfium2 的 get_mediabox() 返回的是**未归一化的原始框**，
        # 实测有 PDF 报 (0,0,612,792) 而 get_size() 报 (595.0,842.0)、
        # 渲染位图也是 A4 —— 位图尺寸才是真值。
        # 因此 media_box 必须由 get_size() 反推（保持原点语义，宽度取 get_size）。
        raw_mb = [float(v) for v in page.get_mediabox()]
        size = page.get_size()
        # 保留原始原点，但宽高以 get_size() 为准（两者不一致时 get_size 是有效显示尺寸）
        media_box = [raw_mb[0], raw_mb[1],
                     raw_mb[0] + float(size[0]), raw_mb[1] + float(size[1])]
        rotation = int(page.get_rotation()) % 360
        bitmap = page.render(scale=scale, rev_byteorder=False, may_draw_forms=True)
        image = bitmap.to_pil().convert("RGB")
    finally:
        document.close()

    buffer = io.BytesIO()
    image.save(buffer, format="PNG")
    return {
        "png": buffer.getvalue(),
        "media_box": media_box,
        "rotation": rotation,
        "width_px": int(image.size[0]),
        "height_px": int(image.size[1]),
    }
