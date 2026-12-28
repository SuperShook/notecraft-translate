# -*- coding: utf-8 -*-
"""PDF 目录/书签提取与页码校准。

三级策略（优先用规则，不用 AI）：
  1. PDF 有内置 Outline -> 直接读（最准，出版社通常已加）
  2. 无 Outline 但有目录页 -> OCR 已有文字层，正则提取编号+标题+页码
  3. 两者都失败 -> 返回空，由调用方决定是否走 AI / 手动框选

页码偏移：目录页标注的是印刷页码，书签要跳的是 PDF 物理页。
实测（高等微积分教程）：偏移 12 页，14/14 条 100% 一致。
"""
from __future__ import annotations

import re

__all__ = ["TocNode", "read_outline", "parse_toc_page", "calibrate_offset", "build_tree"]


class TocNode:
    """目录树节点。children 为空表示叶子。"""

    def __init__(self, title, level, page=None, print_page=None, children=None):
        self.title = title
        self.level = level
        self.page = page
        self.print_page = print_page
        self.children = children or []

    def to_dict(self):
        return {
            "title": self.title,
            "level": self.level,
            "page": self.page,
            "print_page": self.print_page,
            "children": [c.to_dict() for c in self.children],
        }

    def count(self):
        return 1 + sum(c.count() for c in self.children)

    def __repr__(self):
        return "TocNode(%r, L%d, page=%s, %d children)" % (
            self.title[:30], self.level, self.page, len(self.children))


# ---------------------------------------------------- 1. 读内置书签

def read_outline(pdf_path):
    """读 PDF 内置 Outline（书签）。返回扁平 [TocNode]，带 level。

    用 pikepdf（BSD/MPL，无 AGPL 问题），不依赖 PyMuPDF。
    """
    import pikepdf

    nodes = []
    try:
        pdf = pikepdf.Pdf.open(pdf_path)
    except Exception:
        return nodes

    def walk(items, depth):
        for item in items:
            try:
                title = str(item.get("/Title", "")).strip()
            except Exception:
                continue
            if not title:
                continue
            page = None
            try:
                dest = item.get("/Dest")
                if dest is None:
                    act = item.get("/A")
                    if act is not None:
                        dest = act.get("/D")
                if dest is not None:
                    try:
                        arr = list(dest)
                        if arr:
                            page = pdf.pages.index(arr[0]) + 1
                    except Exception:
                        page = None
            except Exception:
                page = None
            nodes.append(TocNode(title, min(depth, 6), page=page))
            try:
                kids = item.get("/First")
                if kids is not None:
                    sub = []
                    cur = kids
                    seen = 0
                    while cur is not None and seen < 500:
                        seen += 1
                        sub.append(cur)
                        try:
                            cur = cur.get("/Next")
                        except Exception:
                            break
                    walk(sub, depth + 1)
            except Exception:
                pass

    try:
        root = pdf.Root.get("/Outlines")
        if root is not None:
            top = []
            cur = root.get("/First")
            seen = 0
            while cur is not None and seen < 1000:
                seen += 1
                top.append(cur)
                try:
                    cur = cur.get("/Next")
                except Exception:
                    break
            walk(top, 1)
    except Exception:
        pass
    finally:
        pdf.close()
    return nodes

# ---------------------------------------------------- 2. 解析目录页

_NUM_PATTERNS = [
    re.compile(r"^第\s*([0-9０-９一二三四五六七八九十]+)\s*章"),
    re.compile(r"^(\d+\.\d+(?:\.\d+){0,2})"),
    re.compile(r"^习题\s*(\d+\.\d+)"),
    re.compile(r"^附录\s*([A-Z])"),
]

_NOISE = re.compile(r"^[·.．、，,。\s\-—…]*$")


def _norm_num(text):
    """从 span 文本里抠出编号。"""
    t = text.strip().replace(" ", "")
    for pat in _NUM_PATTERNS:
        m = pat.match(t)
        if m:
            raw = m.group(1)
            if pat is _NUM_PATTERNS[0]:
                cn = "零一二三四五六七八九十"
                if raw in cn:
                    return str(cn.index(raw))
                if raw.isdigit():
                    return raw
                return None
            return raw
    return None




