#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate EPUB test fixtures for the Notecraft Flutter EPUB reader.

Reproducible generator. Run with:

    C:\\Python315\\python.exe "H:\\DSH workspace\\notecraft\\tools\\make_epub_samples.py"

Writes into "H:\\DSH workspace\\notecraft\\app\\assets\\books\\":

    sample-epub3.epub              valid EPUB 3  (nav.xhtml, nested TOC, image, CSS)
    sample-epub2.epub              valid EPUB 2  (toc.ncx only, nested navPoints)
    sample-epub-mixed.epub         EPUB 3 + NCX compatibility, markup stress test
    sample-epub-broken.epub        malformed: no META-INF/container.xml
    sample-epub-missing-spine.epub malformed: dangling spine idref + missing file

Zip layout contract enforced for every book:
  * "mimetype" is the FIRST entry, ZIP_STORED, content b"application/epub+zip" (no newline)
  * every other entry is ZIP_DEFLATED
  * all XHTML is well-formed XML (the reader parses with an XML parser)
"""

from __future__ import annotations

import os
import random
import struct
import zipfile
import zlib
from xml.sax.saxutils import escape

ROOT = r"H:\DSH workspace\notecraft"
OUT_DIR = os.path.join(ROOT, "app", "assets", "books")

MIMETYPE = b"application/epub+zip"
ZIP_DATE = (2024, 5, 1, 0, 0, 0)  # fixed -> reproducible archives


# ---------------------------------------------------------------------------
# PNG writer (zlib + struct only, no external image libraries)
# ---------------------------------------------------------------------------

def _png_chunk(tag: bytes, payload: bytes) -> bytes:
    return (
        struct.pack(">I", len(payload))
        + tag
        + payload
        + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
    )


def make_png(width, height, top, bottom, sun=None, sea=None):
    """Truecolour (colour type 2) PNG: vertical gradient + optional sun/sea.

    sun = (cx, cy, radius, (r, g, b)); sea = first y row of the water band.
    """
    raw = bytearray()
    for y in range(height):
        raw.append(0)  # filter type 0 (None) for this scanline
        t = y / max(1, height - 1)
        r0 = top[0] + (bottom[0] - top[0]) * t
        g0 = top[1] + (bottom[1] - top[1]) * t
        b0 = top[2] + (bottom[2] - top[2]) * t
        for x in range(width):
            r, g, b = r0, g0, b0
            d = (x * 20) // max(1, width)  # subtle horizontal shading
            r, g, b = r + d, g + d, b + d
            if sea is not None and y >= sea:
                k = 0.55 + 0.15 * (((x // 16) + (y // 8)) % 2)
                r, g, b = r * k, g * k, b * k
            if sun is not None:
                cx, cy, rad, col = sun
                dist = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
                if dist < rad:
                    f = 1.0 - (dist / rad)
                    r = r + (col[0] - r) * f
                    g = g + (col[1] - g) * f
                    b = b + (col[2] - b) * f
            raw += bytes((max(0, min(255, int(r))),
                          max(0, min(255, int(g))),
                          max(0, min(255, int(b)))))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        + _png_chunk(b"IEND", b"")
    )


# ---------------------------------------------------------------------------
# EPUB (zip) writer + verifier
# ---------------------------------------------------------------------------

def write_epub(path, entries):
    """entries: iterable of (arcname, bytes). mimetype is emitted first/stored."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    entries = list(entries)
    for arcname, _ in entries:
        assert arcname != "mimetype", "mimetype is written by write_epub() itself"
    with zipfile.ZipFile(path, "w") as zf:
        zi = zipfile.ZipInfo("mimetype", date_time=ZIP_DATE)
        zi.compress_type = zipfile.ZIP_STORED
        zi.external_attr = 0o644 << 16
        zf.writestr(zi, MIMETYPE)
        for arcname, data in entries:
            if isinstance(data, str):
                data = data.encode("utf-8")
            zi = zipfile.ZipInfo(arcname, date_time=ZIP_DATE)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            zf.writestr(zi, data)


def verify_epub(path):
    """Read the zip back and assert the container contract. Returns a report."""
    report = {"path": path, "size": os.path.getsize(path)}
    with zipfile.ZipFile(path) as zf:
        infos = zf.infolist()
        report["entries"] = [i.filename for i in infos]
        report["count"] = len(infos)
        first = infos[0]
        report["first_name"] = first.filename
        report["first_method"] = first.compress_type
        report["first_data"] = zf.read("mimetype")
        report["methods"] = {i.filename: i.compress_type for i in infos}
        report["deflated_others"] = all(
            i.compress_type == zipfile.ZIP_DEFLATED for i in infos[1:]
        )
        report["testzip"] = zf.testzip()
    with open(path, "rb") as fh:
        report["local_header"] = fh.read(64)

    assert report["first_name"] == "mimetype", "mimetype is not the first entry"
    assert report["first_method"] == zipfile.ZIP_STORED, "mimetype is compressed"
    assert report["first_data"] == MIMETYPE, "mimetype payload is wrong"
    assert report["deflated_others"], "some non-mimetype entry is not deflated"
    assert report["testzip"] is None, "zip CRC check failed"
    hdr = report["local_header"]
    assert hdr[:4] == b"PK\x03\x04", "missing local file header signature"
    assert struct.unpack("<H", hdr[8:10])[0] == 0, "local header method != stored"
    assert hdr[30:38] == b"mimetype", "first local header name != mimetype"
    return report


# ---------------------------------------------------------------------------
# XHTML / OPF / nav / NCX builders
# ---------------------------------------------------------------------------

EPUB3_DOCTYPE = "<!DOCTYPE html>"
EPUB2_DOCTYPE = (
    '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN"'
    ' "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">'
)


def xhtml_page(title, body, css_href=None, epub3=True, lang="zh-CN",
               body_attrs="", extra_head=""):
    ns = ' xmlns="http://www.w3.org/1999/xhtml"'
    if epub3:
        ns += ' xmlns:epub="http://www.idpf.org/2007/ops"'
    lang_attr = ' xml:lang="%s"' % lang + (' lang="%s"' % lang if epub3 else "")
    charset = ('<meta charset="utf-8" />' if epub3 else
               '<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />')
    link = ('<link rel="stylesheet" type="text/css" href="%s" />' % css_href
            if css_href else "")
    head_bits = "\n".join(b for b in (charset, link, extra_head) if b)
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        + (EPUB3_DOCTYPE if epub3 else EPUB2_DOCTYPE) + "\n"
        + "<html" + ns + lang_attr + ">\n"
        + "<head>\n<title>" + escape(title) + "</title>\n"
        + head_bits + "\n</head>\n"
        + "<body" + body_attrs + ">\n" + body + "\n</body>\n</html>\n"
    )


def assemble(rng, sentences, n_paras, lo=2, hi=3):
    """Deterministically build n_paras paragraphs out of a topic sentence pool."""
    stream = []
    out = []
    for _ in range(n_paras):
        need = rng.randint(lo, hi)
        while len(stream) < need:
            block = list(sentences)
            rng.shuffle(block)
            if stream and block and block[0] == stream[-1]:
                block = block[1:] + [block[0]]
            stream.extend(block)
        out.append("".join(stream.pop(0) for _ in range(need)))
    return out


def p_html(texts):
    return "\n".join('<p class="para">%s</p>' % escape(t) for t in texts)


def count_toc(entries):
    """Total TOC entries at every nesting level."""
    total = 0
    for entry in entries:
        total += 1 + count_toc(entry.get("children") or [])
    return total


def nav_xhtml(book_title, entries, lang="zh-CN", css_href=None,
              bodymatter_href="text/chapter01.xhtml"):
    """EPUB 3 navigation document.

    A child list is emitted as a nested <ol> *inside* the parent <li>, which is
    the only shape the EPUB 3 nav spec allows.
    """

    def li(entry, indent):
        pad = "  " * indent
        kids = entry.get("children") or []
        inner = ""
        if kids:
            inner = ("\n" + pad + "  <ol>\n"
                     + "\n".join(li(k, indent + 2) for k in kids)
                     + "\n" + pad + "  </ol>\n" + pad)
        return (
            '%s<li><a href="%s">%s</a>%s</li>'
            % (pad, entry["href"], escape(entry["title"]), inner)
        )

    items = "\n".join(li(e, 1) for e in entries)
    body = (
        '<nav epub:type="toc" id="toc">\n'
        "<h1>目录</h1>\n<ol>\n" + items + "\n</ol>\n</nav>\n"
        '<nav epub:type="landmarks" id="landmarks" hidden="hidden">\n'
        "<h2>书标</h2>\n<ol>\n"
        '<li><a epub:type="toc" href="nav.xhtml">目录</a></li>\n'
        '<li><a epub:type="bodymatter" href="%s">正文</a></li>\n'
        "</ol>\n</nav>" % bodymatter_href
    )
    return xhtml_page(book_title + " —— 目录", body, css_href=css_href,
                      epub3=True, lang=lang)


