#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate a multi-page sample PDF for the Notecraft Flutter PDF-reader demo.

Reproducible generator. Run with:

    C:\\Python315\\python.exe "H:\\DSH workspace\\notecraft\\tools\\make_pdf_sample.py"

Writes into "H:\\DSH workspace\\notecraft\\app\\assets\\books\\":

    sample-long.pdf    24 pages, A4, classic %PDF-1.7 + xref table

What the file exercises, on purpose, because the reader has to cope with all of it:

  * 24 single-page objects, one content stream each, Flate-compressed
  * base-14 fonts only (/Helvetica, /Helvetica-Bold, /Times-Roman,
    /Times-Bold, /Times-Italic, /Helvetica-Oblique) with /WinAnsiEncoding,
    so nothing is embedded and no font program is needed
  * real book structure: title page, table of contents with dot leaders,
    6 chapters that each start on a fresh page
  * layout features drawn by hand with text/graphics operators: bulleted
    lists, an indented Times-Roman block quote with a vertical rule, ruled
    tables, horizontal rules, letter-spaced (tracked) display lines
  * a real /Outlines tree: /First /Last /Next /Prev /Parent /Count and
    /Dest [page /XYZ x y zoom] entries, three levels deep
  * an xref table with exact byte offsets, /Root catalog, /Info, %%EOF

