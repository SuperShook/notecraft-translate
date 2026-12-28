# -*- coding: utf-8 -*-
"""
ocrpdf_cli.py —— 给扫描版 PDF 加隐形可搜索文字层

用法：
    python ocrpdf_cli.py 输入.pdf                       # 默认：5000字字库，自动生成
    python ocrpdf_cli.py 输入.pdf -o 输出.pdf           # 指定输出
    python ocrpdf_cli.py 输入.pdf --charset 3500        # 换字号档
    python ocrpdf_cli.py 输入.pdf --font "C:/Windows/Fonts/simhei.ttf"
    python ocrpdf_cli.py 输入.pdf --check               # 只检查不生成

产出：原扫描件 + 隐形文字层（视觉不变、可搜索可复制可高亮）
"""
import argparse, os, sys, io, json, time

HERE = os.path.dirname(os.path.abspath(__file__))

# 路径优先级（顺序很重要）：
#   1. src/          —— ocrpdf 包
#   2. .tmp/site     —— 主依赖（pikepdf/fpdf2/pypdf/pypdfium2/PIL/rapidocr/winrt）
#   3. .deps         —— 只有 pymupdf 在这里，且它的 PIL 是坏的（缺 _imaging.pyd），
#                       必须排在最后，否则会被抢在前面导致 ImportError
_SITE = os.path.join(HERE, ".tmp", "site")
_DEPS = os.path.join(HERE, ".deps")
sys.path.insert(0, _DEPS)          # 最后被搜索
sys.path.insert(0, _SITE)          # 优先
sys.path.insert(0, os.path.join(HERE, "src"))
sys.path.insert(0, HERE)
for k in ("TMP", "TEMP"):
    os.environ.setdefault(k, os.path.join(HERE, ".tmp"))

DEFAULT_FONT = r"C:\Windows\Fonts\simhei.ttf"

# 常用汉字分级（按使用频率，非 Unicode 顺序）
# 3500 = 现代汉语常用字（覆盖 99.5%）
# 5000 = 常用字 + 常见生僻字（覆盖 99.8%）



def _gb2312_chars(level1=True, level2=True):
    """按 GB2312 编码顺序取汉字 —— 这才是「常用字」的正确来源。

    注意：绝不能按 Unicode 码位排序取前 N 个！
    码位顺序 = 笔画数顺序（一丁七万丈三上下...），取前 5000 个会丢掉
    会/议/纪/要/产/品 这类真正高频字（实测 33 个常用字覆盖 0/33）。
    GB2312 一级 3755 字按拼音排序，正是现代汉语常用字表。
    """
    out = []
    ranges = []
    if level1:
        ranges.append((0xB0, 0xD8))   # 一级：3755 字，常用
    if level2:
        ranges.append((0xD8, 0xF8))   # 二级：3008 字，次常用
    for hi in range(*(ranges[0] if len(ranges) == 1 else (ranges[0][0], ranges[-1][1]))):
        for lo in range(0xA1, 0xFF):
            try:
                ch = bytes([hi, lo]).decode("gb2312")
                if len(ch) == 1:
                    out.append(ch)
            except Exception:
                pass
    return out


def build_subset_font(font_path, chars, out_path):
    """按【实际用到的字符】生成子集字体。

    这是 Adobe / 所有专业 PDF 工具的做法（实测真实 PDF：
    389 个唯一字符 -> 366 个有轮廓字形 -> 158 KB）。

    绝不预置字库：预置 3755 字要 1MB，而按需只要 36KB（小 29 倍），
    且生僻字永远不会缺（OCR 认出什么就嵌什么）。
    """
    from fontTools.ttLib import TTFont
    from fontTools import subset

    t = TTFont(font_path, fontNumber=0, lazy=True)
    cmap = t.getBestCmap() or {}
    t.close()

    keep = {ord(c) for c in chars if ord(c) in cmap}
    # 补上 ASCII 与常用标点（页码、数字、符号总会用到）
    keep |= {c for c in cmap if 0x20 <= c <= 0x7E}
    keep |= {c for c in cmap if 0x3000 <= c <= 0x303F or 0xFF00 <= c <= 0xFF65}
    keep = sorted(keep)

    opts = subset.Options()
    opts.hinting = False
    opts.drop_tables += ["DSIG"]
    font = subset.load_font(font_path, opts)
    sub = subset.Subsetter(options=opts)
    sub.populate(unicodes=keep)
    sub.subset(font)
    buf = io.BytesIO()
    font.save(buf)
    data = buf.getvalue()
    with open(out_path, "wb") as fh:
        fh.write(data)
    return len(keep), len(data)