def ncx_doc(uid, book_title, entries, lang="zh-CN"):
    counter = [0]
    depth = [1]

    def np(entry, level, indent):
        counter[0] += 1
        if level > depth[0]:
            depth[0] = level
        pad = "  " * indent
        kids = entry.get("children") or []
        inner = "".join(np(k, level + 1, indent + 1) for k in kids)
        return (
            "%s<navPoint id=\"navPoint-%d\" playOrder=\"%d\">\n"
            "%s  <navLabel><text>%s</text></navLabel>\n"
            "%s  <content src=\"%s\" />\n"
            "%s</navPoint>\n"
            % (pad, counter[0], counter[0], pad, escape(entry["title"]),
               pad, entry["href"], inner)
        )

    body = "".join(np(e, 1, 1) for e in entries)
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1" '
        'xml:lang="%s">\n'
        "<head>\n"
        '<meta name="dtb:uid" content="%s" />\n'
        '<meta name="dtb:depth" content="%d" />\n'
        '<meta name="dtb:totalPageCount" content="0" />\n'
        '<meta name="dtb:maxPageNumber" content="0" />\n'
        "</head>\n"
        "<docTitle><text>%s</text></docTitle>\n"
        "<navMap>\n%s</navMap>\n"
        "</ncx>\n"
        % (lang, escape(uid), depth[0], escape(book_title), body)
    )


def container_xml(opf_path="OEBPS/content.opf"):
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<container version="1.0" '
        'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n'
        "  <rootfiles>\n"
        '    <rootfile full-path="%s" '
        'media-type="application/oebps-package+xml" />\n'
        "  </rootfiles>\n"
        "</container>\n" % opf_path
    )


def opf_doc(uid, title, creator, lang, manifest, spine, version="3.0",
            toc=None, guide="", meta_extra="", modified=None,
            rendition="", extra_meta_lines=()):
    """Build a package document. manifest/spine are lists of plain dicts."""
    uniq = "book-id" if version == "3.0" else "BookId"
    if version == "3.0":
        head = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
            'unique-identifier="%s" xml:lang="%s">\n' % (uniq, lang)
        )
        meta_attrs = ' xmlns:dc="http://purl.org/dc/elements/1.1/"'
    else:
        head = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<package xmlns="http://www.idpf.org/2007/opf" version="2.0" '
            'unique-identifier="%s">\n' % uniq
        )
        meta_attrs = (' xmlns:dc="http://purl.org/dc/elements/1.1/"'
                      ' xmlns:opf="http://www.idpf.org/2007/opf"')

    meta = ["  <metadata" + meta_attrs + ">"]
    if version == "3.0":
        meta.append('    <dc:identifier id="%s">%s</dc:identifier>' % (uniq, escape(uid)))
    else:
        meta.append('    <dc:identifier id="%s" opf:scheme="UUID">%s</dc:identifier>'
                    % (uniq, escape(uid)))
    meta.append("    <dc:title>%s</dc:title>" % escape(title))
    meta.append("    <dc:creator>%s</dc:creator>" % escape(creator))
    meta.append("    <dc:language>%s</dc:language>" % escape(lang))
    if version == "3.0":
        meta.append("    <dc:date>2024-05-01</dc:date>")
        meta.append('    <meta property="dcterms:modified">%s</meta>'
                    % (modified or "2024-05-01T00:00:00Z"))
    else:
        meta.append('    <dc:date opf:event="publication">2024-05-01</dc:date>')
    meta.extend("    " + line for line in extra_meta_lines)
    if meta_extra:
        meta.append("    " + meta_extra)
    meta.append("  </metadata>")

    man = ["  <manifest>"]
    for item in manifest:
        bits = ['id="%s"' % item["id"], 'href="%s"' % item["href"],
                'media-type="%s"' % item["media"]]
        if item.get("props"):
            bits.append('properties="%s"' % item["props"])
        if item.get("fallback"):
            bits.append('fallback="%s"' % item["fallback"])
        man.append("    <item %s />" % " ".join(bits))
    man.append("  </manifest>")

    spine_bits = ['  <spine']
    if toc:
        spine_bits.append(' toc="%s"' % toc)
    if rendition:
        spine_bits.append(' page-progression-direction="%s"' % rendition)
    spine_bits.append(">")
    spn = ["".join(spine_bits)]
    for ref in spine:
        bits = ['idref="%s"' % ref["idref"]]
        if ref.get("linear") is not None:
            bits.append('linear="%s"' % ref["linear"])
        if ref.get("id"):
            bits.append('id="%s"' % ref["id"])
        spn.append("    <itemref %s />" % " ".join(bits))
    spn.append("  </spine>")

    tail = ["</package>"]
    if guide:
        tail = ["  " + guide, "</package>"]
    return head + "\n".join(meta + man + spn + tail) + "\n"


def css_doc():
    return """/* 中文正文排版基础样式 */
html {
  font-size: 100%;
}

body {
  font-family: "Songti SC", "Source Han Serif SC", "Noto Serif CJK SC", serif;
  line-height: 1.75;
  margin: 1.6em 1.4em 2.4em 1.4em;
  text-align: justify;
}

h1, h2, h3, h4 {
  font-family: "Heiti SC", "Source Han Sans SC", sans-serif;
  line-height: 1.35;
  margin: 1.4em 0 0.6em 0;
  page-break-after: avoid;
}

h1 { font-size: 1.6em; }
h2 { font-size: 1.3em; }
h3 { font-size: 1.12em; }
h4 { font-size: 1em; font-weight: 600; }

p.para {
  margin: 0 0 0.85em 0;
  text-indent: 2em;
}

p.noindent, p.lead {
  text-indent: 0;
}

blockquote {
  margin: 1em 1.6em;
  padding-left: 0.9em;
  border-left: 3px solid #bbb;
  font-style: italic;
}

pre {
  font-family: Consolas, "Courier New", monospace;
  font-size: 0.86em;
  background: #f4f4f4;
  padding: 0.8em;
  white-space: pre-wrap;
  word-wrap: break-word;
}

table {
  border-collapse: collapse;
  margin: 1em 0;
  font-size: 0.94em;
}

th, td {
  border: 1px solid #999;
  padding: 0.35em 0.7em;
  text-align: left;
}

hr {
  border: 0;
  border-top: 1px solid #bbb;
  margin: 1.6em 0;
}

img {
  max-width: 100%;
  height: auto;
}

.figure {
  text-align: center;
  margin: 1.2em 0;
}

cite {
  font-style: normal;
}
"""


# ---------------------------------------------------------------------------
# Book 1 -- EPUB 3, lighthouses
# ---------------------------------------------------------------------------

TITLE1 = "灯塔纪事：从油灯到自动化的两百年"
CREATOR1 = "沈砚舟"
UID1 = "urn:uuid:8f1c3d8e-6a44-4c2f-9b71-2a5e0d7c1b31"
LANG1 = "zh-CN"