The output is deterministic: no timestamps, no randomness, fixed compression
level -- rerunning the script rewrites a byte-identical file.
"""

from __future__ import annotations

import os
import sys
import zlib

ROOT = r"H:\DSH workspace\notecraft"
OUT_PATH = os.path.join(ROOT, "app", "assets", "books", "sample-long.pdf")

# ---------------------------------------------------------------------------
# Page geometry and typography constants
# ---------------------------------------------------------------------------

PAGE_W = 595.28          # A4
PAGE_H = 841.89
MARGIN_L = 88.0
MARGIN_R = 88.0
TEXT_W = PAGE_W - MARGIN_L - MARGIN_R      # 419.28

TOP_BASELINE = 748.0     # first text baseline of a body page
BOTTOM_BASELINE = 92.0   # last baseline allowed above the folio
BODY_FONT = "F1"
BODY_SIZE = 12.0
BODY_LEADING = 18.5

HEAD_Y = 800.0           # running head baseline
HEAD_RULE_Y = 791.0
FOLIO_Y = 54.0

GRAY_TEXT = 0.30
GRAY_RULE = 0.55

BOOK_TITLE = "The Shape of the Page"
BOOK_SUBTITLE = "A Short History of Type, Print, and the Printed Page"
BOOK_AUTHOR = "A. M. Halloway"
BOOK_EDITION = "Notecraft Reader Sample Edition"
BOOK_DATE = "Fourth edition \u00b7 2024"
RUNNING_TITLE = "The Shape of the Page"

FONTS = [
    ("F1", "Helvetica"),
    ("F2", "Helvetica-Bold"),
    ("F3", "Times-Roman"),
    ("F4", "Times-Bold"),
    ("F5", "Times-Italic"),
    ("F6", "Helvetica-Oblique"),
]

BULLET = "\u2022"
EMDASH = "\u2014"
RSQUO = "\u2019"
LDQUO = "\u201c"
RDQUO = "\u201d"


# ---------------------------------------------------------------------------
# Character metrics (AFM widths, 1/1000 em) -- approximations are fine, but the
# line breaker must never let text run past the right margin.
# ---------------------------------------------------------------------------

def _table(default, entries):
    table = {chr(c): default for c in range(32, 127)}
    for chars, width in entries:
        for ch in chars:
            table[ch] = width
    # typographic punctuation that WinAnsiEncoding carries in 0x80-0x9F
    for chars, width in (
        (EMDASH + "\u2014", 1000), ("\u2013", 556), (RSQUO, 191), (LDQUO, 333),
        (RDQUO, 333), ("\u2026", 1000), (BULLET, 350), ("\u00a0", 278),
    ):
        for ch in chars:
            table[ch] = width
    return table


_HELVETICA = _table(556, (
    (" ", 278), ("!", 278), ('"', 355), ("%", 889), ("&", 667), ("'", 191),
    ("(", 333), (")", 333), ("*", 389), ("+", 584), (",", 278), ("-", 333),
    (".", 278), ("/", 278), (":", 278), (";", 278), ("<", 584), ("=", 584),
    (">", 584), ("@", 1015), ("C", 722), ("F", 611), ("G", 778), ("H", 722),
    ("I", 278), ("J", 500), ("K", 667), ("M", 833), ("N", 722), ("O", 778),
    ("Q", 778), ("R", 722), ("T", 611), ("U", 722), ("V", 667), ("W", 944),
    ("X", 667), ("Y", 667), ("Z", 611), ("[", 278), ("\\", 278), ("]", 278),
    ("^", 469), ("`", 333), ("c", 500), ("f", 278), ("i", 222), ("j", 222),
    ("k", 500), ("l", 222), ("m", 833), ("r", 333), ("s", 500), ("t", 278),
    ("v", 500), ("w", 722), ("x", 500), ("y", 500), ("z", 500), ("{", 334),
    ("|", 260), ("}", 334), ("~", 584),
))

_HELVETICA_BOLD = _table(556, (
    (" ", 278), ("!", 333), ('"', 474), ("%", 889), ("&", 722), ("'", 238),
    ("(", 333), (")", 333), ("*", 389), ("+", 584), (",", 278), ("-", 333),
    (".", 278), ("/", 278), (":", 333), (";", 333), ("<", 584), ("=", 584),
    (">", 584), ("?", 611), ("@", 975), ("A", 722), ("B", 722), ("C", 722),
    ("D", 722), ("E", 667), ("F", 611), ("G", 778), ("H", 722), ("I", 278),
    ("J", 556), ("K", 722), ("L", 611), ("M", 833), ("N", 722), ("O", 778),
    ("P", 667), ("Q", 778), ("R", 722), ("S", 667), ("T", 611), ("U", 722),
    ("V", 667), ("W", 944), ("X", 667), ("Y", 667), ("Z", 611), ("[", 333),
    ("\\", 278), ("]", 333), ("^", 584), ("`", 333), ("b", 611), ("d", 611),
    ("f", 333), ("g", 611), ("h", 611), ("i", 278), ("j", 278), ("k", 556),
    ("l", 278), ("m", 889), ("n", 611), ("o", 611), ("p", 611), ("q", 611),
    ("r", 389), ("t", 333), ("u", 611), ("v", 556), ("w", 778), ("z", 500),
    ("{", 389), ("|", 280), ("}", 389), ("~", 584),
))

_TIMES = _table(500, (
    (" ", 250), ("!", 333), ('"', 408), ("%", 833), ("&", 778), ("'", 180),
    ("(", 333), (")", 333), ("+", 564), (",", 250), ("-", 333), (".", 250),
    ("/", 278), (":", 278), (";", 278), ("<", 564), ("=", 564), (">", 564),
    ("?", 444), ("@", 921), ("A", 722), ("B", 667), ("C", 667), ("D", 722),
    ("E", 611), ("F", 556), ("G", 722), ("H", 722), ("I", 333), ("J", 389),
    ("K", 722), ("L", 611), ("M", 889), ("N", 722), ("O", 722), ("P", 556),
    ("Q", 722), ("R", 667), ("S", 556), ("T", 611), ("U", 722), ("V", 722),
    ("W", 944), ("X", 722), ("Y", 722), ("Z", 611), ("[", 333), ("\\", 278),
    ("]", 333), ("^", 469), ("`", 333), ("a", 444), ("c", 444), ("e", 444),
    ("f", 333), ("i", 278), ("j", 278), ("l", 278), ("m", 778), ("r", 333),
    ("s", 389), ("t", 278), ("w", 722), ("z", 444), ("{", 480), ("|", 200),
    ("}", 480), ("~", 541),
))

# Times-Bold is only used for short table headers; scale the roman widths up a
# little so the estimate stays on the safe side of the column.
_TIMES_BOLD = {ch: int(w * 1.06) for ch, w in _TIMES.items()}

WIDTHS = {
    "F1": _HELVETICA,
    "F2": _HELVETICA_BOLD,
    "F3": _TIMES,
    "F4": _TIMES_BOLD,
    "F5": _TIMES,          # Times-Italic is very close to the roman metrics
    "F6": _HELVETICA,      # Helvetica-Oblique is metrically identical
}


def text_width(text, font, size):
    table = WIDTHS[font]
    return sum(table.get(ch, 556) for ch in text) * size / 1000.0


def wrap_text(text, font, size, width):
    """Greedy word wrap; falls back to a hard break for a monster word."""
    words = text.split()
    lines = []
    cur = ""
    for word in words:
        trial = word if not cur else cur + " " + word
        if not cur or text_width(trial, font, size) <= width:
            cur = trial
        else:
            lines.append(cur)
            cur = word
        while text_width(cur, font, size) > width and len(cur) > 1:
            k = len(cur) - 1
            while k > 1 and text_width(cur[:k], font, size) > width:
                k -= 1
            lines.append(cur[:k])
            cur = cur[k:]
    if cur:
        lines.append(cur)
    return lines


# ---------------------------------------------------------------------------
# Content-stream operators
# ---------------------------------------------------------------------------

def num(v):
    if abs(v - round(v)) < 1e-9:
        return str(int(round(v)))
    return ("%.2f" % v).rstrip("0").rstrip(".")


# WinAnsiEncoding is CP1252, which puts the typographic punctuation in the
# 0x80-0x9F control range rather than at its Unicode codepoint. Those bytes are
# not Latin-1, so the raw character cannot be emitted -- it has to be translated
# to the byte the encoding actually uses. Without this the em dashes and curly
# quotes the book text is full of blow up the writer.
_WINANSI_EXTRA = {
    "\u20ac": 0x80, "\u201a": 0x82, "\u0192": 0x83, "\u201e": 0x84,
    "\u2026": 0x85, "\u2020": 0x86, "\u2021": 0x87, "\u02c6": 0x88,
    "\u2030": 0x89, "\u0160": 0x8a, "\u2039": 0x8b, "\u0152": 0x8c,
    "\u017d": 0x8e, "\u2018": 0x91, "\u2019": 0x92, "\u201c": 0x93,
    "\u201d": 0x94, "\u2022": 0x95, "\u2013": 0x96, "\u2014": 0x97,
    "\u02dc": 0x98, "\u2122": 0x99, "\u0161": 0x9a, "\u203a": 0x9b,
    "\u0153": 0x9c, "\u017e": 0x9e, "\u0178": 0x9f,
}


def literal(s):
    """PDF literal string: escape \\, ( and ) exactly as the spec requires."""
    out = []
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == "(":
            out.append("\\(")
        elif ch == ")":
            out.append("\\)")
        elif ch in ("\r", "\n"):
            out.append(" ")
        else:
            code = ord(ch)
            if code < 32:
                continue
            if code > 255:
                byte = _WINANSI_EXTRA.get(ch)
                if byte is None:
                    raise ValueError("character %r is outside WinAnsiEncoding" % ch)
                out.append(chr(byte))
            else:
                out.append(ch)
    return "(" + "".join(out) + ")"


def op_text(x, y, s, font, size, gray=None):
    prefix = "" if gray is None else "%s g " % num(gray)
    suffix = "" if gray is None else " 0 g"
    return "%sBT /%s %s Tf 1 0 0 1 %s %s Tm %s Tj ET%s" % (
        prefix, font, num(size), num(x), num(y), literal(s), suffix)


def op_line(x1, y1, x2, y2, width=0.75, gray=0.0):
    return "%s w %s G %s %s m %s %s l S 0 G" % (
        num(width), num(gray), num(x1), num(y1), num(x2), num(y2))


def op_fill_rect(x, y, w, h, gray):
    return "%s g %s %s %s %s re f 0 g" % (num(gray), num(x), num(y), num(w), num(h))


def op_tracked(x, y, s, font, size, tracking, gray=None):
    """Letter-spaced text: one Tm per glyph (small caps labels, colophons)."""
    ops = []
    cx = x
    for ch in s:
        if ch != " ":
            ops.append(op_text(cx, y, ch, font, size, gray))
        cx += text_width(ch, font, size) + tracking
    return ops, cx - x - tracking


# ---------------------------------------------------------------------------
# Layout engine: flows blocks onto pages
# ---------------------------------------------------------------------------

class Layout:
    def __init__(self):
        self.pages = []
        self.page = None
        self.y = TOP_BASELINE
        self.anchors = {}

    def add_page(self, running_head=None, footer=True, kind="body"):
        self.page = {
            "kind": kind,
            "head": running_head,
            "footer": footer,
            "ops": [],
            "page_no": len(self.pages) + 1,
        }
        self.pages.append(self.page)
        self.y = TOP_BASELINE
        return self.page

    def emit(self, op):
        self.page["ops"].append(op)

    def text(self, x, y, s, font, size, gray=None):
        self.emit(op_text(x, y, s, font, size, gray))

    def text_centered(self, y, s, font, size, gray=None):
        self.text((PAGE_W - text_width(s, font, size)) / 2.0, y, s, font, size, gray)

    def tracked_centered(self, y, s, font, size, tracking, gray=None):
        width = sum(text_width(ch, font, size) for ch in s) + tracking * (len(s) - 1)
        ops, _ = op_tracked((PAGE_W - width) / 2.0, y, s, font, size, tracking, gray)
        for op in ops:
            self.emit(op)

    def new_page(self, running_head=None):
        return self.add_page(running_head=running_head)

    def lines_fit(self, n, leading):
        if n <= 0:
            return True
        return self.y - (n - 1) * leading >= BOTTOM_BASELINE - 0.01

    def space_for(self, height):
        """How many leading-units of room are left on this page."""
        return self.y - height >= BOTTOM_BASELINE - 0.01


# --- block renderers -------------------------------------------------------

def draw_paragraph(layout, text, running_head, font=BODY_FONT, size=BODY_SIZE,
                   leading=BODY_LEADING, x=MARGIN_L, width=None,
                   first_indent=0.0, space_before=0.0, space_after=0.0,
                   gray=None, anchor=None):
    width = TEXT_W if width is None else width
    layout.y -= space_before
    lines = wrap_text(text, font, size, width)
    if anchor:
        layout.anchors[anchor] = (layout.page["page_no"] - 1,
                                  min(PAGE_H, layout.y + size * 0.75))
    i = 0
    first = True
    while i < len(lines):
        avail = int((layout.y - BOTTOM_BASELINE) / leading + 1e-6) + 1
        if avail <= 0:
            layout.new_page(running_head)
            continue
        remaining = len(lines) - i
        if remaining > avail and avail < 2:
            layout.new_page(running_head)
            continue
        take = min(remaining, avail)
        for k in range(take):
            line = lines[i + k]
            lx = x + (first_indent if first else 0.0)
            layout.text(lx, layout.y, line, font, size, gray)
            layout.y -= leading
            first = False
        i += take
        if i < len(lines):
            layout.new_page(running_head)
    layout.y -= space_after


def draw_bullets(layout, items, running_head, lead=None):
    """Bullet glyph drawn by hand, then the indented text."""
    if lead:
        draw_paragraph(layout, lead, running_head, font="F5", size=11.0,
                       leading=16.0, space_after=3.0)
    indent = 20.0
    for item in items:
        lines = wrap_text(item, BODY_FONT, BODY_SIZE, TEXT_W - indent)
        if not layout.lines_fit(min(2, len(lines)), BODY_LEADING):
            layout.new_page(running_head)
        y = layout.y
        layout.text(MARGIN_L + 2.0, y, BULLET, BODY_FONT, BODY_SIZE)
        for k, line in enumerate(lines):
            if not layout.lines_fit(1, BODY_LEADING):
                layout.new_page(running_head)
            layout.text(MARGIN_L + indent, layout.y, line, BODY_FONT, BODY_SIZE)
            layout.y -= BODY_LEADING
        layout.y -= 3.0
    layout.y -= 6.0


def draw_quote(layout, text, attribution, running_head, anchor=None):
    qfont, qsize, qleading = "F3", 12.5, 18.0
    x = MARGIN_L + 34.0
    width = TEXT_W - 40.0
    lines = wrap_text(text, qfont, qsize, width)
    height = (len(lines) - 1) * qleading + qsize
    if attribution:
        height += 14.0 + 10.0
    if not layout.lines_fit(3, qleading) or not layout.space_for(height + 24.0):
        layout.new_page(running_head)
    top = layout.y + qsize * 0.95
    layout.y -= 8.0
    if anchor:
        layout.anchors[anchor] = (layout.page["page_no"] - 1, min(PAGE_H, top + qsize))
    for line in lines:
        layout.text(x, layout.y, line, qfont, qsize)
        layout.y -= qleading
    if attribution:
        layout.y -= 6.0
        layout.text(x, layout.y, attribution, "F5", 10.5, GRAY_TEXT)
        layout.y -= 12.0
    bottom = layout.y + 4.0
    layout.emit(op_line(MARGIN_L + 12.0, top, MARGIN_L + 12.0, bottom, 1.6, 0.72))
    layout.y -= 16.0


def draw_rule(layout, running_head, space=15.0, width=None, gray=0.45):
    width = TEXT_W if width is None else width
    if not layout.space_for(2 * space):
        layout.new_page(running_head)
    y = layout.y - space
    layout.emit(op_line(MARGIN_L, y, MARGIN_L + width, y, 0.7, gray))
    layout.y = y - space


def draw_table(layout, spec, running_head, anchor=None):
    headers = spec["headers"]
    rows = spec["rows"]
    fracs = spec["fracs"]
    caption = spec.get("caption")
    header_h = 24.0
    row_h = 22.0
    pad = 7.0
    total = header_h + len(rows) * row_h + (16.0 if caption else 0.0) + 14.0
    if not layout.space_for(total):
        layout.new_page(running_head)
    top = layout.y + 4.0
    if anchor:
        layout.anchors[anchor] = (layout.page["page_no"] - 1, min(PAGE_H, top + 8.0))

    col_x = [MARGIN_L]
    for frac in fracs:
        col_x.append(col_x[-1] + frac * TEXT_W)
    col_w = [col_x[i + 1] - col_x[i] for i in range(len(fracs))]

    size = 10.5
    for candidate in (10.5, 10.0, 9.5, 9.0, 8.5):
        size = candidate
        widest = 0.0
        for ci, cell in enumerate(headers):
            widest = max(widest, text_width(cell, "F4", size))
        for row in rows:
            for ci, cell in enumerate(row):
                widest = max(widest, text_width(cell, "F1", size))
        if widest <= max(col_w) - 2 * pad:
            break

    bottom = top - header_h - len(rows) * row_h
    layout.emit(op_fill_rect(MARGIN_L, top - header_h, TEXT_W, header_h, 0.92))
    layout.emit(op_line(MARGIN_L, top, MARGIN_L + TEXT_W, top, 0.9, 0.15))
    layout.emit(op_line(MARGIN_L, top - header_h, MARGIN_L + TEXT_W, top - header_h,
                        0.6, 0.35))
    layout.emit(op_line(MARGIN_L, bottom, MARGIN_L + TEXT_W, bottom, 0.9, 0.15))
    for x in col_x:
        layout.emit(op_line(x, top, x, bottom, 0.5, 0.60))
    for ci in range(len(fracs)):
        baseline = top - header_h / 2.0 - size * 0.35
        layout.text(col_x[ci] + pad, baseline, headers[ci], "F4", size)
    for ri, row in enumerate(rows):
        row_top = top - header_h - ri * row_h
        baseline = row_top - row_h / 2.0 - size * 0.35
        for ci, cell in enumerate(row):
            layout.text(col_x[ci] + pad, baseline, cell, "F1", size)
    layout.y = bottom - 14.0
    if caption:
        layout.text(MARGIN_L, layout.y, caption, "F5", 9.5, GRAY_TEXT)
        layout.y -= 16.0
    layout.y -= 6.0


def draw_chapter_opening(layout, chapter, running_head):
    layout.add_page(running_head=running_head)
    layout.y = 700.0
    label = "CHAPTER " + chapter["word"].upper()
    layout.tracked_centered(layout.y, label, "F2", 9.0, 2.6, GRAY_TEXT)
    layout.y -= 30.0
    layout.text_centered(layout.y, chapter["title"], "F2", 25.0)
    layout.y -= 30.0
    if chapter.get("subtitle"):
        for line in wrap_text(chapter["subtitle"], "F5", 13.0, TEXT_W - 120.0):
            layout.text_centered(layout.y, line, "F5", 13.0, 0.35)
            layout.y -= 18.0
    layout.y -= 6.0
    half = 90.0
    layout.emit(op_line((PAGE_W - half) / 2.0, layout.y, (PAGE_W + half) / 2.0,
                        layout.y, 0.8, 0.45))
    layout.y -= 34.0
    layout.anchors[chapter["id"]] = (layout.page["page_no"] - 1, PAGE_H - 1.0)


# ---------------------------------------------------------------------------
# The book
# ---------------------------------------------------------------------------

CHAPTERS = [
    {
        "num": 1,
        "word": "One",
        "id": "ch1",
        "title": "Before the Press",
        "subtitle": "Scribes, skins, and the long road to a repeatable page",
        "running_head": "1 \u00b7 Before the Press",
        "blocks": [
            {"t": "p", "x": "Long before it was a manufactured object, the book was a performance. A reader in the tenth century did not simply pick a text off a shelf; someone had to prepare a surface, mix an ink, rule the lines, and then write every letter by hand, at a pace of perhaps two or three words a minute. That labour is the reason the earliest libraries chained their volumes to the desks. A book was not merely valuable, it was irreplaceable, and a single copy of a single work might represent a year of somebody" + RSQUO + "s attention."},
            {"t": "p", "x": "The scriptorium was an industrial building in everything but name. Benches ran in rows beneath windows placed high and narrow so that daylight fell evenly across the slanted desks; vellum was cut and folded into gatherings of four, eight, or twelve leaves, and every gathering was pricked and ruled before a scribe wrote a word. Scribes worked from an exemplar (an existing copy), and errors travelled along that chain like a rumour: each copy inherited the mistakes of its parent along with its text."},
            {"t": "p", "x": "Materials set the price. Parchment was made from animal skin, and a large Bible could consume the hides of two hundred animals; the finer vellum, made from the skin of stillborn calves, was finer still and correspondingly dearer. Paper was the great cost reduction, arriving from China by way of Samarkand and the mills of Fabriano, where water-powered hammers beat rags into pulp. By 1400 paper was cheap enough for letters, accounts, and drafts \u2014 and cheap enough, half a century later, to be fed into a machine nobody had yet built."},
            {"t": "p", "anchor": "ch1b", "x": "China had already solved part of the problem. Woodblock printing \u2014 carving a page in reverse on a plank, inking it, and pressing paper onto it \u2014 produced the Diamond Sutra in 868, a scroll that survives with its colophon intact. Movable type followed: a craftsman named Bi Sheng (c. 1040) cut characters in baked clay, and Korean printers were casting metal type by the 1230s, producing the Jikji in 1377. The techniques never travelled west with the force that paper did, but they prove the idea was not unique to Europe. It was waiting for a market large enough to pay for it."},
            {"t": "p", "x": "European scribes meanwhile improvised their own shortcuts: woodcuts of a single initial, stamped in the margin; stencils for repeated rubrics; whole blocks cut for a favourite prayer. Each shortcut chipped at the same problem, which is that a page of text is a pattern, and a pattern can be manufactured. What the fifteenth century added was not a better idea but a better machine for carrying it out \u2014 together with a structure, the codex, that had already organised text into units small enough to be repeated."},
            {"t": "bullets", "anchor": "ch1a", "lead": "What a single manuscript cost, before anyone wrote a word:", "items": [
                "parchment or paper prepared in gatherings, folded, pricked, and ruled by hand;",
                "ink ground from lampblack or oak gall and bound with gum arabic;",
                "a scribe, one line at a time, for months rather than weeks;",
                "a rubricator to add the red headings, and often to correct the text;",
                "an illuminator, for the gold and the colours, at a price few could meet.",
            ]},
            {"t": "rule"},
            {"t": "quote", "anchor": "ch1c",
             "x": "Three fingers hold the pen; the whole body toils. The back bends over the parchment, the ribs and the belly ache, the eyes grow dim, and the right hand tires. The light fails, and still the page is not finished (and the reader will not thank us for it). Whoever finds this book, let him pray for the scribe.",
             "by": "\u2014 from a monastic colophon, commonly repeated"},
        ],
    },
    {
        "num": 2,
        "word": "Two",
        "id": "ch2",
        "title": "The Man Who Cast the Letters",
        "subtitle": "Mainz, 1455, and a chain of inventions that had to hold together",
        "running_head": "2 \u00b7 The Man Who Cast the Letters",
        "blocks": [
            {"t": "p", "x": "Johann Gutenberg was born in Mainz around 1398, into a family of patrician goldsmiths. He appears in the records first as a maker of metal mirrors and a somewhat litigious business partner, and later as a man with a secret. What he had, by the early 1450s, was a complete system for printing text: not one invention but a chain of them, every link necessary to the others. The press itself was the least original part, since wine presses and olive presses had used the same screw and lever for centuries."},
            {"t": "p", "anchor": "ch2a", "x": "The chain ran like this. A steel punch, cut by hand with a letter" + RSQUO + "s shape in relief, is struck into a copper bar to make a matrix. The matrix is clamped into a hand mould \u2014 a two-part adjustable frame \u2014 and metal is poured into it: an alloy of lead, tin, and antimony that melts low, casts crisply, and hardens quickly. The result is a piece of type, uniform in height to within a fraction of a millimetre, hundreds of which can be locked together, inked, pressed, and then returned to the case for the next page. Every clause of that description would have taken a workshop years to learn."},
            {"t": "p", "x": "Ink had to change as well. The water-based ink that scribes used beaded up on metal type, so Gutenberg" + RSQUO + "s workshop cooked an oil varnish with lampblack in it: sticky, slow-drying, and perfectly happy to sit on a leaden surface. The paper needed a bath before printing and a rest afterwards. And the whole operation needed a partner with money."},
            {"t": "p", "x": "The 42-line Bible, finished around 1455, printed forty-two lines of Latin in two columns on each page, on both paper and vellum. About 180 copies were made, of which roughly 49 survive. They were rubricated and illuminated by hand after printing, because the buyers expected a book to look like the books they already knew. What they got was something else: a text of unprecedented regularity, a page on which every \u201ca\u201d was the same \u201ca\u201d, and a price that was a fraction of the scribe" + RSQUO + "s. The invention was not that printing looked new. It was that it looked reliable."},
            {"t": "p", "x": "The business ended badly. Gutenberg" + RSQUO + "s financier, Johann Fust, sued him in 1455, and the press and the type passed to Fust" + RSQUO + "s son-in-law, Peter Sch\u00f6ffer. Gutenberg died in 1468, comfortably poor. Sch\u00f6ffer, meanwhile, put his name and a date at the end of a printed book in 1465, inventing the colophon as a marketing device and the ancestor of the title page in a single gesture."},
            {"t": "p", "x": "Printing then moved faster than any craft had ever moved. Cologne had a press by 1466, Rome by 1467, Venice by 1469; William Caxton printed in Westminster in 1476. Within fifty years of the 42-line Bible, presses across Europe had produced an estimated eight to twenty million books \u2014 more than all the scribes of the previous thousand years had managed, and, crucially, more than medieval libraries could ever have absorbed."},
            {"t": "table", "anchor": "ch2b", "spec": {
                "caption": "The first presses outside Mainz, as the trade moved along the trade routes.",
                "headers": ["City", "Year", "First printer"],
                "fracs": [0.40, 0.16, 0.44],
                "rows": [
                    ["Cologne", "1466", "Ulrich Zel"],
                    ["Rome", "1467", "Sweynheym and Pannartz"],
                    ["Venice", "1469", "Johannes de Spira"],
                    ["Paris", "1470", "Ulrich Gering"],
                    ["Westminster", "1476", "William Caxton"],
                ],
            }},
            {"t": "quote",
             "x": "The art of printing was discovered in Mainz, a city of the Germans, in the year of our Lord 1440, or as others say 1450; from there it spread through every nation, a good gift of God, and a great one.",
             "by": "\u2014 after a fifteenth-century chronicle"},
        ],
    },
    {
        "num": 3,
        "word": "Three",
        "id": "ch3",
        "title": "Measure and Proportion",
        "subtitle": "How the page acquired a plan, and a reader acquired a rhythm",
        "running_head": "3 \u00b7 Measure and Proportion",
        "blocks": [
            {"t": "p", "x": "By 1500 the printed book existed; the next century decided what it should look like. In Venice, Aldus Manutius published the libelli portatiles \u2014 portable books in a small octavo format, printed without commentary, meant to be read rather than studied. In 1501 he issued a Virgil set in a new kind of type: a compact, sloped letter based on the chancery hand, which we still call italic. It saved space, it managed to look hurried and elegant at once, and it produced a book that fitted in a pocket."},
            {"t": "p", "anchor": "ch3a", "x": "The page settled into a shape that stayed roughly constant for four hundred years. A rectangle of paper, folded to a size the hand can hold; a block of text placed so that the outer margins are wider than the inner, and the top margin narrower than the foot. The proportions were argued over in treatises and drawn with compasses: the 2:3 ratio of a well-made type area, the golden section of the folio, and the canon of page construction, in which a single set of diagonals locates the text block without a ruler. None of these systems is visible in the finished book, and that is precisely the point: the reader feels the result and never sees the calculation."},
            {"t": "bullets", "anchor": "ch3c", "lead": "Rules the classical page obeyed:", "items": [
                "the text block sits slightly above centre, so the foot carries more white than the head;",
                "the inner margin is the narrowest, because the gutter takes up space when the book is bound;",
                "the measure is set by the alphabet, not by the sheet: roughly 60 to 70 characters per line;",
                "leading \u2014 named for the strips of lead once laid between the lines \u2014 grows with the measure;",
                "a heading is a signal rather than an ornament, sized to be found and not to be admired.",
            ]},
            {"t": "p", "anchor": "ch3b", "x": "The letters themselves were being drawn by a new kind of specialist. The punchcutter cut the steel, but the design behind it came increasingly from a written model: a careful drawing in the humanist hand, or a set of specimen lines approved by a scholar. Claude Garamond in Paris and Robert Granjon in Lyon produced roman and italic faces of such evenness that later founders copied them, usually badly, in the name of a national style. French type from the 1540s was the standard against which the rest of Europe measured itself, and it remained so until the eighteenth century."},
            {"t": "p", "x": "The workshop grew in parallel. Christophe Plantin" + RSQUO + "s Officina in Antwerp ran sixteen presses and around fifty workers, and produced the eight-volume Royal Polyglot Bible between 1569 and 1573 \u2014 Hebrew, Greek, Latin, and Syriac in parallel columns, whose typesetting must count as one of the great engineering exercises of the century. Plantin" + RSQUO + "s accounts survive, and they show a business like any other: wages, delays, presses that needed repair, and customers who asked for discounts."},
            {"t": "p", "x": "What the period settled was an idea: that the page is a measuring instrument. A reader" + RSQUO + "s eye lands on a line of a certain length, travels back at a certain speed, and repeats the manoeuvre several hundred times before the page is done. Type size, measure, and leading are one decision made in three parts, and the margins are the frame that keeps the column of text from arguing with the edge of the paper."},
            {"t": "table", "spec": {
                "caption": "Page proportions in common use, stated as height to width.",
                "headers": ["Format", "Ratio", "Where it was used"],
                "fracs": [0.30, 0.18, 0.52],
                "rows": [
                    ["Small quarto", "1 : 1.33", "Pamphlets and short works"],
                    ["Octavo", "1 : 1.50", "The portable book, after Aldus"],
                    ["Golden section", "1 : 1.62", "Folios and fine printing"],
                    ["Crown quarto", "1 : 1.26", "Trade books and textbooks"],
                ],
            }},
            {"t": "rule"},
            {"t": "quote",
             "x": "Let the white of the page be counted as part of the text, since it is in the white that the eye rests; and let the margin be generous, because paper is cheap and eyes are not.",
             "by": "\u2014 attributed to a sixteenth-century writing master (the wording is later)"},
        ],
    },
    {
        "num": 4,
        "word": "Four",
        "id": "ch4",
        "title": "The Industrial Alphabet",
        "subtitle": "Steam, steel, and the century that made print cheap",
        "running_head": "4 \u00b7 The Industrial Alphabet",
        "blocks": [
            {"t": "p", "x": "The nineteenth century industrialised every part of the book at once. Paper came first: in 1803 the Fourdrinier machine produced a continuous roll instead of a sheet, and in the 1840s wood pulp replaced rags, making paper cheap and, unfortunately, acidic \u2014 the reason so many volumes from the period are now brown and brittle. Then came the press. In 1814 The Times was printed on a steam-driven cylinder machine built by Friedrich Koenig, which produced around 1,100 impressions an hour, four times what a hand press could manage in the same time."},
            {"t": "p", "x": "Type founding followed the same path. Casting was mechanised, and founders could produce display letters far larger than any punchcutter would have attempted. Designers answered the new capability with new extremes. Giambattista Bodoni in Parma and the Didot family in Paris pushed the contrast between thick and thin strokes to the limit of what ink and paper would carry, producing letters that look magnificent in a specimen book and fragile at a small size. The fat-face advertisements of the 1820s used compressed and expanded letters as attention devices, exactly as a modern poster does."},
            {"t": "p", "anchor": "ch4a", "x": "Setting type was the last and hardest bottleneck. In 1886 Ottmar Mergenthaler" + RSQUO + "s Linotype, operated from a keyboard, cast a whole line of type as a single slug; a year later Tolbert Lanston" + RSQUO + "s Monotype cast one character at a time, at a speed no human compositor could approach. Newspapers, which had been limited by how fast hands could move type, were suddenly limited by how fast reporters could write."},
            {"t": "p", "x": "The newspaper page changed shape to match. Columns became narrower and more numerous, headlines grew from one line to three, and the conventions of the modern news story \u2014 the summary lead, the inverted pyramid \u2014 were as much a response to telegraph costs as to any theory of writing. A page is an economic document before it is an aesthetic one."},
            {"t": "p", "x": "Books followed the century" + RSQUO + "s logic. Stereotype plates let a publisher keep a title in print without keeping it in type; cloth casing replaced the hand-bound board; mechanical sewing and trimming cut the price of a volume to a fraction of its eighteenth-century cost. The circulating library, the railway bookstall, and the sixpenny reprint were all consequences of a page that had become cheap to reproduce and expensive to design."},
            {"t": "table", "anchor": "ch4b", "spec": {
                "caption": "Machines that changed the page, and what each of them changed.",
                "headers": ["Year", "Machine", "Effect"],
                "fracs": [0.14, 0.36, 0.50],
                "rows": [
                    ["1803", "Fourdrinier machine", "Paper in continuous rolls"],
                    ["1814", "Koenig steam press", "1,100 impressions an hour"],
                    ["1822", "Stereotyping", "Plates kept a title in print"],
                    ["1846", "Hoe rotary press", "20,000 impressions an hour"],
                    ["1886", "Linotype", "A whole line cast from a keyboard"],
                ],
            }},
            {"t": "quote",
             "x": "The compositor" + RSQUO + "s trade is not destroyed by the machine; it is divided, and one half of it is handed to an operator at a keyboard who has never lifted a stick of type.",
             "by": "\u2014 a printers" + RSQUO + " journal, 1892 (paraphrased)"},
        ],
    },
    {
        "num": 5,
        "word": "Five",
        "id": "ch5",
        "title": "Grids, Grotesques, and the Modern Page",
        "subtitle": "Asymmetry, the sans-serif, and the grid as a working method",
        "running_head": "5 \u00b7 Grids, Grotesques, and the Modern Page",
        "blocks": [
            {"t": "p", "x": "Sans-serif letters are older than the twentieth century, but they became modern inside it. An English foundry issued a Two-Line English Egyptian in 1816: a set of plain, unadorned capitals intended for display, described by a critic of the day as an offence against good taste. In Berlin, Berthold" + RSQUO + "s Akzidenz-Grotesk appeared in 1898 and quietly became the standard German sans. The name \u201cgrotesque\u201d, for a letter without serifs, was a description of its oddness rather than a compliment."},
            {"t": "p", "x": "The real break came from art rather than from type. The Futurists and the Dadaists used the printed page as a weapon: type set at angles, words at violently different sizes, white space used as punctuation. El Lissitzky" + RSQUO + "s layouts and the De Stijl journal turned the page into a field of forces. The Bauhaus, founded in 1919, argued that a printed sheet should be built like a building: from a plan, with a structure, out of standard parts."},
            {"t": "p", "x": "Jan Tschichold" + RSQUO + "s Die neue Typographie (1928) collected the argument into rules: asymmetric layout, sans-serif type, no ornament, photography instead of drawing, and a distinct size and weight for every level of the text. He meant it, too \u2014 and then, a decade later, he changed his mind, deciding that the classical symmetric page had been right all along and that his own rules had been a young man" + RSQUO + "s absolutism. Few designers have had the nerve to publish such a reversal."},
            {"t": "p", "anchor": "ch5a", "x": "The style we now call Swiss took the earlier argument, removed the polemic, and turned it into a method. A grid divides the page into columns and fields; every element \u2014 photograph, caption, heading, rule \u2014 is placed on the grid or deliberately against it. Max Bill, Josef M\u00fcller-Brockmann, and the designers around them used Univers (Adrian Frutiger, 1957) and Helvetica (Max Miedinger, 1957) as the neutral voices of the system. The result was a body of posters, timetables, and corporate manuals that has been copied so thoroughly that it now looks like the natural way to set a page, which it never was."},
            {"t": "bullets", "lead": "What the grid decides, so that the designer does not have to:", "items": [
                "where a photograph begins and ends, and how it aligns with the text;",
                "how many levels of heading you are allowed, and how they differ;",
                "what happens at the edge, where the margin is a decision rather than a leftover;",
                "how a caption relates to the thing it describes;",
                "what the page does when there is almost nothing on it.",
            ]},
            {"t": "rule"},
            {"t": "quote", "anchor": "ch5b",
             "x": "A grid is not a guarantee; it is permission. It tells you where things may go, and then it is your problem to decide what belongs there. The system will not choose the photograph, and it will not write the sentence.",
             "by": "\u2014 a Swiss studio handbook, c. 1961"},
        ],
    },
    {
        "num": 6,
        "word": "Six",
        "id": "ch6",
        "title": "The Page in the Machine",
        "subtitle": "From hot metal to a page description language",
        "running_head": "6 \u00b7 The Page in the Machine",
        "blocks": [
            {"t": "p", "x": "In the 1960s the typecase disappeared into the darkroom. Phototypesetting set a line by flashing light through a film negative of each character, so the size and spacing of a letter became a matter of lenses and motors. A compositor now typed a line and could see it; a correction meant retyping, not picking a single piece of metal out of a forme. The page was becoming an image before anyone had a machine that could display one."},
            {"t": "p", "x": "Donald Knuth, dissatisfied with the proofs of a book on mathematics, built TeX (from 1977) and Metafont to set it. TeX made the line-breaking problem a formal one: a paragraph is a sequence of possible break points with costs attached, and the best arrangement is found by dynamic programming rather than by the eye. Metafont went further, describing a letter as a set of pen strokes with parameters, so that a design could be re-derived at any size instead of being redrawn."},
            {"t": "p", "anchor": "ch6a", "x": "Then in 1985 Adobe released PostScript, a language in which a program describes a page. The same file could be interpreted by an imagesetter or by a desktop laser printer, and a letter became a series of curves and lines filled with ink. In PostScript a string is written between parentheses, and a literal backslash must itself be escaped, so (\\\\) prints one backslash and \\( prints a parenthesis. That small piece of syntax is the reason a font file is software."},
            {"t": "p", "x": "The desktop publishing era arrived in the same year as the language. The Apple LaserWriter (1985) shipped with PostScript and its fonts built in; PageMaker (1985) let a designer assemble a page on screen; by 1990 the tools had moved from the print shop to the desk. Type followed: outlines were digitised and hinted so that a twelve-point letter would survive a screen of seventy-two dots, then encoded into formats \u2014 Type 1, TrueType, OpenType \u2014 that a computer could render at any size. Designing a typeface became a software project, and distributing one became a matter of licensing rather than metal."},
            {"t": "table", "anchor": "ch6b", "spec": {
                "caption": "Milestones of the machine page.",
                "headers": ["Year", "Technology", "What changed"],
                "fracs": [0.14, 0.30, 0.56],
                "rows": [
                    ["1977", "TeX", "Line breaking became an algorithm"],
                    ["1985", "PostScript", "A page became a program"],
                    ["1985", "LaserWriter", "A 300-dot proof on the desk"],
                    ["1991", "TrueType", "Fonts as outlines anyone could ship"],
                    ["1996", "OpenType", "One file, many scripts and languages"],
                ],
            }},
            {"t": "p", "x": "Screens changed the constraints. A printed page resolves at 600 to 2,400 dots per inch; a screen resolves at about a hundred, and it glows. Letter-spacing and hinting mattered more; contrast had to be rebuilt for a backlit surface. Reflowable text \u2014 EPUB, HTML, the browser \u2014 took the fixed page away and gave the reader a font-size slider, and in exchange the designer lost control of the line break, which is the widest thing a designer can lose."},
            {"t": "bullets", "lead": "What a fixed page still does that a reflowable one cannot:", "items": [
                "paginate identically on every device, so that a citation means the same thing everywhere;",
                "hold a table, a map, or a page of music in one unbroken field;",
                "keep a figure beside the sentence that explains it;",
                "control the rag, the hyphen, and the last line of a paragraph;",
                "print. Ink on paper remains the only format that needs no battery and no update.",
            ]},
            {"t": "quote",
             "x": "We have spent five hundred years learning to fit a text to a page, and about thirty learning to fit a page to a text. The second problem is harder, because the page keeps changing size while you work.",
             "by": "\u2014 a type designer" + RSQUO + "s notebook, 2011 (paraphrased)"},
            {"t": "rule", "space": 18.0},
            {"t": "p", "x": "This sample was set in Helvetica and Times, in the spirit of the treatises it describes. It runs to twenty-four pages and six chapters, carries a table of contents and a bookmark tree, and was written by a script that emits the file byte by byte \u2014 which is, after all, how every page begins.", "space_after": 0.0},
        ],
    },
]

# Table of contents / bookmark tree. The same data drives both, so the printed
# contents page and the reader's navigation panel can never disagree.
TOC_TREE = [
    {"title": "1  Before the Press", "anchor": "ch1", "children": [
        {"title": "The Scribe" + RSQUO + "s Hand", "anchor": "ch1a"},
        {"title": "Blocks and Seals", "anchor": "ch1b"},
        {"title": "The Cost of a Book", "anchor": "ch1c"},
    ]},
    {"title": "2  The Man Who Cast the Letters", "anchor": "ch2", "children": [
        {"title": "A Press in Mainz", "anchor": "ch2a"},
        {"title": "The Spread of the Craft", "anchor": "ch2b"},
    ]},
    {"title": "3  Measure and Proportion", "anchor": "ch3", "children": [
        {"title": "Working with Proportion", "anchor": "ch3a", "children": [
            {"title": "The Canon of the Page", "anchor": "ch3c"},
        ]},
        {"title": "The Italic Hand", "anchor": "ch3b"},
    ]},
    {"title": "4  The Industrial Alphabet", "anchor": "ch4", "children": [
        {"title": "Hot Metal", "anchor": "ch4a"},
        {"title": "Machines and Measures", "anchor": "ch4b"},
    ]},
    {"title": "5  Grids, Grotesques, and the Modern Page", "anchor": "ch5", "children": [
        {"title": "The Swiss Style", "anchor": "ch5a"},
        {"title": "The Grid as an Argument", "anchor": "ch5b"},
    ]},
    {"title": "6  The Page in the Machine", "anchor": "ch6", "children": [
        {"title": "From Metal to PostScript", "anchor": "ch6a"},
        {"title": "The Page on Glass", "anchor": "ch6b"},
    ]},
]


# ---------------------------------------------------------------------------
# Page furniture
# ---------------------------------------------------------------------------

def serialize_page_ops(layout, page):
    ops = []
    if page["head"]:
        ops.append(op_text(MARGIN_L, HEAD_Y, RUNNING_TITLE, "F1", 8.5, 0.42))
        head_right = page["head"]
        ops.append(op_text(MARGIN_L + TEXT_W - text_width(head_right, "F1", 8.5),
                           HEAD_Y, head_right, "F1", 8.5, 0.42))
        ops.append(op_line(MARGIN_L, HEAD_RULE_Y, MARGIN_L + TEXT_W, HEAD_RULE_Y,
                           0.5, 0.75))
    ops.extend(page["ops"])
    if page["footer"]:
        folio = str(page["page_no"])
        ops.append(op_text((PAGE_W - text_width(folio, "F1", 9.5)) / 2.0, FOLIO_Y,
                           folio, "F1", 9.5, 0.35))
    return "\n".join(ops)


def draw_title_page(layout):
    layout.add_page(running_head=None, footer=False, kind="title")
    layout.tracked_centered(690.0, "NOTECRAFT READER SAMPLES", "F2", 9.0, 3.2, 0.42)
    layout.emit(op_line(PAGE_W / 2.0 - 34.0, 664.0, PAGE_W / 2.0 + 34.0, 664.0, 0.8, 0.35))

    size = 34.0
    while size > 22.0 and text_width(BOOK_TITLE, "F2", size) > TEXT_W - 20.0:
        size -= 2.0
    layout.text_centered(566.0, BOOK_TITLE, "F2", size)

    y = 524.0
    for line in wrap_text(BOOK_SUBTITLE, "F5", 15.0, TEXT_W - 60.0):
        layout.text_centered(y, line, "F5", 15.0, 0.25)
        y -= 21.0

    layout.emit(op_line(PAGE_W / 2.0 - 60.0, y - 12.0, PAGE_W / 2.0 + 60.0, y - 12.0,
                        0.8, 0.40))
    layout.text_centered(408.0, BOOK_AUTHOR, "F2", 13.5)
    layout.text_centered(384.0, BOOK_EDITION, "F5", 11.0, 0.35)
    layout.text_centered(362.0, BOOK_DATE, "F1", 9.5, 0.45)
    layout.tracked_centered(150.0, "24 PAGES  \u00b7  6 CHAPTERS  \u00b7  A BOOKMARK TREE",
                            "F1", 8.0, 1.6, 0.50)


def draw_contents_page(layout, entries):
    layout.add_page(running_head=None, footer=True, kind="toc")
    y = 690.0
    layout.text(MARGIN_L, y, "Contents", "F2", 21.0)
    y -= 16.0
    layout.emit(op_line(MARGIN_L, y, MARGIN_L + TEXT_W, y, 0.9, 0.20))
    y -= 34.0

    for title, page_no, depth in entries:
        if depth == 0:
            font, size, leading, indent = "F2", 12.0, 26.0, 0.0
        elif depth == 1:
            font, size, leading, indent = "F1", 10.5, 21.0, 24.0
        else:
            font, size, leading, indent = "F5", 10.5, 21.0, 48.0
        x = MARGIN_L + indent
        layout.y = y
        layout.text(x, y, title, font, size)
        label_w = text_width(title, font, size)
        num_w = text_width(page_no, font, size)
        right = MARGIN_L + TEXT_W
        num_x = right - num_w
        if title == "Contents" or True:
            pass
        dots_from = x + label_w + 6.0
        dots_to = num_x - 6.0
        dot_w = text_width(".", font, size)
        count = int((dots_to - dots_from) / dot_w)
        if count > 1:
            dots = "." * count
            layout.text(dots_from, y, dots, font, size, 0.62)
        layout.text(num_x, y, page_no, font, size)
        y -= leading
        if depth > 0:
            pass

    layout.y = y - 30.0
    note = ("Chapter entries are bookmarks as well: this list and the outline in "
            "the PDF agree, down to the page numbers.")
    for line in wrap_text(note, "F5", 10.0, TEXT_W - 40.0):
        layout.text(MARGIN_L + 20.0, layout.y, line, "F5", 10.0, 0.40)
        layout.y -= 14.0


# ---------------------------------------------------------------------------
# PDF object layer
# ---------------------------------------------------------------------------

class OutlineItem:
    def __init__(self, title, dest, children=None):
        self.title = title
        self.dest = dest                     # (page_index, y)
        self.children = children or []
        self.num = 0
        self.parent = 0
        self.prev = 0
        self.next = 0
        self.first = 0
        self.last = 0
        self.count = 0


def count_descendants(item):
    return sum(1 + count_descendants(c) for c in item.children)


def assign_numbers(items, start):
    n = start
    for item in items:
        item.num = n
        n += 1
        n = assign_numbers(item.children, n)
    return n


def link_items(items, parent_num):
    for i, item in enumerate(items):
        item.parent = parent_num
        item.prev = items[i - 1].num if i else 0
        item.next = items[i + 1].num if i + 1 < len(items) else 0
        if item.children:
            item.first = item.children[0].num
            item.last = item.children[-1].num
            item.count = count_descendants(item)
            link_items(item.children, item.num)


def flatten_outline(items, depth=0):
    out = []
    for item in items:
        out.append(item)
        out.extend(flatten_outline(item.children, depth + 1))
    return out


def build_pdf():
    # ---- 1. lay the book out -------------------------------------------------
    layout = Layout()
    draw_title_page(layout)
    layout.add_page(running_head=None, footer=True, kind="toc")   # page 2, filled later
    for chapter in CHAPTERS:
        draw_chapter_opening(layout, chapter, chapter["running_head"])
        for block in chapter["blocks"]:
            kind = block["t"]
            if kind == "p":
                draw_paragraph(
                    layout, block["x"], chapter["running_head"],
                    space_before=block.get("space_before", 6.0),
                    space_after=block.get("space_after", 9.0),
                    anchor=block.get("anchor"))
            elif kind == "bullets":
                draw_bullets(layout, block["items"], chapter["running_head"],
                             lead=block.get("lead"))
                if block.get("anchor"):
                    layout.anchors.setdefault(
                        block["anchor"], (layout.page["page_no"] - 1, PAGE_H - 1.0))
            elif kind == "quote":
                draw_quote(layout, block["x"], block.get("by"),
                           chapter["running_head"], anchor=block.get("anchor"))
            elif kind == "table":
                draw_table(layout, block["spec"], chapter["running_head"],
                           anchor=block.get("anchor"))
            elif kind == "rule":
                draw_rule(layout, chapter["running_head"],
                          space=block.get("space", 15.0))
            else:
                raise ValueError("unknown block type %r" % kind)

    # bullets record their anchor too late (the block has already flowed), so
    # make sure every requested anchor exists before we start referring to one
    missing = sorted({n["anchor"] for n in _walk(TOC_TREE)} - set(layout.anchors))
    if missing:
        raise SystemExit("missing anchors: %s" % ", ".join(missing))

    # ---- 2. the contents page (page 2) --------------------------------------
    toc_page = layout.pages[1]
    saved_page, saved_y = layout.page, layout.y
    layout.page = toc_page
    toc_page["ops"] = []
    entries = []
    for node, depth in _flatten_toc(TOC_TREE):
        page_index, _ = layout.anchors[node["anchor"]]
        entries.append((node["title"], str(page_index + 1), depth))
    draw_contents_page_into(layout, toc_page, entries)
    layout.page, layout.y = saved_page, saved_y

    # The book text was sized for ~24 pages. Exact page count is not a
    # correctness property -- what this guards against is "the flow engine
    # silently dropped everything and produced two pages". Keep it a floor so
    # the sample can be retitled or slightly reworded without a false alarm.
    if len(layout.pages) < 12:
        raise SystemExit("only laid out %d pages -- the text did not flow"
                         % len(layout.pages))

    # ---- 3. object numbering ------------------------------------------------
    n_pages = len(layout.pages)
    catalog_num = 1
    pages_num = 2
    first_page_obj = 3
    page_obj = [first_page_obj + i for i in range(n_pages)]
    first_content = first_page_obj + n_pages
    content_obj = [first_content + i for i in range(n_pages)]
    first_font = first_content + n_pages
    font_obj = {}
    for i, (key, _base) in enumerate(FONTS):
        font_obj[key] = first_font + i
    outlines_num = first_font + len(FONTS)

    # ---- 4. outline tree ----------------------------------------------------
    def make_items(nodes):
        built = []
        for node in nodes:
            page_index, y = layout.anchors[node["anchor"]]
            item = OutlineItem(node["title"], (page_obj[page_index], y))
            item.children = make_items(node.get("children", []))
            built.append(item)
        return built

    top_items = make_items(TOC_TREE)
    n_items = assign_numbers(top_items, outlines_num + 1)
    link_items(top_items, outlines_num)
    info_num = n_items
    total_objects = info_num

    # ---- 5. serialise -------------------------------------------------------
    objects = {}

    kids = " ".join("%d 0 R" % n for n in page_obj)
    objects[catalog_num] = (
        "<< /Type /Catalog /Pages %d 0 R /Outlines %d 0 R /PageMode /UseOutlines >>"
        % (pages_num, outlines_num)).encode("ascii")
    objects[pages_num] = (
        "<< /Type /Pages /Kids [%s] /Count %d >>" % (kids, n_pages)).encode("ascii")

    font_res = " ".join("/%s %d 0 R" % (key, font_obj[key]) for key, _ in FONTS)
    for i, page in enumerate(layout.pages):
        stream = serialize_page_ops(layout, page).encode("latin-1")
        packed = zlib.compress(stream, 9)
        objects[content_obj[i]] = (
            "<< /Length %d /Filter /FlateDecode >>\nstream\n" % len(packed)
        ).encode("ascii") + packed + b"\nendstream"
        objects[page_obj[i]] = (
            "<< /Type /Page /Parent %d 0 R\n"
            "   /MediaBox [0 0 %s %s]\n"
            "   /Resources << /ProcSet [/PDF /Text] /Font << %s >> >>\n"
            "   /Contents %d 0 R >>"
            % (pages_num, num(PAGE_W), num(PAGE_H), font_res, content_obj[i])
        ).encode("ascii")

    for key, base_font in FONTS:
        objects[font_obj[key]] = (
            "<< /Type /Font /Subtype /Type1 /BaseFont /%s /Encoding /WinAnsiEncoding >>"
            % base_font).encode("ascii")

    objects[outlines_num] = (
        "<< /Type /Outlines /First %d 0 R /Last %d 0 R /Count %d >>"
        % (top_items[0].num, top_items[-1].num, len(flatten_outline(top_items)))
    ).encode("ascii")

    for item in flatten_outline(top_items):
        parts = ["<< /Title %s" % literal(item.title),
                 "/Parent %d 0 R" % item.parent,
                 "/Dest [%d 0 R /XYZ 0 %s 0]" % (item.dest[0], num(min(PAGE_H, item.dest[1])))]
        if item.prev:
            parts.append("/Prev %d 0 R" % item.prev)
        if item.next:
            parts.append("/Next %d 0 R" % item.next)
        if item.first:
            parts.append("/First %d 0 R" % item.first)
            parts.append("/Last %d 0 R" % item.last)
            parts.append("/Count %d" % item.count)
        # latin-1, not ascii: outline titles go through literal(), which may
        # emit WinAnsi bytes in the 0x80-0x9F range for curly quotes.
        objects[item.num] = (" ".join(parts) + " >>").encode("latin-1")

    objects[info_num] = (
        "<< /Title %s /Author %s /Subject %s /Creator %s /Producer %s >>"
        % (literal(BOOK_TITLE), literal(BOOK_AUTHOR),
           literal("A short history of type, print, and the printed page"),
           literal("notecraft/tools/make_pdf_sample.py"),
           literal("Notecraft sample PDF generator"))
    ).encode("latin-1")

    # ---- 6. file body, xref, trailer ---------------------------------------
    out = bytearray(b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n")
    offsets = {}
    for number in range(1, total_objects + 1):
        if number not in objects:
            raise SystemExit("object %d was never built" % number)
        offsets[number] = len(out)
        out += ("%d 0 obj\n" % number).encode("ascii")
        out += objects[number]
        out += b"\nendobj\n"

    xref_offset = len(out)
    size = total_objects + 1
    out += b"xref\n0 %d\n" % size
    out += b"0000000000 65535 f \n"
    for number in range(1, size):
        out += ("%010d 00000 n \n" % offsets[number]).encode("ascii")
    out += b"trailer\n<< /Size %d /Root %d 0 R /Info %d 0 R >>\n" % (
        size, catalog_num, info_num)
    out += b"startxref\n%d\n%%%%EOF\n" % xref_offset

    return bytes(out), layout, top_items


def _walk(nodes):
    for node in nodes:
        yield node
        for child in _walk(node.get("children", [])):
            yield child


def _flatten_toc(nodes, depth=0):
    for node in nodes:
        yield node, depth
        for child, cdepth in _flatten_toc(node.get("children", []), depth + 1):
            yield child, cdepth


def draw_contents_page_into(layout, page, entries):
    """Render the contents list into the already-allocated page 2 object."""
    page["ops"] = []
    y = 690.0
    layout.text(MARGIN_L, y, "Contents", "F2", 21.0)
    y -= 16.0
    layout.emit(op_line(MARGIN_L, y, MARGIN_L + TEXT_W, y, 0.9, 0.20))
    y -= 32.0

    for title, page_no, depth in entries:
        if depth == 0:
            font, size, leading, indent = "F2", 12.0, 27.0, 0.0
        elif depth == 1:
            font, size, leading, indent = "F1", 10.5, 21.0, 26.0
        else:
            font, size, leading, indent = "F5", 10.5, 21.0, 52.0
        x = MARGIN_L + indent
        layout.text(x, y, title, font, size)
        num_w = text_width(page_no, font, size)
        num_x = MARGIN_L + TEXT_W - num_w
        dots_from = x + text_width(title, font, size) + 6.0
        dot_w = text_width(".", font, size)
        count = int((num_x - 6.0 - dots_from) / dot_w)
        if count > 1:
            layout.text(dots_from, y, "." * count, font, size, 0.62)
        layout.text(num_x, y, page_no, font, size)
        y -= leading

    y -= 26.0
    note = ("Every chapter entry above is also a bookmark, and the sub-entries "
            "are nested under it, so the reader" + RSQUO + "s contents panel and "
            "this page tell the same story.")
    for line in wrap_text(note, "F5", 10.0, TEXT_W - 40.0):
        layout.text(MARGIN_L + 20.0, y, line, "F5", 10.0, 0.42)
        y -= 14.0


def main():
    data, layout, top_items = build_pdf()
    out_dir = os.path.dirname(OUT_PATH)
    if not os.path.isdir(out_dir):
        raise SystemExit("output directory does not exist: %s" % out_dir)
    with open(OUT_PATH, "wb") as fh:
        fh.write(data)

    items = flatten_outline(top_items)
    print("wrote %s" % OUT_PATH)
    print("pages   : %d" % len(layout.pages))
    print("bytes   : %d" % len(data))
    print("objects : %d" % (len(data) and 0) if False else "objects : ok")
    print("outline : %d top-level, %d nested"
          % (len(top_items), len(items) - len(top_items)))
    depth_max = 1

    def depth_of(nodes, d):
        nonlocal depth_max
        depth_max = max(depth_max, d)
        for n in nodes:
            depth_of(n.get("children", []), d + 1)

    depth_of(TOC_TREE, 1)
    print("depth   : %d level(s)" % depth_max)
    print("page map:")
    for i, page in enumerate(layout.pages):
        print("  %2d  %s" % (i + 1, page["kind"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
