# -*- coding: utf-8 -*-
"""端到端坐标核对：真值 bbox_px（墨迹）vs 注入字形的实际位置（读回->显示像素）。"""
import sys, json
sys.path.insert(0, r"G:\OCRPDF\tests\acceptance")
import verify, coords, pymupdf

truth = json.load(open(r"G:\OCRPDF\tests\fixtures\truth.json", encoding="utf-8"))
path = r"G:\OCRPDF\tests\out\ref_scan4.pdf"
doc = pymupdf.open(path)

for sl in truth["scan4.pdf"]:
    idx = sl["page_index"]; dpi = sl["source"]["dpi"]
    mb = sl["media_box"]; rot = sl["rotation"]
    page = doc[idx]
    print("=== page %d rot=%d mb=%s display=%s" % (idx, rot, mb, sl["display"]))
    raw = page.get_text("rawdict")
    # 收集每行首字符的 bbox（读回坐标）
    chars = []
    for blk in raw["blocks"]:
        for ln in blk.get("lines", []):
            for sp in ln["spans"]:
                for ch in sp["chars"]:
                    if ch["c"].strip():
                        chars.append((ch["c"], ch["bbox"]))
    # 读回坐标 -> 显示像素
    def reading_to_px(b):
        x0, y0, x1, y1 = b
        # 读回: 未旋转、原点归零、y 向下 -> USER
        ux0 = x0 + mb[0]; ux1 = x1 + mb[0]
        H = mb[3] - mb[1]
        uy1 = H - y0 + mb[1]; uy0 = H - y1 + mb[1]
        d = coords.user_rect_to_display_rect((ux0, uy0, ux1, uy1), mb, rot)
        return coords.display_pt_to_px(d, dpi)
    for order, span in enumerate(sl["spans"]):
        head = verify.first_cjk(span["text"], 2)
        mine = [c for c in chars if c[0] == head[0]]
        # 取第一个匹配首字（页内位置最靠上的）
        if not mine:
            print("  span%d %s: 未找到字形" % (order, head)); continue
        cb = mine[0][1]
        got_px = reading_to_px(cb)
        t = span["bbox_px"]
        print("  span%d %r truth_px=(%.1f,%.1f,%.1f,%.1f)" % (order, head, t[0], t[1], t[2], t[3]))
        print("          glyph_px=(%.1f,%.1f,%.1f,%.1f)  d=(%.1f,%.1f)" % (
            got_px[0], got_px[1], got_px[2], got_px[3], got_px[0]-t[0], got_px[1]-t[1]))
doc.close()