SENT1 = (
    "灯塔最初只是悬崖上一堆被风照亮的松明，守夜的人整夜不敢合眼。",
    "在航海图上，灯塔的位置往往比一座小城更早被标定，因为船只靠它认路。",
    "早期的灯器使用鲸油和菜籽油，火焰在风里摇摆，射程常常不足十海里。",
    "菲涅尔透镜的出现改变了这一切，它把四散的光线收拢成一束足以穿透海雾的细带。",
    "制造透镜的玻璃要经过反复退火，任何一道细微的气泡都会在灯下暴露无遗。",
    "守塔人的工作并不浪漫，他的日常由擦镜片、剪灯芯和记录天气组成。",
    "每天日落之前，值班的人必须爬上旋梯，把灯器点亮，再核对发条钟的转速。",
    "灯塔的闪光节律被写进航路指南，每一种节奏都对应着一段特定的海岸线。",
    "如果灯器熄灭超过一刻钟，附近的船只会立刻用无线电询问，语气通常相当严厉。",
    "雾号在能见度不足一海里时开始工作，低沉的声响可以沿着水面传出很远。",
    "海雾中的声音会发生折射，有时听上去近在咫尺，其实还在数海里之外。",
    "塔身的涂料不是随便挑的，深色的条纹让它在白色的浪沫中更容易被辨认。",
    "花岗岩砌筑的塔身要能抵挡台风，石块之间几乎插不进一片薄刃。",
    "建造灯塔的人常常要在退潮的几小时里抢着浇灌基座，下一轮潮水不会等人。",
    "礁石上的灯塔最难维护，补给船一年只有屈指可数的几次机会靠近。",
    "补给船上装着淡水、面粉、煤油和信件，也带回守塔人写了大半年的家书。",
    "有些灯塔建在远离航线的孤岛上，只为了给误入浅滩的船一个提醒。",
    "灯船是灯塔的临时替代品，它漂在指定位置，锚链比人的手臂还要粗。",
    "灯船的摇晃让许多新来的水手整夜反胃，而老船员照样在灯下读报纸。",
    "随着电气化推进，碳弧灯和后来的白炽灯取代了明火，亮度提高了许多倍。",
    "发电机的轰鸣成了新的背景音，守塔人开始学习维护蓄电池和柴油机。",
    "无线电指向标让船只不必等到看见灯光，就能在几十海里外确认自己的方位。",
    "自动化改造之后，许多灯塔不再需要常驻人员，钥匙交给了巡检队。",
    "巡检队每季度乘船或直升机上岛一次，检查灯器、太阳能板和护栏。",
    "太阳能板的普及让一些偏远的灯塔彻底摆脱了燃料补给的束缚。",
    "旧灯器被送进博物馆，玻璃上的划痕记录着无数个被风吹过的夜晚。",
    "灯塔的档案里保存着每一次故障和每一次修理，字迹从钢笔变成了圆珠笔。",
    "有些记录只有一行，写着某年某月某日，风大，灯正常。",
    "海图上的灯标缩写看起来像某种暗语，只有受过训练的人才能一眼读懂。",
    "每一座灯塔都有一个编号，编号之下是坐标、灯高、射程和闪光周期。",
    "灯高指的是灯器高出平均大潮水面的距离，它与塔高并不是一回事。",
    "射程既取决于灯的亮度，也取决于观测者所在的高度，天气是第三个变量。",
    "在晴朗的夜里，站在桅顶的水手往往比甲板上的人先看到那一线灯光。",
    "看见灯塔的那一刻，船上的人会不约而同地松一口气。",
    "灯塔的意义不只在光学，它同时是一种确认：你还在正确的航路上。",
    "沿岸的渔民熟悉每一座灯塔的脾气，他们凭灯光就能说出自己到了哪一段海岸。",
    "有些灯塔的守护者一家三代都住在岛上，孩子在礁石间学会了走路。",
    "岛上的学校往往只有一间教室，老师由灯塔管理站派人兼任。",
    "冬天的补给最困难，风浪连续十几天不肯退让，罐头成了主要的口粮。",
    "为了抵御潮湿，岛上的屋子把墙砌得很厚，窗户开得很小。",
    "灯塔的旋梯大多是螺旋形的，搬动一桶煤油需要两个人配合。",
    "塔顶的平台装有护栏，风大的时候人必须贴着墙壁挪动脚步。",
    "老式灯器的转动依靠重锤下落，每隔几小时就要重新上弦一次。",
    "上弦的绳索如果受潮，转速就会变慢，闪光周期随之出现偏差。",
    "正因如此，守塔人把钟表看得极重，几乎每小时都要对一次时间。",
    "后来电动机接手了这项工作，时间误差缩小到可以忽略的程度。",
    "雷达应答器的出现让灯塔在电子设备上也有了名字，它会在屏幕上留下一个亮点。",
    "全球定位系统普及之后，仍然有人坚持目视确认灯塔，理由是习惯与安心。",
    "航标管理部门每年发布通告，说明哪些灯标临时改变或暂时熄灭。",
    "通告用最简短的句子写成，因为每多一个字，就可能多一分误读。",
    "灯塔的涂装每隔几年要重新做过，盐雾会一点一点吃掉旧的漆面。",
    "维修时搭起的脚手架在风里摇晃，工人们把安全绳系在塔身的铁环上。",
    "有些铁环是几十年前的前辈留下的，锈迹被磨得很亮。",
    "关于灯塔的传说很多，最流行的版本总与一场风暴和一艘沉船有关。",
    "档案里的真实故事往往更平淡：一次误报，一次停电，一次迟到的补给。",
    "平淡并不意味着不重要，正是这些琐碎的日常撑起了航线的安全。",
    "当自动化指示灯在夜色中一圈一圈转动时，很少有人会想到它的维护者。",
    "但海图上那一行小小的灯标说明，始终替他们记着这件事。",
    "今天仍有一些灯塔被改造成民宿和博物馆，访客可以沿着螺旋梯登上塔顶。",
    "站在塔顶向外望，海面辽阔，灯光之外的地方依旧漆黑。",
    "那座最早的木质灯塔在一场台风中倒塌，只剩下基座的一圈石痕。",
    "重建时人们把基座加高了两米，并在外侧加筑了防波堤。",
    "之后的几十年里，它经历过两次改装、一次火灾和无数次小修。",
    "火灾那晚，守塔人抱着灯器的铜制部件跑下旋梯，衣服上全是烟味。",
    "灯器被送往大陆修复，用了将近一年时间才重新装回塔顶。",
    "在那一年里，替代的临时灯器一直亮着，射程只有原来的一半。",
    "附近的船长们自发缩短了夜航时间，没有人为此抱怨。",
    "修复后的灯器在第一次点亮的晚上，引来了不少专程赶来的老船员。",
    "他们站在码头上，看着那束熟悉的光扫过水面，谁也没有说话。",
    "灯塔与城市之间隔着一段长长的海堤，堤上几乎没有人行道。",
    "堤坝尽头立着一块界碑，碑上刻着灯塔的编号与建成年份。",
    "编号之下还有一行小字，说明此处禁止停泊与捕捞。",
    "冬季的东北风会把浪花直接推上堤面，界碑上结满白色的盐霜。",
    "春天的第一批渔船通常在三月出海，那时雾还没有散尽。",
    "渔船经过灯塔时会拉响汽笛，算是向岸上的人打一声招呼。",
    "岸上的回应往往是一声更长更低的雾号，然后海面重新安静下来。",
    "安静之后，只剩下灯器转动时极轻微的摩擦声。",
    "那声音在夜里传不远，却足以让守塔的人确信一切照常。",
    "档案管理员把这种记录称作正常的沉默，并在页边画上一个小小的勾。",
    "多年以后，这些勾连成一道看不见的线，标出了一座灯塔的一生。",
)

CH1 = [
    ("第一章　崖上的第一堆火", "sec-fire", 9, "chapter01.xhtml", None),
    ("第二章　油灯与鲸脂的年代", "sec-oil", 8, "chapter02.xhtml", None),
    ("第三章　菲涅尔透镜带来的转折", "sec-lens", 7, "chapter03.xhtml",
     [("玻璃的工艺", "sec-glass"), ("光束的形状", "sec-beam")]),
    ("第四章　守塔人的一天", "sec-day", 10, "chapter04.xhtml", None),
    ("第五章　雾、潮汐与补给船", "sec-fog", 9, "chapter05.xhtml", None),
    ("第六章　电气化与自动化的两度提速", "sec-elec", 7, "chapter06.xhtml",
     [("碳弧灯与白炽灯", "sec-arc"), ("发电机进塔", "sec-gen"),
      ("无线电指向标", "sec-radio")]),
    ("第七章　编号、灯高与射程", "sec-mark", 8, "chapter07.xhtml", None),
    ("第八章　孤岛上的家庭", "sec-family", 9, "chapter08.xhtml", None),
    ("第九章　熄灯与重建", "sec-fire2", 8, "chapter09.xhtml", None),
    ("第十章　沉默的记录", "sec-record", 7, "chapter10.xhtml", None),
]

TITLE2 = "茶山四季：一片叶子的栽培与焙制"
CREATOR2 = "陆清嘉"
UID2 = "urn:uuid:2c7b90a1-53de-4110-8f62-9d0e4b77a058"
LANG2 = "zh-CN"