# -*- coding: utf-8 -*-
def _detect_fast_pages(pdf_path):
    """找出可走「抽内嵌原图」快路径的页。

    条件全部满足才算扫描件：
      1. 每页恰好 1 张内嵌图像
      2. 该页无文字层
      3. 该页无矢量绘图
      4. /Rotate == 0
    实测：高等微积分教程 348/348 页满足；图文混排/矢量/旋转页自动回退渲染。
    """
    import pymupdf as fitz
    fast = set()
    try:
        doc = fitz.open(pdf_path)
        for i in range(len(doc)):
            page = doc[i]
            if page.rotation != 0:
                continue
            if len(page.get_images(full=True)) != 1:
                continue
            if page.get_text().strip():
                continue
            if page.get_drawings():
                continue
            fast.add(i)
        doc.close()
    except Exception:
        return set()
    return fast


def _ocr_fast_page(pdf_path, page_index, dpi, engine):
    """快路径：直接抽内嵌图像流喂 OCR，跳过渲染。

    坐标基于原图像素，dpi 按「原图宽 / 页面pt宽」反推，
    保证 bbox_px 与 SpanList 契约一致（坐标始终是喂给引擎的位图像素）。
    """
    import io
    import pymupdf as fitz
    from PIL import Image
    from ocrpdf.ocr._spans import words_to_spans, build_span_list

    doc = fitz.open(pdf_path)
    page = doc[page_index]
    xref = page.get_images(full=True)[0][0]
    pix = fitz.Pixmap(doc, xref)
    if pix.n == 1 or pix.n > 4:
        pix = fitz.Pixmap(fitz.csRGB, pix)
    img = Image.frombytes("RGB", (pix.width, pix.height), pix.samples)
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    png = buf.getvalue()
    width_px, height_px = img.width, img.height
    mb = page.mediabox
    media_box = [float(mb[0]), float(mb[1]), float(mb[2]), float(mb[3])]
    page_w = media_box[2] - media_box[0]
    page_h = media_box[3] - media_box[1]
    doc.close()

    dpi_actual = width_px * 72.0 / page_w if page_w > 0 else float(dpi)

    if engine == "rapidocr":
        from ocrpdf.ocr import _rapidocr
        lines = _rapidocr.recognize(png)
    else:
        from ocrpdf.ocr import _winocr
        lines = _winocr.recognize(png)
    spans = words_to_spans(lines)
    return build_span_list(page_index=page_index, kind="pdf", dpi=dpi_actual,
                           media_box=media_box, rotation=0,
                           display_width=page_w, display_height=page_h, spans=spans)

def write_bookmarks(pdf_path, roots):
    """把目录树写回 PDF 书签（Outline）。用 pikepdf 逐节点创建结构。

    返回写入的节点数。直接原地修改 pdf_path。
    """
    import pikepdf

    pdf = pikepdf.Pdf.open(pdf_path, allow_overwriting_input=True)
    count = 0
    try:
        if "/Outlines" in pdf.Root:
            del pdf.Root["/Outlines"]

        outlines = pikepdf.Dictionary(Type=pikepdf.Name("/Outlines"))

        def add_node(node, parent, prev):
            """递归添加节点，返回本层最后一个 item。"""
            nonlocal count
            item = pdf.make_indirect(pikepdf.Dictionary(Title=node.title))
            if node.page and 1 <= node.page <= len(pdf.pages):
                try:
                    dest = pikepdf.Array([
                        pdf.pages[node.page - 1].obj,
                        pikepdf.Name("/XYZ"),
                        None, None, None])
                    item.Dest = dest
                except Exception:
                    pass
            count += 1
            if prev is None:
                parent.First = item
            else:
                prev.Next = item
            item.Parent = parent
            child_prev = None
            for ch in node.children:
                child_prev = add_node(ch, item, child_prev)
            if child_prev is not None:
                item.Last = child_prev
                item.Count = len(node.children)
            return item

        top_prev = None
        for r in roots:
            top_prev = add_node(r, outlines, top_prev)
        if top_prev is not None:
            outlines.Last = top_prev
            outlines.Count = count
        pdf.Root.Outlines = outlines
        pdf.save(pdf_path)
    finally:
        pdf.close()
    return count

