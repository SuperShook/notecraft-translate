# -*- coding: utf-8 -*-
"""运行时字体子集化 + PDF 字体对象构造（契约 §1.3：必须嵌子集）。

隐形文字层永远不会被绘制，所以这里把子集字体里每个 glyph 的轮廓替换成
**一个 1x1 单位的方块**（而不是清空）。这一点是实测逼出来的：

* 清空轮廓（numberOfContours = 0）体积最小（1000 字 ≈ 2.7 KB），但
  **PDFium 会把没有轮廓的字形整个丢掉**，count_chars() 直接返回 0，
  Chrome / Edge / Flutter(pdfrx) 全部读不到字 -> 验收 A1 挂。
* 保留真实轮廓，四个解析器都过，但 1000 字 ≈ 240 KB -> 验收 A3（<=40 KB）挂。
* 换成 1x1 单位方块：轮廓非空（PDFium 认），数据量恒定，1000 字 ≈ 29 KB。

两者都要，所以取第三种。实测四解析器回读与体积见 selftest_extra.py。
"""
from __future__ import annotations

import io
import logging

import pikepdf
from fontTools import subset as _ftsubset
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables import ttProgram
from fontTools.ttLib.tables._g_l_y_f import GlyphCoordinates

log = logging.getLogger(__name__)

__all__ = ["FontSubset", "build_pdf_font"]

# 文本提取只依赖 cmap / hmtx / head / hhea / maxp / loca / glyf / post，其余全丢
_DROP_TABLES = (
    "GSUB", "GPOS", "GDEF", "vhea", "vmtx", "gasp", "meta",
    "FFTM", "DSIG", "hdmx", "VDMX", "LTSH", "PCLT",
)


