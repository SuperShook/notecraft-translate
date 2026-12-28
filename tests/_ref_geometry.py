
# -*- coding: utf-8 -*-
"""复审用独立参照：给定 SpanList，算出每个 span 首2个CJK字符在 PDF 用户空间应有的位置。
不依赖 src/ 下任何实现，用于交叉验证 inject/verify 的正确性。"""

def disp_size(media_box, rotation):
    W = media_box[2]-media_box[0]; H = media_box[3]-media_box[1]
    return (H, W) if rotation in (90,270) else (W, H)

MAT = {0:(1,0,0,1,0,0), 90:(0,1,-1,0,None,0), 180:(-1,0,0,-1,None,None), 270:(0,-1,1,0,0,None)}

def span_to_user(span, sl):
    """bbox_px(显示位图, y向下) -> 用户空间矩形 (x0,y0,x1,y1) y向上"""
    dpi = sl["source"]["dpi"]; sc = dpi/72.0
    mb = sl["media_box"]; rot = sl["rotation"]
    W = mb[2]-mb[0]; H = mb[3]-mb[1]
    dw, dh = disp_size(mb, rot)
    px0,py0,px1,py1 = span["bbox_px"]
    # px -> display pt, y向下
    dx0, dy0 = px0/sc, py0/sc
    dx1, dy1 = px1/sc, py1/sc
    # 显示空间 y向上
    ux0, uy1 = dx0, dh - dy0      # 上边
    ux1, uy0 = dx1, dh - dy1      # 下边
    m = list(MAT[rot])
    if m[4] is None: m[4] = W
    if m[5] is None: m[5] = H
    a,b,c,d,e,f = m
    e += mb[0]; f += mb[1]
    def ap(x,y): return (a*x + c*y + e, b*x + d*y + f)
    p1 = ap(ux0, uy0); p2 = ap(ux1, uy1)
    xs = sorted([p1[0],p2[0]]); ys = sorted([p1[1],p2[1]])
    return (xs[0], ys[0], xs[1], ys[1])

def expected_first_chars(span, sl, n=2):
    """首 n 个 CJK 字符应落在的矩形（按字符宽度均分估算，用于误差容忍 6pt 校验）"""
    txt = span["text"]
    cjk = [c for c in txt if '\u4e00' <= c <= '\u9fff']
    if len(cjk) < n: return None
    r = span_to_user(span, sl)
    # 简单假设：该 span 内所有字符等宽铺满 bbox
    k = len(txt)
    frac0 = txt.index(cjk[0])/k
    frac1 = (txt.index(cjk[n-1])+1)/k
    x0 = r[0] + (r[2]-r[0])*frac0
    x1 = r[0] + (r[2]-r[0])*frac1
    return (x0, r[1], x1, r[3])

if __name__ == "__main__":
    # 自检：rot=0 与 rot=90 各一组
    sl0 = {"media_box":[0,0,595,842], "rotation":0, "source":{"dpi":200.0},
           "spans":[{"text":"合同编号HT2026","bbox_px":[120,140,700,200]}]}
    print("rot=0  ->", [round(v,1) for v in span_to_user(sl0["spans"][0], sl0)])
    sl90 = {"media_box":[0,0,595,842], "rotation":90, "source":{"dpi":200.0},
            "spans":[{"text":"合同编号HT2026","bbox_px":[120,140,700,200]}]}
    print("rot=90 ->", [round(v,1) for v in span_to_user(sl90["spans"][0], sl90)],
          "disp=", disp_size([0,0,595,842],90))
    sloff = {"media_box":[20,20,615,862], "rotation":0, "source":{"dpi":200.0},
             "spans":[{"text":"合同编号HT2026","bbox_px":[120,140,700,200]}]}
    print("off20  ->", [round(v,1) for v in span_to_user(sloff["spans"][0], sloff)])
