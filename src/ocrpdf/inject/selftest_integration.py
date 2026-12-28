# -*- coding: utf-8 -*-
"""集成检查：多页混合、拉伸比阈值、无硬编码字体、无 pymupdf 依赖。"""
import os, sys, io, json, re
for k in ("TMP","TEMP"): os.environ[k]=r"G:\OCRPDF\.tmp"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
sys.path.insert(0, r"G:\OCRPDF\src")
import pikepdf, pymupdf as fitz
from PIL import Image, ImageDraw, ImageFont
from ocrpdf.inject import inject_text_layer
from ocrpdf.inject._layout import layout_span, clean_span_text
from ocrpdf.inject._font import FontSubset

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "selftest_out")
FONT = r"C:\Windows\Fonts\simhei.ttf"
DPI = 200.0; SC = DPI / 72.0


def blank_scan(path, n, with_text_pages=()):
    fp = fitz.open()
    for i in range(n):
        pg = fp.new_page(width=595, height=842)
        im = Image.new("RGB", (int(595*SC), int(842*SC)), (249, 249, 246))
        buf = io.BytesIO(); im.save(buf, format="JPEG", quality=60); buf.seek(0)
        pg.insert_image(fitz.Rect(0, 0, 595, 842), stream=buf.getvalue())
        if i in with_text_pages:
            pg.insert_text((60, 100), "This page already carries a real text layer for testing",
                           fontsize=11, render_mode=0, fontname="helv")
    fp.save(path); fp.close()


def main():
    os.makedirs(OUT, exist_ok=True)
    ok = True

    print("--- 1) 多页混合：第 1 页已有文字，应跳过 ---")
    src = os.path.join(OUT, "multi_scan.pdf")
    dst = os.path.join(OUT, "multi_layered.pdf")
    blank_scan(src, 3, with_text_pages=(1,))
    pages = []
    for i in range(3):
        pages.append({"schema":"ocrpdf.spans/1","page_index":i,
            "source":{"kind":"pdf","dpi":DPI},
            "media_box":[0.0,0.0,595.0,842.0],"rotation":0,
            "display":{"width_pt":595.0,"height_pt":842.0},
            "spans":[{"text":"第%d页合同编号HT2026" % i,
                      "bbox_px":[60.0, 80.0, 900.0, 140.0],"conf":0.99}]})
    res = inject_text_layer(src, pages, dst, FONT)
    print("   ", json.dumps(res, ensure_ascii=False))
    d = fitz.open(dst)
    for i in range(3):
        print("    page %d text: %r" % (i, d[i].get_text().replace(chr(10)," ")[:60]))
    d.close()
    ok = ok and res["pages_stamped"] == 2 and res["pages_skipped"] == 1

    print()
    print("--- 2) 拉伸比阈值：单字行不应被拉爆 ---")
    sub = FontSubset(FONT, list("合A"))
    wide = {"text":"合","bbox_px":[0.0, 0.0, 600.0*SC, 40.0*SC]}   # 极宽框 + 单字
    pls = layout_span(wide, dpi=DPI, display_h_pt=842.0, subset=sub, max_stretch_ratio=3.0)
    w_nat = sub.width_pt("合", pls[0].size_pt)
    print("    single char in 600pt-wide box: size=%.2f  glyph_advance=%.2f pt" % (
        pls[0].size_pt, w_nat))
    print("    -> 未被拉伸（advance 远小于框宽 600pt）:", w_nat < 100)
    ok = ok and w_nat < 100

    tight = {"text":"合合合","bbox_px":[0.0, 0.0, 60.0*SC, 40.0*SC]}
    pls2 = layout_span(tight, dpi=DPI, display_h_pt=842.0, subset=sub, max_stretch_ratio=3.0)
    # 实际渲染宽度 = 相邻字 x 间距 * (n-1) + 最后一个字被压缩后的 advance
    step = pls2[1].x_bu - pls2[0].x_bu
    span_pt = step * (len(pls2) - 1) + step
    print("    tight box 60pt / 3 chars -> rendered span = %.2f pt (box=60)" % span_pt)
    ok = ok and abs(span_pt - 60.0) < 2.0

    print()
    print("--- 3) CJK 空格清洗 ---")
    for s, want in (("合 同 编 号", "合同编号"),
                    ("Signed by both", "Signed by both"),
                    ("  第一 条  x  ", "第一条 x"),
                    ("中 文 and 英 文", "中文 and 英文")):
        got = clean_span_text(s)
        print("    %-22r -> %-16r %s" % (s, got, "OK" if got == want else "DIFF(want %r)" % want))
        ok = ok and got == want

    print()
    print("--- 4) 产品路径不得出现 pymupdf / 硬编码字体 ---")
    bad = []
    # 只扫产品模块；selftest*/test_*/*_check 都是测试侧脚本，允许用 pymupdf
    def _is_product(name):
        if not name.endswith(".py"):
            return False
        if name.startswith("selftest") or name.startswith("test_") or name.endswith("_check.py"):
            return False
        return True

    for name in sorted(os.listdir(HERE)):
        if not _is_product(name):
            continue
        p = os.path.join(HERE, name)
        txt = open(p, encoding="utf-8").read()
        if re.search(r"^\s*(import|from)\s+(pymupdf|fitz)", txt, re.M):
            bad.append((name, "imports pymupdf/fitz"))
        if "simhei" in txt or "msyh" in txt or "Windows\\Fonts" in txt:
            bad.append((name, "hardcoded font path"))
    for n, why in bad:
        print("    VIOLATION %s: %s" % (n, why))
    if not bad:
        print("    clean: 产品模块无 pymupdf import，无硬编码字体路径")
    ok = ok and not bad

    print()
    print("ALL:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())