SENT2 = (
    "茶树的根系比树冠更值得关注，它决定了这株植物能在山坡上站多久。",
    "种茶的人常说，好茶一半靠种，一半靠火，剩下的一半靠天气。",
    "春分前后的第一轮采摘最讲究时机，芽头再老一天，滋味就换了模样。",
    "采茶人的竹篓必须透气，闷在篓里的鲜叶会在半小时内发热变红。",
    "明前与雨前之间隔着半个月，价格与风味却常常隔着整整一个档位。",
    "采摘的手法有三种，掐采、折采与提手采，老手只认最后一种。",
    "提手采要求拇指与食指夹住芽叶，向上一提，断面整齐，不留指甲印。",
    "鲜叶下山之后要尽快摊青，摊得太厚，叶温升高，香气就跑掉了。",
    "摊青的厚度通常不超过三厘米，每隔一小时要轻轻翻动一次。",
    "杀青是决定品质的一道关口，锅温过高会焦边，过低则留下青气。",
    "有经验的师傅用手背试探锅温，离锅底二十厘米便能判断大概。",
    "揉捻的力度要由轻到重，先让叶片柔软，再把茶汁压到表面。",
    "夏天的修剪关系到秋茶的长势，剪得太重，来年的春芽会推迟。",
    "遮阴可以改变鲜叶里的氨基酸含量，遮阴网通常在采摘前十几天搭起。",
    "茶园里的土壤偏好酸性，最适宜的酸碱度在四点半到六之间。",
    "红壤与黄壤都适合种茶，关键在于排水，积水一夜足以烂根。",
    "坡地茶园的行距与株距要留得合适，太密通风差，容易生病。",
    "秋末的施肥以有机肥为主，沟施之后覆土，减少养分流失。",
    "铺草覆盖既能保墒又能压草，是许多老茶区沿用至今的办法。",
    "冬天最怕的是霜冻，冻伤的芽头要到第二年春天才能看出后果。",
    "防冻的办法有熏烟、覆盖与灌水，用得最多的是在风口立起挡风障。",
    "茶树休眠期并不闲着，根系仍在缓慢吸收土壤里的养分。",
    "发酵的程度靠颜色和气味判断，叶缘转红的速度就是最直接的信号。",
    "焙火讲究分次升温，一次焙足容易外焦内生，香气浮而短。",
    "焙笼里的茶叶要摊得均匀，翻焙的间隔随温度的变化而调整。",
    "揉捻之后的茶叶要解块，结团的茶坯在烘焙时会受热不均。",
    "仓储的环境要避光、避潮、避异味，竹篓与陶罐各有各的拥趸。",
    "陈化并不是放任不管，每隔一段时间要开仓检查含水量与香气。",
    "茶叶的含水量在出厂前一般控制在百分之六以内，这是多年经验的结论。",
    "审评时取三克茶、一百五十毫升沸水，闷泡五分钟再逐项打分。",
    "汤色、香气、滋味、叶底，四项各有权重，谁也不该被单独放大。",
    "同一片茶园在不同年份的表现并不相同，这就是所谓的山头差异。",
    "海拔升高会带来昼夜温差的加大，芽叶生长变慢，内含物质更集中。",
    "云雾多的山地光照柔和，漫射光有利于氨基酸的积累。",
    "朝向也很重要，坐北朝南的坡面在春季回暖更快，发芽更早。",
    "采茶季节的用工最紧张，采茶工的双手几乎整天不离开茶丛。",
    "一斤干茶往往需要四到五斤鲜叶，芽头茶的比例还要更高。",
    "制茶车间的湿度要控制，太干会让叶片失水过快，太湿则不易成形。",
    "有的茶区至今保留着手工炒制的传统，锅边常年被磨得发亮。",
    "机器的介入提高了效率，也把师傅的手感换成了可以复现的参数。",
    "风味是一种折中，效率与个性之间很少有完美的平衡点。",
    "茶园里的病虫害防治以预防为主，冬季清园是最基础的一步。",
    "修剪下来的枝叶可以还田，也可以堆制成有机肥再回到茶园。",
    "在陡坡上作业要靠双脚的落点，雨天几乎没有人愿意上山。",
    "采茶人随身带着水壶和草帽，午饭常常就是几个饭团。",
    "一片鲜叶从枝头到茶杯，中间要经过十几道手工与机械的工序。",
    "每一道工序都可以凑合，但凑合的结果最终会在汤水里显形。",
    "评茶的人习惯先看干茶的外形，条索是否紧结，色泽是否匀整。",
    "开汤之后的第一次闻香最接近茶的本味，之后香气会逐渐变化。",
    "回甘与生津是许多茶客最在意的两项，它们的成因至今仍在讨论。",
    "存茶的人喜欢把不同年份放在一起对比，时间是最诚实的变量。",
    "有些茶越放越醇，有些茶却在两年之内就走完了最好的一段。",
    "仓储的第一原则是稳定，频繁搬动带来的扰动往往弊大于利。",
    "茶山的春季来得早，山脚下的桃花开过之后，芽头就开始萌动。",
    "采茶的时节里，整座山几乎被竹篓碰撞的声音填满。",
    "傍晚的鲜叶要连夜加工，隔夜之后的香气会明显下沉。",
    "制茶人常常整宿不睡，第一锅的成败决定了一整天的节奏。",
    "天快亮的时候，第一批干茶出炉，香气在车间里久久不散。",
    "把干茶摊开降温的过程叫摊凉，这一步同样不能省。",
    "包装之前还要复火提香，温度比初焙低，时间更短。",
    "茶农把一年的收成压成几行账目，盈亏常常取决于半个月的天气。",
    "订单来得越来越早，许多茶区在采茶前就已经确定了销路。",
    "品牌的背后是稳定的工艺，而稳定的工艺靠的是长期的记录。",
    "有人把茶当作农产，有人当作工艺，两者其实并不矛盾。",
    "回到茶山，春天还是那个春天，芽头仍然在清晨显得格外挺括。",
)

CH2 = [
    ("第一章　一株茶树的来历", "sec-origin", 10, "chapter01.xhtml", None),
    ("第二章　春：采摘要趁露水未干", "sec-spring", 9, "chapter02.xhtml",
     [("明前与雨前", "sec-mingqian"), ("采摘的手法", "sec-pick")]),
    ("第三章　夏：修剪与遮阴", "sec-summer", 8, "chapter03.xhtml", None),
    ("第四章　秋：土壤与肥力", "sec-autumn", 9, "chapter04.xhtml",
     [("酸性的红壤", "sec-soil"), ("覆盖与除草", "sec-cover")]),
    ("第五章　冬：休眠与防冻", "sec-winter", 8, "chapter05.xhtml", None),
    ("第六章　摊青与杀青", "sec-fix", 8, "chapter06.xhtml",
     [("摊青的时间", "sec-spread"), ("锅温的分寸", "sec-heat"),
      ("揉捻的力度", "sec-roll")]),
    ("第七章　发酵与焙火", "sec-roast", 9, "chapter07.xhtml", None),
    ("第八章　仓储与陈化", "sec-store", 8, "chapter08.xhtml", None),
]

# ---------------------------------------------------------------------------
# Book 3 -- markup stress test
# ---------------------------------------------------------------------------

TITLE3 = "阅读器压力测试样张：排版与结构的边界情形"
CREATOR3 = "Notecraft 排版实验室"
UID3 = "urn:uuid:6d2a1f47-9c05-4be8-a3d1-70f8c2b6e914"
LANG3 = "zh-CN"

