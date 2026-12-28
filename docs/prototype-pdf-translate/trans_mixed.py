# -*- coding: utf-8 -*-
"""最终演示：图文混排页的翻译。只遮「文字块」，图块原样保留。"""
import sys
sys.path.insert(0, r'G:/OCRPDF/.tmp/site')
import pymupdf

SRC = r'G:/OCRPDF/.tmp/abtest/mixed_page.pdf'
OUT_PDF = r'G:/OCRPDF/.tmp/abtest/trans_mixed.pdf'
OUT_PNG = r'G:/OCRPDF/.tmp/abtest/trans_mixed.png'
FONT = 'helv'

# 版面模型给出的块（px @200dpi）+ 真实译文
S = 72.0 / 200.0
BLOCKS = [
    ('paragraph_title', [162,161,711,200],
     '3.2  DNA damage checkpoint'),
    ('text', [172,260,1648,466],
     'The DNA damage checkpoint is a signal transduction pathway that monitors the integrity of '
     'DNA and slows cell-cycle progression when damage occurs. When DNA is damaged, ATM and ATR '
     'kinases are recruited to the damage site and phosphorylate downstream Chk1 and Chk2. This '
     'process is called the DNA damage response (DDR) and is the core mechanism that maintains '
     'genomic stability.'),
    ('paragraph_title', [164,1365,536,1394],
     'Table 3-1  Major kinases and their substrates'),
    ('text', [154,1472,1338,1508],
     'Besides the pathway above, stabilization of p53 is another important output of the DDR, '
     'leading to cell-cycle arrest or apoptosis.'),
]

def wrap(text, width, fs):
    words, lines, cur = text.split(' '), [], ''
    for w in words:
        t = (cur + ' ' + w).strip()
        if pymupdf.get_text_length(t, fontsize=fs, fontname=FONT) <= width: cur = t
        else:
            if cur: lines.append(cur)
            cur = w
    if cur: lines.append(cur)
    return lines

def fit(text, rect):
    lo, hi = 2.0, rect.height
    best = (2.0, wrap(text, rect.width, 2.0))
    for _ in range(16):
        mid = (lo+hi)/2
        lines = wrap(text, rect.width, mid)
        if len(lines)*mid*1.28 <= rect.height: best = (mid, lines); lo = mid
        else: hi = mid
    return best

doc = pymupdf.open(SRC)
page = doc[0]
fo = pymupdf.Font(FONT)
tw = pymupdf.TextWriter(page.rect)

for kind, b, en in BLOCKS:
    rect = pymupdf.Rect(b[0]*S, b[1]*S, b[2]*S, b[3]*S)
    page.draw_rect(rect, color=(1,1,1), fill=(1,1,1), overlay=True)
    fs, lines = fit(en, rect)
    for i, ln in enumerate(lines):
        base = rect.y0 + (i+1)*fs*1.28 - fs*0.28
        if base > rect.y1: break
        tw.append((rect.x0, base), ln, font=fo, fontsize=fs)

tw.write_text(page, color=(0,0,0))
doc.save(OUT_PDF)
pix = pymupdf.open(OUT_PDF)[0].get_pixmap(dpi=150)
pix.save(OUT_PNG)
print('翻译了 %d 个文字块；图块未动。' % len(BLOCKS))
print('PNG: %s' % OUT_PNG)