class FontSubset:
    """一个母字体的运行时子集，按字符给出 CID 与 1/1000 em 宽度。"""

    def __init__(self, font_path: str, chars, *, font_number: int = 0, hollow: bool = True):
        self.font_path = font_path
        self.hollow = hollow  # True = 用 1x1 方块占位轮廓（见模块 docstring）

        tt = TTFont(font_path, fontNumber=font_number, lazy=True)
        try:
            upem = int(tt["head"].unitsPerEm) or 1000
            cmap = tt.getBestCmap() or {}
            hmtx = tt["hmtx"].metrics
            self.ascent1000 = int(round(self._ascent(tt, upem)))
            self.descent1000 = int(round(self._descent(tt, upem)))
            cap = self._cap_height(tt, upem)
            self.cap_height1000 = int(round(cap)) if cap is not None else int(self.ascent1000 * 0.8)

            # 只保留字体里真有的字符，保持首次出现顺序以保证 CID 稳定可复现
            self._chars: list[str] = []
            seen: set[str] = set()
            for ch in chars:
                if ch in seen or ord(ch) not in cmap:
                    continue
                seen.add(ch)
                self._chars.append(ch)

            self._width1000: dict[str, int] = {}
            for ch in self._chars:
                name = cmap[ord(ch)]
                adv = hmtx.get(name, (upem // 2, 0))[0]
                self._width1000[ch] = int(round(adv * 1000.0 / upem))

            unicodes = [ord(c) for c in self._chars]
            self._subset_bytes = self._build_subset(font_path, font_number, unicodes, hollow)
            self._cid_to_gid = self._read_cid_to_gid()
        finally:
            tt.close()

        self._cid: dict[str, int] = {ch: i + 1 for i, ch in enumerate(self._chars)}

    # ---- 度量 -------------------------------------------------------------
    @staticmethod
    def _ascent(tt, upem: int) -> float:
        for src in ("OS/2", "hhea"):
            if src in tt:
                for attr in ("sTypoAscender", "usWinAscent", "ascent"):
                    v = getattr(tt[src], attr, None)
                    if v:
                        return float(v) * 1000.0 / upem
        return 800.0

    @staticmethod
    def _descent(tt, upem: int) -> float:
        for src in ("OS/2", "hhea"):
            if src in tt:
                for attr in ("sTypoDescender", "usWinDescent", "descent"):
                    v = getattr(tt[src], attr, None)
                    if v:
                        return float(v) * 1000.0 / upem
        return -200.0

    @staticmethod
    def _cap_height(tt, upem: int):
        if "OS/2" in tt:
            v = getattr(tt["OS/2"], "sCapHeight", None)
            if v:
                return float(v) * 1000.0 / upem
        return None

    # ---- 子集化 -----------------------------------------------------------
    @staticmethod
    def _build_subset(font_path: str, font_number: int, unicodes, hollow: bool = True) -> bytes:
        tt = TTFont(font_path, fontNumber=font_number, lazy=True)
        try:
            opt = _ftsubset.Options()
            opt.notdef_outline = False
            opt.recalc_bounds = False
            opt.recalc_timestamp = False
            opt.hinting = False
            opt.glyph_names = False
            opt.legacy_kern = False
            opt.drop_tables = tuple(opt.drop_tables) + _DROP_TABLES
            sub = _ftsubset.Subsetter(options=opt)
            sub.populate(unicodes=list(unicodes))
            sub.subset(tt)

            if hollow and "glyf" in tt:
                _shrink_glyphs(tt)

            buf = io.BytesIO()
            tt.save(buf)
            return buf.getvalue()
        finally:
            tt.close()

    def _read_cid_to_gid(self) -> bytes:
        """CID(n) -> 子集字体里的真实 GID，用于 /CIDToGIDMap 流。"""
        tt = TTFont(io.BytesIO(self._subset_bytes), lazy=True)
        try:
            cmap = tt.getBestCmap() or {}
            order = tt.getGlyphOrder()
            gid_of = {name: i for i, name in enumerate(order)}
            out = bytearray(b"\x00\x00")  # CID 0 -> .notdef
            for ch in self._chars:
                name = cmap.get(ord(ch))
                gid = gid_of.get(name, 0) if name else 0
                out += bytes(((gid >> 8) & 0xFF, gid & 0xFF))
            return bytes(out)
        finally:
            tt.close()

    # ---- 查询 -------------------------------------------------------------
    def has(self, ch: str) -> bool:
        return ch in self._cid

    def cid(self, ch: str) -> int:
        return self._cid.get(ch, 0)

    def width1000(self, ch: str) -> int:
        return self._width1000.get(ch, 1000)

    def width_pt(self, ch: str, size_pt: float) -> float:
        return self.width1000(ch) * size_pt / 1000.0

    @property
    def chars(self) -> list[str]:
        return list(self._chars)

    @property
    def subset_bytes(self) -> bytes:
        return self._subset_bytes

    @property
    def cid_to_gid(self) -> bytes:
        return self._cid_to_gid

    def __len__(self) -> int:
        return len(self._chars)


def _shrink_glyphs(tt) -> None:
    """把每个 glyph 的轮廓替换成 1x1 单位方块。

    轮廓必须非空：PDFium 会丢弃 numberOfContours == 0 的字形，
    导致 count_chars() 返回 0，浏览器侧完全读不到文字。
    """
    glyf = tt["glyf"]
    for name in tt.getGlyphOrder():
        try:
            g = glyf[name]
        except KeyError:
            continue
        g.numberOfContours = 1
        g.coordinates = GlyphCoordinates([(0, 0), (1, 0), (1, 1), (0, 1)])
        g.endPtsOfContours = [3]
        g.flags = bytearray([1, 1, 1, 1])
        g.program = ttProgram.Program()
        g.program.fromBytecode(b"")
        g.xMin, g.yMin, g.xMax, g.yMax = 0, 0, 1, 1
    tt["head"].indexToLocFormat = 0


def _to_unicode_cmap(subset: FontSubset) -> bytes:
    lines = [
        "/CIDInit /ProcSet findresource begin",
        "12 dict begin",
        "begincmap",
        "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def",
        "/CMapName /Adobe-Identity-UCS def",
        "/CMapType 2 def",
        "1 begincodespacerange",
        "<0000> <FFFF>",
        "endcodespacerange",
    ]
    pairs = ["<%04X> <%04X>" % (subset.cid(ch), ord(ch)) for ch in subset.chars]
    for i in range(0, len(pairs), 100):
        chunk = pairs[i:i + 100]
        lines.append("%d beginbfchar" % len(chunk))
        lines.extend(chunk)
        lines.append("endbfchar")
    lines += ["endcmap", "CMapName currentdict /CMap defineresource pop", "end", "end"]
    return ("\n".join(lines)).encode("ascii")


def build_pdf_font(pdf: pikepdf.Pdf, subset: FontSubset, *, base_name: str = "OCRPDFText") -> pikepdf.Object:
    """构造 Type0 / Identity-H / CIDFontType2（嵌 FontFile2）字体对象。"""
    if len(subset) == 0:
        raise ValueError("FontSubset is empty; nothing to embed")

    font_file = pdf.make_indirect(pikepdf.Stream(pdf, subset.subset_bytes))
    cid_to_gid = pdf.make_indirect(pikepdf.Stream(pdf, subset.cid_to_gid))

    descriptor = pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/FontDescriptor"),
        FontName=pikepdf.Name("/" + base_name),
        Flags=4,
        FontBBox=pikepdf.Array([-200, -250, 1200, 950]),
        ItalicAngle=0,
        Ascent=subset.ascent1000,
        Descent=subset.descent1000,
        CapHeight=subset.cap_height1000,
        StemV=80,
        MissingWidth=1000,
        FontFile2=font_file,
    ))

    widths = pikepdf.Array([1, pikepdf.Array([subset.width1000(ch) for ch in subset.chars])])

    cid_font = pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/Font"),
        Subtype=pikepdf.Name("/CIDFontType2"),
        BaseFont=pikepdf.Name("/" + base_name),
        CIDSystemInfo=pikepdf.Dictionary(
            Registry=pikepdf.String("Adobe"),
            Ordering=pikepdf.String("Identity"),
            Supplement=0,
        ),
        FontDescriptor=descriptor,
        DW=1000,
        W=widths,
        CIDToGIDMap=cid_to_gid,
    ))

    return pdf.make_indirect(pikepdf.Dictionary(
        Type=pikepdf.Name("/Font"),
        Subtype=pikepdf.Name("/Type0"),
        BaseFont=pikepdf.Name("/" + base_name),
        Encoding=pikepdf.Name("/Identity-H"),
        DescendantFonts=pikepdf.Array([cid_font]),
        ToUnicode=pdf.make_indirect(pikepdf.Stream(pdf, _to_unicode_cmap(subset))),
    ))