SENT3 = (
    "这一章的排版参数刻意写得比普通正文更极端，用来观察分页与溢出的行为。",
    "段落的长度并不总是与内容的分量成正比，但读者的耐心往往与它成反比。",
    "在窄屏设备上，一个过长的段落会被切成许多页，翻页的手感因此变得零碎。",
    "标题层级的作用是给出结构，而不是装饰，滥用会让目录失去意义。",
    "列表适合表达并列关系，嵌套列表则用来表达层级，两者都需要节制。",
    "引用块的留白是一种视觉提示，它告诉读者这里换了讲述者。",
    "表格是信息密度最高的结构之一，也是最容易在小屏上崩坏的结构之一。",
    "当单元格的内容超过列宽时，阅读器必须决定是换行、缩放还是横向滚动。",
    "上标与下标常常出现在公式、脚注和化学式里，它们的行高处理是个老问题。",
    "分隔线不承载语义，它只负责在视觉上切开两段彼此独立的叙述。",
    "代码块要求保留空白与换行，任何自动折行都会破坏它的可读性。",
    "西文与中文混排时的间距，是排版引擎最容易露怯的地方之一。",
    "标点符号的避头尾规则在中文排版里尤其重要，孤立的句号会让整行显得松散。",
    "行距、字距与首行缩进三者共同决定了正文的呼吸感。",
    "行距过密会让整页看起来发灰，过疏则会让读者的视线频繁跳行。",
    "首行缩进两格是中文出版物的传统，而在屏幕上它并非必须。",
    "某一段文字如果连续占据了三个以上的屏幕高度，读者的注意力就会明显下降。",
    "分页算法要在可预测性与美观之间取舍，多数阅读器选择前者。",
    "竖排文本的处理是另一个独立的课题，它需要整套不同的标点规则。",
    "图文混排时，图片的宽度通常被限制在版心之内，并保持原始的宽高比。",
    "图片下方的说明文字应当与正文区分开，字号或颜色都可以用来做这件事。",
    "章节之间的空白页并非总是错误，有时候它是故意留下的停顿。",
    "目录的层级如果超过三层，读者反而更难定位自己想要的部分。",
    "链接的可点击区域应当足够大，这在触屏设备上尤其重要。",
    "脚注在电子书里常常被改造成章末注，因为页的概念已经不再稳定。",
    "字体缺字是中文电子书最常见的问题之一，后备字体链必须配置得当。",
    "当一个字符在选定的字体里找不到时，阅读器会依次尝试后备字体。",
    "嵌入字体会显著增加文件体积，这在移动网络下是一个真实的代价。",
    "字体的授权条款同样需要留意，有些字体并不允许被嵌入到文档中。",
    "渲染性能的瓶颈往往出现在长段落而不是长章节，因为断行需要反复测量。",
    "缓存已经排版好的段落可以显著降低翻页时的延迟。",
    "在低端设备上，一次全量重排可能需要几百毫秒，用户能够明显感觉到卡顿。",
    "渐进式渲染是一个折中方案，它先给出大致布局，再逐步修正细节。",
    "滚动模式与翻页模式对排版引擎的要求并不相同。",
    "滚动模式下的锚点跳转更简单，因为整个文档始终是连续渲染的。",
    "翻页模式需要准确知道每一页的起点与终点，这要求排版结果足够稳定。",
    "如果排版结果在两次测量之间发生变化，页码就会漂移。",
    "避免漂移的常见做法是把分页结果缓存起来，并在窗口尺寸变化时整体失效。",
    "窗口尺寸的变化包括旋转屏幕、调整分栏以及切换全屏。",
    "每一类变化都会触发一次重排，重排的代价与文档长度大致成正比。",
    "对于超长文档，按章节懒加载是一种被广泛采用的策略。",
    "懒加载带来的副作用是跨章节搜索变得麻烦，需要额外的索引支持。",
    "搜索高亮要求渲染层能够定位到具体的字符区间，这对数据模型提出了要求。",
    "字符区间在加入连字或合字之后，与屏幕上看到的字形并不总是一一对应。",
    "标点挤压会让一个字符占据不足一格的宽度，位置计算必须考虑这一点。",
    "如果把这些细节都省略，最终的排版结果在细节上就会显得粗糙。",
    "细节的累积正是阅读体验的差异所在，它很难被直观地量化。",
    "测试样张的价值就在于把这些难以量化的细节变成可以复现的输入。",
    "一份好的样张会把边界情形集中在一起，让缺陷尽快暴露。",
    "边界情形包括空章节、超长段落、深层列表以及缺失的资源。",
    "缺陷暴露得越早，修复的成本就越低，这是软件工程里少数确定的结论之一。",
    "因此我们宁愿让样张显得刻意，也不愿意让问题潜伏到发布之后。",
    "下面的段落刻意写得极长，用来观察分页是否会出现死循环或者丢字。",
    "如果真的出现了丢字，最先应该检查的是断行函数对零宽度字符的处理。",
    "零宽度空格与软连字符在中文语境里很少出现，但它们确实存在。",
    "制表符在正文里也偶尔出现，通常来自从其他软件复制粘贴的内容。",
    "连续的空格在 HTML 中会被折叠成一个，这个规则在 XML 解析时同样成立。",
    "不换行空格则会被保留，它常被用来避免数字与其单位被拆到两行。",
    "破折号、省略号与间隔号在中文里各有各的宽度约定。",
    "当这些符号出现在行首或行尾时，避头尾规则会决定它们是否可以留下。",
    "如果实现忽略了这些规则，整段文字看起来就会像被随意切过。",
    "这并不影响可读性，但它确实影响观感，而观感影响读者是否愿意读下去。",
    "排版是一门安静的技艺，它最好的状态是让人意识不到它的存在。",
)

MIXED_SECTIONS = [
    ("一、列表与嵌套", "list-nested", "list"),
    ("二、引用与标题层级", "quote-headings", "quote"),
    ("三、表格的边界情形", "tables", "table"),
    ("四、行内元素", "inline", "inline"),
    ("五、超长段落", "long-paragraph", "long"),
    ("六、代码块", "code-block", "code"),
    ("七、纯图片章节", "image-only", "image"),
    ("八、纯图片章节之二", "image-only-2", "image-chart"),
]

CODE_SAMPLE = """<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>示例书名</dc:title>
    <dc:language>zh-CN</dc:language>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
  </manifest>
  <spine>
    <itemref idref="nav" linear="no"/>
  </spine>
</package>

# 读取 ZIP 中的第一个条目
def read_first_entry(path):
    with zipfile.ZipFile(path) as zf:
        info = zf.infolist()[0]
        assert info.filename == "mimetype"
        assert info.compress_type == zipfile.ZIP_STORED
        return zf.read("mimetype")   # b"application/epub+zip"
"""

def front_matter(kind, title, creator, uid, lang, css, epub3=True):
    """Return [(arcname, xhtml)] for titlepage + copyrightpage."""
    if kind == "epub3":
        cp = (
            "<h1>版权信息</h1>\n"
            '<p class="noindent">书名：%s</p>\n'
            '<p class="noindent">著者：%s</p>\n'
            '<p class="noindent">出版：海岬文化出版社</p>\n'
            '<p class="noindent">版次：2024 年 5 月第一版</p>\n'
            '<p class="noindent">ISBN：978-7-0000-0000-0</p>\n'
            '<p class="noindent">文件标识：%s</p>\n'
            "<hr />\n"
            '<p class="para">本书为程序自动生成的测试样张，用于验证阅读器的解析、'
            "排版与目录跳转功能，不代表任何真实出版物。</p>\n"
            '<p class="para">文中人物、机构与地名均为虚构，如有雷同纯属巧合。</p>\n'
            '<p class="para">除用于测试目的外，不得将本书内容用于任何商业用途。</p>\n'
            '<p class="para">版权所有，保留一切权利。</p>'
        ) % (escape(title), escape(creator), escape(uid))
        tp = (
            "<h1>%s</h1>\n"
            '<p class="lead">%s 著</p>\n'
            '<p class="lead">海岬文化出版社</p>\n'
            '<p class="lead">二〇二四年五月</p>' % (escape(title), escape(creator))
        )
    else:
        cp = (
            "<h1>版权页</h1>\n"
            '<p class="noindent">书名：%s</p>\n'
            '<p class="noindent">编著：%s</p>\n'
            '<p class="noindent">出版：云岭茶事出版社</p>\n'
            '<p class="noindent">版次：2024 年 5 月第一版</p>\n'
            '<p class="noindent">ISBN：978-7-1111-1111-1</p>\n'
            '<p class="noindent">文件标识：%s</p>\n'
            "<hr />\n"
            '<p class="para">本书为程序自动生成的测试样张，用于验证 EPUB 2 阅读器'
            "对 NCX 目录与 XHTML 1.1 文档的处理。</p>\n"
            '<p class="para">书中数据与事例均为虚构，仅供测试使用。</p>\n'
            '<p class="para">未经许可，请勿转载。</p>'
        ) % (escape(title), escape(creator), escape(uid))
        tp = (
            "<h1>%s</h1>\n"
            '<p class="lead">%s 编著</p>\n'
            '<p class="lead">云岭茶事出版社</p>\n'
            '<p class="lead">二〇二四年五月</p>' % (escape(title), escape(creator))
        )
    return [
        ("OEBPS/text/titlepage.xhtml",
         xhtml_page("书名页", tp, css_href=css, epub3=epub3, lang=lang)),
        ("OEBPS/text/copyrightpage.xhtml",
         xhtml_page("版权页", cp, css_href=css, epub3=epub3, lang=lang)),
    ]