def merge_line_spans(span_list, y_tol_ratio=0.6):
    """把同一行的 span 按 y 坐标合并成一个。

    目录页的 OCR 结果会把「1.1.2」和它的标题切成两个 span（中间有空隙），
    不合并就会解析出重复条目。右侧页码也是独立 span，需要一起并入。

    返回 [{text, bbox_px}]，按阅读顺序（y 优先，x 次之）排序。
    """
    spans = span_list.get("spans", []) if isinstance(span_list, dict) else []
    if not spans:
        return []

    items = []
    for s in spans:
        bx = s.get("bbox_px")
        if not bx or len(bx) < 4:
            continue
        items.append({
            "text": s.get("text", ""),
            "x0": float(bx[0]), "y0": float(bx[1]),
            "x1": float(bx[2]), "y1": float(bx[3]),
        })
    if not items:
        return []

    # 估典型行高
    hs = sorted(it["y1"] - it["y0"] for it in items)
    med_h = hs[len(hs) // 2] if hs else 20.0
    y_tol = med_h * y_tol_ratio

    # 按 y 聚类
    items.sort(key=lambda it: (it["y0"], it["x0"]))
    lines = []
    cur = []
    cur_y = None
    for it in items:
        cy = (it["y0"] + it["y1"]) / 2.0
        if cur_y is None or abs(cy - cur_y) <= y_tol:
            cur.append(it)
            if cur_y is None:
                cur_y = cy
            else:
                cur_y = (cur_y * (len(cur) - 1) + cy) / len(cur)
        else:
            lines.append(cur)
            cur = [it]
            cur_y = cy
    if cur:
        lines.append(cur)

    # 每行内按 x 排序拼文本
    out = []
    for ln in lines:
        ln.sort(key=lambda it: it["x0"])
        text = " ".join(it["text"].strip() for it in ln if it["text"].strip())
        if not text:
            continue
        out.append({
            "text": text,
            "bbox_px": [min(i["x0"] for i in ln), min(i["y0"] for i in ln),
                        max(i["x1"] for i in ln), max(i["y1"] for i in ln)],
            "_parts": ln,
        })
    return out

def parse_toc_page(span_list):
    """从一页目录的 SpanList 里提取条目。

    先按 y 合并同一行的 span（OCR 会把编号和标题切开），
    再从合并行里抠「编号 + 标题 + 右侧印刷页码」。
    返回 [{title, num, level_hint, print_page}]。
    """
    lines = merge_line_spans(span_list)
    if not lines:
        return []

    xs = [ln["bbox_px"][0] for ln in lines]
    sorted_x = sorted(xs)
    page_x_min = sorted_x[int(len(sorted_x) * 0.8)] if len(sorted_x) > 4 else None
    max_x = max(xs) if xs else 0
    right_zone = max_x * 0.75 if max_x else None

    entries = []
    for ln in lines:
        text = ln["text"].strip()
        if not text or _NOISE.match(text):
            continue
        compact = text.replace(" ", "")
        num = _norm_num(compact)
        if num is None:
            continue
        # 右侧页码：该行最末 part 若是纯数字，且 x 偏右
        print_page = None
        parts = ln.get("_parts") or []
        if parts:
            tail = parts[-1]
            tt = tail["text"].strip()
            bx = ln["bbox_px"]
            in_right = ((right_zone is not None and tail["x0"] >= right_zone) or
                       (page_x_min is not None and tail["x0"] >= page_x_min * 0.9))
            if tt.isdigit() and in_right:
                print_page = int(tt)
                compact = compact[: len(compact) - len(tt)]
        # 层级
        if compact.startswith("第") and "章" in compact[:6]:
            level = 1
        elif compact.startswith("习题"):
            level = 2
        elif compact.startswith("附录"):
            level = 1
        else:
            level = min(num.count(".") + 1, 3)
        # 标题：剥掉编号前缀
        m = re.match(r"^(第\s*[0-9０-９一二三四五六七八九十]+\s*章|\d+\.\d+(?:\.\d+){0,2}|习题\s*\d+\.\d+|附录\s*[A-Z])", compact)
        title = compact[m.end():] if m else compact
        # 剥掉章号被 OCR 拆开的前缀（如 "第 1 章 xxx" -> compact 变 "1xxx"）
        title = re.sub(r"^\d+\s*(?=[\u4e00-\u9fff])", "", title)
        title = re.sub(r"^章\s*", "", title)
        title = title.strip(" ·.．、，,、") or compact
        # 章号显示：OCR 常把「第1章」拆成「1」，这里补回可读形式
        if level == 1 and compact.startswith("第") and "章" in compact[:6]:
            display = "第%s章" % num
        elif compact.startswith("习题"):
            display = "习题%s" % num
        elif compact.startswith("附录"):
            display = "附录%s" % num
        else:
            display = num
        full_title = (display + " " + title).strip() if title else display
        entries.append({
            "title": full_title,
            "num": num,
            "level_hint": level,
            "print_page": print_page,
        })
    return entries


# ---------------------------------------------------- 3. 偏移校准

def calibrate_offset(outline_nodes, toc_entries):
    """用目录页印刷页码 与 书签跳转页 对比，算恒定偏移。

    返回 (offset, confidence, matched_count)。
    offset = PDF物理页 - 印刷页码
    """
    if not outline_nodes or not toc_entries:
        return None, 0.0, 0

    by_num = {}
    for n in outline_nodes:
        num = _norm_num(n.title)
        if num and n.page:
            by_num.setdefault(num, n.page)

    offsets = []
    matched = 0
    for e in toc_entries:
        num = e.get("num")
        pp = e.get("print_page")
        if not num or not pp:
            continue
        pg = by_num.get(num)
        if pg is None:
            for k, v in by_num.items():
                if k.startswith(num) or num.startswith(k):
                    pg = v
                    break
        if pg is None:
            continue
        matched += 1
        offsets.append(pg - pp)

    if not offsets:
        return None, 0.0, 0

    from collections import Counter
    c = Counter(offsets)
    offset, cnt = c.most_common(1)[0]
    confidence = cnt / len(offsets)
    # 保护：匹配太少或置信度太低时，不采纳（避免用错误偏移污染 print_page）
    if matched < 5 or confidence < 0.5:
        return None, confidence, matched
    return offset, confidence, matched


# ---------------------------------------------------- 4. 建树

def build_tree(nodes):
    """把扁平带 level 的节点列表转成嵌套树。返回 [TocNode]。"""
    roots = []
    stack = []
    for n in nodes:
        node = TocNode(n.title, n.level, page=n.page, print_page=n.print_page)
        while stack and stack[-1][0] >= node.level:
            stack.pop()
        if stack:
            stack[-1][1].children.append(node)
        else:
            roots.append(node)
        stack.append((node.level, node))
    return roots


def nodes_from_outline(outline_nodes, offset=None):
    """把读到的 Outline 节点补上 print_page（用 offset 反推）。"""
    out = []
    for n in outline_nodes:
        pp = None
        if offset is not None and n.page:
            pp = n.page - offset
        out.append(TocNode(n.title, n.level, page=n.page, print_page=pp))
    return out


def find_toc_pages(spans_by_page, max_scan=20):
    """在前 max_scan 页里找目录页（含「目录」二字的页）。返回页码列表。"""
    pages = []
    for i, sl in enumerate(spans_by_page[:max_scan]):
        if not isinstance(sl, dict):
            continue
        txt = "".join(s.get("text", "") for s in sl.get("spans", [])).replace(" ", "")
        if "目录" in txt:
            pages.append(i)
    return pages


def extract_toc(pdf_path, spans_by_page=None):
    """一站式：返回 (roots, info)。

    roots: [TocNode] 嵌套树
    info: {source, offset, confidence, matched, total}
    """
    outline = read_outline(pdf_path)

    if outline:
        # 清洗垃圾书签（.pdg 文件名、纯页码）并重编层级
        outline = clean_outline(outline)

    if outline:
        offset = None
        conf = 0.0
        matched = 0
        if spans_by_page:
            toc_pages = find_toc_pages(spans_by_page)
            entries = []
            for pi in toc_pages:
                entries.extend(parse_toc_page(spans_by_page[pi]))
            if entries:
                offset, conf, matched = calibrate_offset(outline, entries)
        nodes = nodes_from_outline(outline, offset)
        return build_tree(nodes), {
            "source": "outline",
            "offset": offset,
            "confidence": round(conf, 3),
            "matched": matched,
            "total": len(outline),
        }

    # 无 Outline -> 试目录页解析
    if spans_by_page:
        toc_pages = find_toc_pages(spans_by_page)
        entries = []
        for pi in toc_pages:
            entries.extend(parse_toc_page(spans_by_page[pi]))
        if entries:
            nodes = []
            for e in entries:
                pp = e.get("print_page")
                nodes.append(TocNode(e["title"], e["level_hint"],
                                     page=pp, print_page=pp))
            return build_tree(nodes), {
                "source": "toc_page",
                "offset": None,
                "confidence": 0.0,
                "matched": len([e for e in entries if e.get("print_page")]),
                "total": len(entries),
            }

    return [], {"source": "none", "offset": None, "confidence": 0.0,
                "matched": 0, "total": 0}

# ---------------------------------------------------- 5. 书签清洗

_JUNK_TITLE = re.compile(
    r"^([a-z]{3}\d*\.pdg|!\d+\.pdg|\d+|page[_\-]?\d*)$",
    re.IGNORECASE,
)


def is_junk_title(title):
    """判断书签标题是否垃圾（扫描文件名、纯页码等）。"""
    t = (title or "").strip()
    if not t:
        return True
    if _JUNK_TITLE.match(t):
        return True
    low = t.lower()
    if low.endswith((".pdg", ".pdf", ".png", ".jpg", ".jpeg", ".tif", ".tiff")):
        return True
    return False


def clean_outline(nodes):
    """清洗扁平书签列表。

    1. 删除垃圾标题（.pdg 文件名、纯页码）
    2. 重新编号 level，避免删完出现 L1 -> L3 跳级
    返回清洗后的扁平列表。
    """
    if not nodes:
        return []
    kept = [n for n in nodes if not is_junk_title(n.title)]
    if not kept:
        return []
    out = []
    stack = []
    for n in kept:
        while stack and stack[-1] >= n.level:
            stack.pop()
        new_level = len(stack) + 1
        stack.append(n.level)
        out.append(TocNode(n.title, min(new_level, 6), page=n.page))
    return out


def dedupe_pages(nodes):
    """删除跳转到同一页的冗余书签，只保留第一个。"""
    if not nodes:
        return []
    seen = set()
    out = []
    for n in nodes:
        if n.page is None:
            out.append(n)
            continue
        if n.page in seen:
            continue
        seen.add(n.page)
        out.append(n)
    return out

# ---------------------------------------------------- 6. 缺页检测与漂移校准

def detect_drift(nodes_with_print):
    """检测书签页码漂移（缺页/插页导致）。

    原理：正常时 offset = page - print_page 是常数；
    中途缺 N 页，offset 会阶跃变化 N。逐段找阶跃点即定位缺页。
    返回 [(index, old_offset, new_offset, drift)]。
    """
    points = []
    for i, n in enumerate(nodes_with_print):
        if n.page is None or n.print_page is None:
            continue
        points.append((i, n.print_page, n.page - n.print_page))
    if len(points) < 3:
        return []
    from collections import Counter
    head = points[: max(3, len(points) // 3)]
    base = Counter(p[2] for p in head).most_common(1)[0][0]
    drifts = []
    cur = base
    for idx, pp, off in points:
        if off != cur:
            drifts.append((idx, cur, off, off - cur))
            cur = off
    return drifts


def recalibrate(nodes, drifts):
    """按漂移点逐段重算 page（缺页场景）。"""
    if not drifts:
        return nodes
    steps = sorted(drifts, key=lambda d: d[0])
    out = []
    for i, n in enumerate(nodes):
        off = steps[0][1]
        for st in steps:
            if i >= st[0]:
                off = st[2]
            else:
                break
        new_page = n.print_page + off if n.print_page is not None else n.page
        out.append(TocNode(n.title, n.level, page=new_page, print_page=n.print_page))
    return out


def verify_targets(pdf_path, nodes, sample=8):
    """抽验书签跳转页是否真的是目标章节（靠文字层验证）。

    对每个抽样章节点，在目标页 +/-3 页内找该章标题关键词。
    返回 [{title, expected_page, actual_page, ok, evidence}]。
    """
    import pymupdf as fitz
    try:
        doc = fitz.open(pdf_path)
    except Exception:
        return []
    chapters = [n for n in nodes if n.level == 1 and n.page]
    if not chapters:
        chapters = [n for n in nodes if n.page][:sample]
    if not chapters:
        doc.close()
        return []
    step = max(1, len(chapters) // sample)
    sample_nodes = chapters[::step][:sample]
    results = []
    for n in sample_nodes:
        pi = n.page - 1
        if pi < 0 or pi >= len(doc):
            results.append({
                "title": n.title, "expected_page": n.page,
                "actual_page": None, "ok": False,
                "evidence": "out of range",
            })
            continue
        key = n.title.strip()[:6]
        found_page = None
        for delta in (0, 1, -1, 2, -2, 3, -3):
            pj = pi + delta
            if pj < 0 or pj >= len(doc):
                continue
            try:
                txt = doc[pj].get_text().replace(" ", "")
            except Exception:
                continue
            if key and key.replace(" ", "") in txt:
                found_page = pj + 1
                break
        ok = (found_page == n.page)
        if ok:
            ev = "matched"
        elif found_page:
            ev = "drift %+d" % (found_page - n.page)
        else:
            ev = "not found"
        results.append({
            "title": n.title,
            "expected_page": n.page,
            "actual_page": found_page,
            "ok": ok,
            "evidence": ev,
        })
    doc.close()
    return results