def main():
    ap = argparse.ArgumentParser(description="给扫描版 PDF 加隐形可搜索文字层")
    ap.add_argument("input", help="输入 PDF")
    ap.add_argument("-o", "--output", help="输出 PDF（默认 <输入>_searchable.pdf）")
    ap.add_argument("--font", default=DEFAULT_FONT, help="母字体路径")
    ap.add_argument("--dpi", type=float, default=200.0, help="OCR 渲染 DPI")
    ap.add_argument("--engine", default="winocr", choices=["winocr", "rapidocr"],
                    help="OCR 引擎，默认 winocr（Windows 自带，快）")
    ap.add_argument("--check", action="store_true", help="只检查，不生成")
    ap.add_argument("--fast", dest="fast", action="store_true", default=True,
                    help="扫描件走抽图快路径（默认开）")
    ap.add_argument("--no-fast", dest="fast", action="store_false",
                    help="禁用快路径，全部走渲染（保底）")
    ap.add_argument("--toc", action="store_true",
                    help="OCR 后生成目录书签（读 Outline / 解析目录页）")
    ap.add_argument("--no-toc", dest="toc", action="store_false",
                    help="不生成目录书签（默认）")
    ap.set_defaults(toc=False)
    args = ap.parse_args()

    if not os.path.exists(args.input):
        print("错误：找不到输入文件 %s" % args.input); return 2
    if not os.path.exists(args.font):
        print("错误：找不到字体 %s" % args.font); return 2

    out = args.output or os.path.splitext(args.input)[0] + "_searchable.pdf"

    print("=" * 62)
    print("输入: %s (%.2f MB)" % (args.input, os.path.getsize(args.input) / 1048576))
    print("字体: %s" % args.font)
    print("=" * 62)

    # ---- 1) OCR 先跑，拿到实际用字 ----
    import pymupdf as fitz
    from ocrpdf.ocr import recognize_pdf_page

    doc = fitz.open(args.input)
    n_pages = len(doc)
    doc.close()

    # 自动探测快路径：每页一张整图 + 无文字层 + 无矢量 + 无旋转 的扫描件，
    # 可直接抽内嵌图像流，省掉渲染（实测快 23%，OCR 结果零差异）。
    fast_pages = _detect_fast_pages(args.input) if args.fast else set()
    if args.fast:
        print("[0/3] 探测快路径：%d/%d 页可走抽图" % (len(fast_pages), n_pages))

    print("[1/3] 识别 %d 页 ..." % n_pages, end="", flush=True)
    t0 = time.time()
    spanlists = []
    n_fast = 0
    for i in range(n_pages):
        if i in fast_pages:
            sl = _ocr_fast_page(args.input, i, args.dpi, args.engine)
            n_fast += 1
        else:
            sl = recognize_pdf_page(args.input, i, dpi=args.dpi, engine=args.engine)
        spanlists.append(sl)
        print("\r[1/3] 识别 %d/%d 页（%d 段，快路径 %d）..." % (
            i + 1, n_pages, len(sl.get("spans", [])), n_fast), end="", flush=True)
    print("\r[1/3] 识别完成（%.1fs，快路径 %d 页）              "
          % (time.time() - t0, n_fast))

    used = {c for sl in spanlists for sp in sl.get("spans", []) for c in sp.get("text", "")}
    used.discard(" ")
    if not used:
        print("未识别到任何文字，退出"); return 1

    if args.check:
        print()
        print("[检查模式] 识别到 %d 段文字、%d 个不同字符" % (
            sum(len(sl.get("spans", [])) for sl in spanlists), len(used)))
        for i, sl in enumerate(spanlists[:3]):
            txt = " ".join(s.get("text", "") for s in sl.get("spans", []))[:70]
            print("  第%d页: %s" % (i + 1, txt))
        return 0

    # ---- 2) 按实际用字生成子集字体 ----
    cache = os.path.join(HERE, ".tmp", "fonts")
    os.makedirs(cache, exist_ok=True)
    import hashlib
    tag = hashlib.sha1("".join(sorted(used)).encode("utf-8")).hexdigest()[:12]
    sub_font = os.path.join(cache, "ondemand_%s.ttf" % tag)

    print("[2/3] 生成子集字体 ...", end=" ", flush=True)
    t0 = time.time()
    if not os.path.exists(sub_font):
        n_chars, sz = build_subset_font(args.font, used, sub_font)
        print("完成（%d 字符，%.1f KB，%.1fs）" % (
            n_chars, sz / 1024, time.time() - t0))
    else:
        print("复用缓存（%.1f KB）" % (os.path.getsize(sub_font) / 1024))

    # ---- 3) 注入 ----
    print("[3/3] 生成文字层 ...", end=" ", flush=True)
    t0 = time.time()
    from ocrpdf.inject import inject_text_layer
    rep = inject_text_layer(args.input, spanlists, out, sub_font)
    print("完成（%.1fs）" % (time.time() - t0))

    # ---- 验收 ----
    print()
    print("=" * 62)
    print("输出: %s" % out)
    print("大小: %.3f MB -> %.3f MB (+%.0f KB)" % (
        rep["bytes_in"] / 1048576, rep["bytes_out"] / 1048576,
        (rep["bytes_out"] - rep["bytes_in"]) / 1024))
    print("合成: %d 页（跳过 %d 页已有文字）" % (
        rep["pages_stamped"], rep["pages_skipped"]))
    print("用字: %d 个不同字符（按需嵌入，与 Adobe 同策略）" % len(used))
    if rep.get("warnings"):
        for w in rep["warnings"][:5]:
            print("警告:", w)

    print()
    print("验证（四个解析器都读到中文才算成功）:")
    try:
        import pypdfium2 as pdfium
        from pypdf import PdfReader
        from pdfminer.high_level import extract_text as pmx

        def norm(x): return "".join((x or "").split())
        d = fitz.open(out); mu = norm(d[0].get_text()); d.close()
        pdf = pdfium.PdfDocument(out)
        pd = norm(pdf[0].get_textpage().get_text_bounded()); pdf.close()
        pp = norm(PdfReader(out).pages[0].extract_text())
        pm = norm(pmx(out, page_numbers=[0]))
        ok = (mu == pd == pp == pm) and len(mu) > 0
        print("  MuPDF:%d  PDFium:%d  pypdf:%d  pdfminer:%d  %s" % (
            len(mu), len(pd), len(pp), len(pm), "[OK]" if ok else "[不一致]"))
        if not ok:
            print("  MuPDF: %r" % mu[:50])
            print("  PDFium: %r" % pd[:50])
    except Exception as e:
        print("  验证跳过:", str(e)[:80])

    # 搜索自检
    print()
    print("搜索自检:")
    d = fitz.open(out)
    sample = [sp["text"].strip()[:4] for sl in spanlists
              for sp in sl.get("spans", []) if len(sp.get("text", "").strip()) >= 2][:3]
    for kw in sample:
        hit = any(d[i].search_for(kw) for i in range(len(d)))
        print("  搜 %-8s -> %s" % (kw, "命中" if hit else "未命中"))
    d.close()


    # ---- 4) 目录书签（可选）----
    if args.toc:
        print()
        print("[4/4] 生成目录书签 ...")
        try:
            from ocrpdf.toc import extract_toc
            roots, info = extract_toc(out, spanlists)
            total = sum(r.count() for r in roots)
            src_label = {"outline": "内置书签", "toc_page": "目录页解析",
                         "none": "无"}.get(info.get("source"), info.get("source"))
            print("  来源: %s，共 %d 节点（清洗后）" % (src_label, total))
            if info.get("offset") is not None:
                print("  页码偏移: %d 页（置信度 %.0f%%，匹配 %d 条）" % (
                    info["offset"], info.get("confidence", 0) * 100, info.get("matched", 0)))
            if roots:
                n = write_bookmarks(out, roots)
                print("  已写入 %d 个书签，阅读器侧边栏可跳转" % n)
                # 抽几个展示
                print("  预览:")
                for r in roots[:6]:
                    pp = "印刷p%s" % r.print_page if r.print_page is not None else ""
                    print("    %-32s PDF p%-5s %s (%d子)" % (
                        r.title[:30], r.page, pp, len(r.children)))
                # 保存 JSON
                toc_json = os.path.splitext(out)[0] + "_toc.json"
                json.dump({"info": info, "tree": [r.to_dict() for r in roots]},
                          open(toc_json, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
                print("  目录树 JSON: %s" % toc_json)
            else:
                print("  未找到目录信息（可先用 --check 看识别质量）")
        except Exception as e:
            print("  目录生成失败:", str(e)[:100])

    print()
    print("完成。用任何阅读器打开，Ctrl+F 搜索即可。" + ("，侧边栏有目录书签。" if args.toc else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