def chapter_body(sentences, rng, idx, heading, subsecs=None, subsent=None,
                 heading_id=None):
    """Body of one regular chapter, optionally with <h2> subsections.

    A <h2> subsection is rendered inside a <section id="..."> wrapper so that
    the matching nav/NCX fragment identifier resolves.
    """
    n = len(sentences)
    h1 = "<h1%s>%s</h1>" % (' id="%s"' % heading_id if heading_id else "",
                            escape(heading))
    if not subsecs:
        paras = assemble(rng, sentences, rng.randint(6, 15))
        return "%s\n%s" % (h1, p_html(paras))
    per = max(2, (n - 1) // len(subsecs))
    body = [h1]
    body.extend("<p class=\"para\">%s</p>" % escape(t)
                for t in assemble(rng, sentences, 2))
    cursor = 0
    for title, sid in subsecs:
        body.append('<section id="%s">' % sid)
        body.append("<h2>%s</h2>" % escape(title))
        chunk = sentences[cursor:cursor + per]
        cursor += per
        if not chunk:
            chunk = sentences[:per]
        body.extend("<p class=\"para\">%s</p>" % escape(t)
                    for t in assemble(rng, chunk, 3))
        body.append("</section>")
    return "\n".join(body)


def build_book3():
    rng = random.Random(20240501)
    uid, title, creator, lang = UID1, TITLE1, CREATOR1, LANG1
    # href of the stylesheet as seen from a document in OEBPS/text/
    css = "../css/style.css"
    css_in_nav = "css/style.css"   # nav.xhtml sits at OEBPS/ root

    manifest = [
        {"id": "nav", "href": "nav.xhtml", "media": "application/xhtml+xml",
         "props": "nav"},
        {"id": "ncx", "href": "toc.ncx", "media": "application/x-dtbncx+xml"},
        {"id": "css", "href": "css/style.css", "media": "text/css"},
        {"id": "cover-image", "href": "images/cover.png", "media": "image/png",
         "props": "cover-image"},
        {"id": "chart", "href": "images/chart.png", "media": "image/png"},
        {"id": "titlepage", "href": "text/titlepage.xhtml",
         "media": "application/xhtml+xml"},
        {"id": "copyrightpage", "href": "text/copyrightpage.xhtml",
         "media": "application/xhtml+xml"},
    ]
    spine = [{"idref": "titlepage"}, {"idref": "copyrightpage"}]

    entries = []
    chapters = []
    for i, (heading, secid, nparas, fname, subs) in enumerate(CH1, start=1):
        item_id = "chap%02d" % i
        manifest.append({"id": item_id, "href": "text/" + fname,
                         "media": "application/xhtml+xml"})
        spine.append({"idref": item_id})
        subsecs = None
        if subs:
            subsecs = [(t, s) for t, s in subs]
        body = chapter_body(SENT1, rng, i, heading, subsecs, heading_id=secid)
        if i == 6:
            body += (
                "\n<hr />\n"
                '<div class="figure">\n'
                '<img src="../images/chart.png" alt="灯塔闪光节律随时间变化的示意图" '
                'width="400" height="300" />\n'
                '<p class="noindent">图 6-1　灯塔闪光节律与年代的关系（示例图）</p>\n'
                "</div>"
            )
        entries.append(("OEBPS/text/" + fname,
                        xhtml_page(heading, body, css_href=css, epub3=True,
                                   lang=lang)))
        chapters.append({"title": heading, "href": "text/" + fname,
                         "children": [{"title": t, "href": "text/%s#%s" % (fname, s)}
                                      for t, s in (subs or [])]})

    # chapter 11 = the figure chapter that owns the referenced image
    manifest.append({"id": "chap11", "href": "text/chapter11.xhtml",
                     "media": "application/xhtml+xml"})
    spine.append({"idref": "chap11"})
    ch11_title = "第十一章　灯器的剖面"
    ch11_body = (
        "<h1>%s</h1>\n"
        '<div class="figure">\n'
        '<img src="../images/chart.png" alt="灯塔灯火与透镜的剖面示意" '
        'width="400" height="300" />\n'
        '<p class="noindent">图 11-1　灯器与透镜的剖面示意（示例图）</p>\n'
        "</div>\n%s" % (escape(ch11_title), p_html(assemble(rng, SENT1, 5)))
    )
    entries.append(("OEBPS/text/chapter11.xhtml",
                    xhtml_page(ch11_title, ch11_body, css_href=css, epub3=True,
                               lang=lang)))
    chapters.append({"title": ch11_title, "href": "text/chapter11.xhtml",
                     "children": []})

    nav_entries = [
        {"title": "书名页", "href": "text/titlepage.xhtml", "children": []},
        {"title": "版权页", "href": "text/copyrightpage.xhtml", "children": []},
    ] + chapters

    entries.append(("OEBPS/nav.xhtml",
                    nav_xhtml(title, nav_entries, lang=lang, css_href=css_in_nav)))
    entries.append(("OEBPS/toc.ncx",
                    ncx_doc(uid, title, nav_entries, lang=lang)))
    entries.append(("OEBPS/css/style.css", css_doc()))
    entries.append(("OEBPS/images/cover.png",
                    make_png(400, 300, (24, 44, 78), (206, 226, 244),
                             sun=(70, 60, 34, (255, 232, 170)))))
    entries.append(("OEBPS/images/chart.png",
                    make_png(400, 300, (250, 246, 236), (150, 186, 210),
                             sun=(330, 52, 28, (250, 168, 92), ), sea=214)))
    entries.extend(front_matter("epub3", title, creator, uid, lang, css, epub3=True))

    guide = ('<guide>\n'
             '    <reference type="toc" title="目录" href="nav.xhtml" />\n'
             '    <reference type="title-page" title="书名页" '
             'href="text/titlepage.xhtml" />\n'
             '  </guide>')
    opf = opf_doc(uid, title, creator, lang, manifest, spine, version="3.0",
                  toc="ncx", guide=guide)
    entries.append(("OEBPS/content.opf", opf))
    entries.append(("META-INF/container.xml", container_xml("OEBPS/content.opf")))

    toc_count = count_toc(nav_entries)
    return entries, {
        "title": title, "creator": creator, "lang": lang,
        "opf": "OEBPS/content.opf", "spine": len(spine),
        "toc": toc_count, "images": 2, "nav": "nav.xhtml (+ toc.ncx 兼容)",
    }


def build_book2():
    """EPUB 2: XHTML 1.1, NCX only (no nav.xhtml anywhere in the zip)."""
    rng = random.Random(20240502)
    uid, title, creator, lang = UID2, TITLE2, CREATOR2, LANG2
    css = "../css/style.css"

    manifest = [
        {"id": "ncx", "href": "toc.ncx", "media": "application/x-dtbncx+xml"},
        {"id": "css", "href": "css/style.css", "media": "text/css"},
        {"id": "cover-image", "href": "images/cover.png", "media": "image/png"},
        {"id": "tea", "href": "images/tea.png", "media": "image/png"},
        {"id": "titlepage", "href": "text/titlepage.xhtml",
         "media": "application/xhtml+xml"},
        {"id": "copyrightpage", "href": "text/copyrightpage.xhtml",
         "media": "application/xhtml+xml"},
    ]
    spine = [{"idref": "titlepage"}, {"idref": "copyrightpage"}]
    entries = []
    nav_entries = []

    for i, (heading, secid, nparas, fname, subs) in enumerate(CH2, start=1):
        item_id = "chap%02d" % i
        manifest.append({"id": item_id, "href": "text/" + fname,
                         "media": "application/xhtml+xml"})
        spine.append({"idref": item_id})
        subsecs = [(t, s) for t, s in subs] if subs else None
        body = chapter_body(SENT2, rng, i, heading, subsecs, heading_id=secid)
        if i == 4:
            body += (
                "\n<div class=\"figure\">\n"
                '<img src="../images/tea.png" alt="茶园坡地与遮阴网的示意图" '
                'width="400" height="300" />\n'
                '<p class="noindent">图 4-1　坡地茶园的行距与遮阴示意（示例图）</p>\n'
                "</div>"
            )
        entries.append(("OEBPS/text/" + fname,
                        xhtml_page(heading, body, css_href=css, epub3=False,
                                   lang=lang)))
        nav_entries.append({"title": heading, "href": "text/" + fname,
                            "children": [{"title": t, "href": "text/%s#%s" % (fname, s)}
                                         for t, s in (subs or [])]})

    nav_entries.insert(0, {"title": "书名页", "href": "text/titlepage.xhtml",
                           "children": []})
    nav_entries.insert(1, {"title": "版权页", "href": "text/copyrightpage.xhtml",
                           "children": []})

    entries.append(("OEBPS/toc.ncx", ncx_doc(uid, title, nav_entries, lang=lang)))
    entries.append(("OEBPS/css/style.css", css_doc()))
    entries.append(("OEBPS/images/cover.png",
                    make_png(400, 300, (18, 62, 40), (196, 226, 168),
                             sun=(64, 58, 30, (246, 240, 198)))))
    entries.append(("OEBPS/images/tea.png",
                    make_png(400, 300, (238, 248, 224), (86, 142, 74),
                             sun=(318, 54, 26, (252, 226, 140)))))
    entries.extend(front_matter("epub2", title, creator, uid, lang, css, epub3=False))

    guide = ('<guide>\n'
             '    <reference type="toc" title="目录" href="toc.ncx" />\n'
             '    <reference type="title-page" title="书名页" '
             'href="text/titlepage.xhtml" />\n'
             '  </guide>')
    opf = opf_doc(uid, title, creator, lang, manifest, spine, version="2.0",
                  toc="ncx", guide=guide)
    entries.append(("OEBPS/content.opf", opf))
    entries.append(("META-INF/container.xml", container_xml("OEBPS/content.opf")))

    toc_count = count_toc(nav_entries)
    return entries, {
        "title": title, "creator": creator, "lang": lang,
        "opf": "OEBPS/content.opf", "spine": len(spine),
        "toc": toc_count, "images": 2, "nav": "toc.ncx (无 nav.xhtml)",
    }


def build_mixed():
    rng = random.Random(20240503)
    uid, title, creator, lang = UID3, TITLE3, CREATOR3, LANG3
    css = "../css/style.css"
    css_in_nav = "css/style.css"
    manifest = [
        {"id": "nav", "href": "nav.xhtml", "media": "application/xhtml+xml",
         "props": "nav"},
        {"id": "ncx", "href": "toc.ncx", "media": "application/x-dtbncx+xml"},
        {"id": "css", "href": "css/style.css", "media": "text/css"},
        {"id": "chart", "href": "images/chart.png", "media": "image/png"},
        {"id": "plate", "href": "images/plate.png", "media": "image/png"},
        {"id": "titlepage", "href": "text/titlepage.xhtml",
         "media": "application/xhtml+xml"},
        {"id": "copyrightpage", "href": "text/copyrightpage.xhtml",
         "media": "application/xhtml+xml"},
    ]
    spine = [{"idref": "titlepage"}, {"idref": "copyrightpage"}]
    entries = []
    nav_entries = []

    for i, (heading, secid, kind) in enumerate(MIXED_SECTIONS, start=1):
        fname = "section%02d.xhtml" % i
        item_id = "sec%02d" % i
        manifest.append({"id": item_id, "href": "text/" + fname,
                         "media": "application/xhtml+xml"})
        spine.append({"idref": item_id})
        body = "<h1 id=\"%s\">%s</h1>\n" % (secid, escape(heading))
        kids = []

        if kind == "list":
            body += p_html(assemble(rng, SENT3, 2))
            body += "\n<h2 id=\"list-a\">嵌套列表</h2>"
            body += (
                "\n<ul>\n"
                "  <li>行内元素：<strong>加粗</strong>、<em>倾斜</em>、"
                "<code>code</code>、<del>删除线</del>、<ins>下划线</ins></li>\n"
                "  <li>有序列表的第一层\n"
                "    <ol>\n"
                "      <li>第一项：断行的测量</li>\n"
                "      <li>第二项：分页的缓存\n"
                "        <ul>\n"
                "          <li>失效的触发条件</li>\n"
                "          <li>重建的代价</li>\n"
                "        </ul>\n"
                "      </li>\n"
                "      <li>第三项：索引的维护</li>\n"
                "    </ol>\n"
                "  </li>\n"
                "  <li>有序列表的第二层\n"
                "    <ol>\n"
                "      <li>缩进与间距</li>\n"
                "      <li>项目符号的样式</li>\n"
                "    </ol>\n"
                "  </li>\n"
                "</ul>"
            )
            body += "\n<h2 id=\"list-b\">列表与段落间距</h2>"
            body += p_html(assemble(rng, SENT3, 1))
            kids = [{"title": "嵌套列表", "href": "text/%s#%s" % (fname, "list-a"),
                     "children": [{"title": "三级项目符号",
                                   "href": "text/%s#%s" % (fname, "list-c")}]},
                    {"title": "列表与段落间距",
                     "href": "text/%s#%s" % (fname, "list-b"), "children": []}]
            body += "\n<h3 id=\"list-c\">三级项目符号</h3>"
            body += p_html(assemble(rng, SENT3, 1))
        elif kind == "quote":
            body += "<h2 id=\"quote-a\">引用块</h2>\n"
            body += p_html(assemble(rng, SENT3, 1))
            body += (
                "\n<blockquote>\n"
                "<p>排版是一门安静的技艺，它最好的状态是让人意识不到它的存在。</p>\n"
                "<p>——引自本书第七章</p>\n"
                "</blockquote>"
            )
            body += "<h3>标题层级</h3>\n" + p_html(assemble(rng, SENT3, 1))
            body += "<h4>四级标题</h4>\n" + p_html(assemble(rng, SENT3, 1))
            body += "\n<hr />\n" + p_html(assemble(rng, SENT3, 1))
            kids = [{"title": "引用块",
                     "href": "text/%s#%s" % (fname, "quote-a"), "children": []}]
        elif kind == "table":
            body += "<h2 id=\"table-a\">表格的阅读顺序</h2>\n"
            body += p_html(assemble(rng, SENT3, 1))
            body += (
                "\n<table>\n"
                "  <thead>\n"
                "    <tr><th>情形</th><th>预期行为</th><th>备注</th></tr>\n"
                "  </thead>\n"
                "  <tbody>\n"
                "    <tr><td>单元格内容超宽</td><td>自动换行</td><td>不横向滚动</td></tr>\n"
                "    <tr><td>合并单元格</td><td>保持列宽</td><td>rowspan / colspan</td></tr>\n"
                "    <tr><td>空单元格</td><td>保留边框</td><td>不塌陷</td></tr>\n"
                "    <tr><td>长表格跨页</td><td>表头重复</td><td>可选实现</td></tr>\n"
                "    <tr><td>数字右对齐</td><td>保留对齐</td><td>text-align</td></tr>\n"
                "  </tbody>\n"
                "</table>"
            )
            body += (
                "\n<table>\n"
                "  <tr><th>测量项</th><th>数值</th><th>单位</th></tr>\n"
                "  <tr><td>平均行长</td><td>28</td><td>字</td></tr>\n"
                "  <tr><td>行距</td><td>1.75</td><td>倍</td></tr>\n"
                "  <tr><td>首行缩进</td><td>2</td><td>字</td></tr>\n"
                "  <tr><td>超长段落长度</td><td>3200</td><td>字</td></tr>\n"
                "</table>"
            )
            kids = [{"title": "表格的阅读顺序",
                     "href": "text/%s#%s" % (fname, "table-a")}]
        elif kind == "inline":
            body += "<h2 id=\"inline-a\">上标与下标</h2>\n"
            body += (
                '<p class="para">行内元素常用于表达细微的语义差异，比如水的化学式 '
                "H<sub>2</sub>O，或者平方关系 a<sup>2</sup> + b<sup>2</sup> = "
                "c<sup>2</sup>，再或者脚注标记<sup>1</sup>。</p>\n"
                '<p class="para"><strong>加粗</strong>用于强调，<em>倾斜</em>用于'
                "术语的首次出现，<code>等宽字体</code>用于标识代码，"
                "<del>删除线</del>表示被推翻的结论，<ins>下划线</ins>表示补充。</p>\n"
                '<p class="para"><cite>《灯塔纪事》</cite>与<cite>《茶山四季》</cite>'
                "都是虚构的书名，用来说明 cite 元素的呈现。</p>\n"
            )
            body += "<hr />\n" + p_html(assemble(rng, SENT3, 2))
            kids = [{"title": "上标与下标",
                     "href": "text/%s#%s" % (fname, "inline-a"), "children": []}]
        elif kind == "long":
            body += "<h2 id=\"long-heading\">超长段落的断行</h2>\n"
            body += p_html(assemble(rng, SENT3, 2))
            long_text = ""
            guard = 0
            while len(long_text) < 3200 and guard < 80:
                guard += 1
                long_text += assemble(rng, SENT3, 1)[0]
            long_text = long_text[:3200]
            body += ('\n<p class="para" id="long">%s</p>' % long_text)
            body += p_html(assemble(rng, SENT3, 2))
            kids = [{"title": "超长段落的断行",
                     "href": "text/%s#%s" % (fname, "long"),
                     "children": []}]
        elif kind == "code":
            body += "<h2 id=\"code\">代码块的空白保留</h2>\n"
            body += p_html(assemble(rng, SENT3, 1))
            body += "\n<pre>" + escape(CODE_SAMPLE) + "</pre>"
            body += "\n" + p_html(assemble(rng, SENT3, 1))
            kids = [{"title": "代码块的空白保留",
                     "href": "text/%s#%s" % (fname, "code"), "children": []}]
        elif kind == "image":
            body += (
                '<div class="figure">\n'
                '<img src="../images/plate.png" alt="用于压力测试的示例插图" '
                'width="400" height="300" />\n'
                '<p class="noindent">图 7-1　本节仅包含一幅图片（示例图）</p>\n'
                "</div>"
            )
            kids = []
        elif kind == "image-chart":
            body += (
                '<div class="figure">\n'
                '<img src="../images/chart.png" alt="灯塔闪光节律示意图" '
                'width="400" height="300" />\n'
                '<p class="noindent">图 8-1　本节同样仅包含一幅图片（示例图）</p>\n'
                "</div>"
            )
            kids = []

        entries.append(("OEBPS/text/" + fname,
                        xhtml_page(heading, body, css_href=css, epub3=True,
                                   lang=lang)))
        nav_entries.append({"title": heading, "href": "text/" + fname,
                            "children": kids})

    # the mixed book's body content starts at section01.xhtml, not chapter01
    entries.append(("OEBPS/nav.xhtml",
                    nav_xhtml(title, nav_entries, lang=lang, css_href=css_in_nav,
                              bodymatter_href="text/section01.xhtml")))
    entries.append(("OEBPS/toc.ncx",
                    ncx_doc(uid, title, nav_entries, lang=lang)))
    entries.append(("OEBPS/css/style.css", css_doc()))
    entries.append(("OEBPS/images/chart.png",
                    make_png(400, 300, (244, 240, 232), (120, 150, 178), sea=200)))
    entries.append(("OEBPS/images/plate.png",
                    make_png(400, 300, (252, 236, 214), (188, 132, 96),
                             sun=(120, 90, 40, (255, 208, 140)))))
    entries.extend(front_matter("epub3", title, creator, uid, lang, css, epub3=True))

    opf = opf_doc(uid, title, creator, lang, manifest, spine, version="3.0",
                  toc="ncx")
    entries.append(("OEBPS/content.opf", opf))
    entries.append(("META-INF/container.xml", container_xml("OEBPS/content.opf")))

    toc_count = count_toc(nav_entries)
    return entries, {
        "title": title, "creator": creator, "lang": lang,
        "opf": "OEBPS/content.opf", "spine": len(spine),
        "toc": toc_count, "images": 2,
        "nav": "nav.xhtml 与 toc.ncx 同时存在",
    }


def build_broken():
    """Deliberately malformed: no META-INF/container.xml, no OPF at all."""
    rng = random.Random(20240504)
    uid, title, creator, lang = "urn:uuid:broken-0000-0000-0000-000000000001", \
        "损坏样本：缺少容器描述文件", "测试组", "zh-CN"
    # internal hrefs are deliberately kept resolvable: the ONLY defect of this
    # fixture must be the missing META-INF/container.xml.
    css = "../css/style.css"
    body = "<h1>第一章　本文件缺少 META-INF/container.xml</h1>\n" + \
        p_html(assemble(rng, SENT1, 4))
    entries = [
        ("OEBPS/text/chapter01.xhtml",
         xhtml_page("第一章", body, css_href=css, epub3=True, lang=lang)),
        ("OEBPS/css/style.css", css_doc()),
    ]
    return entries, {
        "title": title, "creator": creator, "lang": lang,
        "opf": "(无 OPF)", "spine": 0, "toc": 0, "images": 0,
        "nav": "(无)", "broken": "缺少 META-INF/container.xml", "verify": False,
    }


def build_missing_spine():
    """Valid container.xml + valid OPF, but the spine is broken two ways."""
    rng = random.Random(20240505)
    uid = "urn:uuid:broken-0000-0000-0000-000000000002"
    title = "损坏样本：书脊引用缺失"
    creator = "测试组"
    lang = "zh-CN"
    # href of the stylesheet as seen from a document in OEBPS/text/ ...
    css = "../css/style.css"
    css_in_nav = "css/style.css"   # ... and from OEBPS/nav.xhtml at the root
    manifest = [
        {"id": "nav", "href": "nav.xhtml", "media": "application/xhtml+xml",
         "props": "nav"},
        {"id": "css", "href": "css/style.css", "media": "text/css"},
        {"id": "chap01", "href": "text/chapter01.xhtml",
         "media": "application/xhtml+xml"},
        {"id": "chap02", "href": "text/chapter02.xhtml",
         "media": "application/xhtml+xml"},
        {"id": "chap03", "href": "text/chapter03.xhtml",
         "media": "application/xhtml+xml"},
    ]
    # idref "chap99" is absent from the manifest; idref "chap02" names a file
    # that is never written into the zip.
    spine = [{"idref": "chap01"}, {"idref": "chap99"}, {"idref": "chap02"}]
    entries = []
    for i, (heading, n) in enumerate(
            [("第一章　相对路径与锚点", 5),
             ("第二章　书脊引用的完整性", 4),
             ("第三章　这里的内容不应被打开", 3)], start=1):
        body = "<h1>%s</h1>\n%s" % (escape(heading), p_html(assemble(rng, SENT3, n)))
        if i == 2:
            continue  # chapter02.xhtml is deliberately NOT written
        entries.append(("OEBPS/text/chapter0%d.xhtml" % i,
                        xhtml_page(heading, body, css_href=css, epub3=True, lang=lang)))
    nav_entries = [{"title": "第一章　相对路径与锚点",
                    "href": "text/chapter01.xhtml", "children": []},
                   {"title": "第二章　书脊引用的完整性",
                    "href": "text/chapter02.xhtml", "children": []}]
    entries.append(("OEBPS/nav.xhtml",
                    nav_xhtml(title, nav_entries, lang=lang, css_href=css_in_nav)))
    entries.append(("OEBPS/css/style.css", css_doc()))
    opf = opf_doc(uid, title, creator, lang, manifest, spine, version="3.0")
    entries.append(("OEBPS/content.opf", opf))
    entries.append(("META-INF/container.xml", container_xml("OEBPS/content.opf")))
    return entries, {
        "title": title, "creator": creator, "lang": lang,
        "opf": "OEBPS/content.opf (存在且合法)", "spine": len(spine), "toc": 2,
        "images": 0, "nav": "nav.xhtml",
        "broken": 'spine itemref idref="chap99" 在 manifest 中不存在；'
                  'idref="chap02" 指向的 OEBPS/text/chapter02.xhtml 未写入 zip',
        "verify": False,
    }


BOOKS = [
    ("sample-epub3.epub", build_book3),
    ("sample-epub2.epub", build_book2),
    ("sample-epub-mixed.epub", build_mixed),
    ("sample-epub-broken.epub", build_broken),
    ("sample-epub-missing-spine.epub", build_missing_spine),
]


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    results = []
    for filename, builder in BOOKS:
        entries, info = builder()
        path = os.path.join(OUT_DIR, filename)
        write_epub(path, entries)
        report = verify_epub(path)
        info["file"] = path
        info["size"] = report["size"]
        info["entries"] = report["count"]
        info["local_header_hex"] = report["local_header"][:38].hex(" ")
        results.append(info)
        print("=" * 78)
        print("%s  (%d bytes, %d entries)" % (filename, report["size"], report["count"]))
        print("  first entry      : %s  method=%d (0=STORED)"
              % (report["first_name"], report["first_method"]))
        print("  mimetype payload : %r" % report["first_data"])
        print("  first 38 bytes   : %s" % info["local_header_hex"])
        print("  dc:title         : %s" % info["title"])
        print("  dc:creator       : %s" % info["creator"])
        print("  dc:language      : %s" % info["lang"])
        print("  OPF path in zip  : %s" % info["opf"])
        print("  spine items      : %d" % info["spine"])
        print("  TOC entries      : %d (incl. nested)" % info["toc"])
        print("  images           : %d" % info["images"])
        print("  navigation       : %s" % info["nav"])
        if "broken" in info:
            print("  MALFORMED        : %s" % info["broken"])
        print("  zip entries      : %s" % ", ".join(report["entries"]))
    print("=" * 78)
    return results


if __name__ == "__main__":
    main()
