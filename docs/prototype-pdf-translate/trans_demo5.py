# -*- coding: utf-8 -*-
"""翻译显示层原型 v4：自己断行 + 二分字号 + TextWriter 一次写入（不截断）。"""
import sys, json, math
sys.path.insert(0, r'G:/OCRPDF/.tmp/site')
import pymupdf

SCAN = r'G:/OCRPDF/.tmp/abtest/zh_scan_p10.pdf'
SPANS = r'G:/OCRPDF/.tmp/t11-validation/ZH_P10/micro-spans.json'
OUT_PDF = r'G:/OCRPDF/.tmp/abtest/trans_demo.pdf'
OUT_PNG = r'G:/OCRPDF/.tmp/abtest/trans_demo.png'
FONT = 'helv'

TRANS = {
 '• 42·癌症的分子基础(原书第三版)': '42  The Molecular Basis of Cancer (3rd ed.)',
 '酶，及下游的用于DNA修复、凋亡、检验点激活的蛋白机制。':
   'kinases and the downstream protein mechanisms used for DNA repair, apoptosis and checkpoint activation.',
 '4.4.1 DNA 损伤应答由感应和效应激酶介导传递':
   '4.4.1 The DNA damage response is mediated by sensor and effector kinases',
 'DNA损伤应答能被广泛的环境接触和药物作用所激活。在损伤应答中，一种重要的早期因子是感受DNA损伤':
   'The DNA damage response can be activated by a wide range of environmental exposures and drugs. '
   'During the damage response, an important early factor senses DNA damage.',
 '的分子感应器。DNA双螺旋上一个部位的扭曲可能是由于DNA加成物，或者嘧啶二聚体造成的，这些扭曲能激活感':
   'molecular sensors. A distortion at one site of the DNA double helix may be caused by a DNA adduct '
   'or a pyrimidine dimer, and these distortions can activate sensor',
}
def translate(t):
    if t in TRANS: return TRANS[t]
    seed = ('Stress response enzymes such as ATM, ATR and DNA-PK become self-phosphorylated '
            'and then phosphorylate many downstream proteins. ')
    return (seed * (1 + len(t) // 20))[: max(12, int(len(t) * 0.85))]

def wrap(text, width, fs):
    words = text.split(' ')
    lines, cur = [], ''
    for w in words:
        trial = (cur + ' ' + w).strip()
        if pymupdf.get_text_length(trial, fontsize=fs, fontname=FONT) <= width:
            cur = trial
        else:
            if cur: lines.append(cur)
            cur = w
    if cur: lines.append(cur)
    return lines

def fit(text, rect):
    """返回 (字号, 行列表)，最大字号且行数*行高 <= rect.height。"""
    lo, hi = 2.0, rect.height
    best = (2.0, wrap(text, rect.width, 2.0))
    for _ in range(16):
        mid = (lo + hi) / 2
        lines = wrap(text, rect.width, mid)
        need = len(lines) * mid * 1.28
        if need <= rect.height:
            best = (mid, lines); lo = mid
        else:
            hi = mid
    return best

rows = json.load(open(SPANS, encoding='utf-8'))[0]['spans']
S = 72.0 / 200.0
doc = pymupdf.open(SCAN)
page = doc[0]
FONTOBJ = pymupdf.Font(FONT)
tw = pymupdf.TextWriter(page.rect)
ok = 0; tiny = 0; minfs = 99.0
for r in rows:
    t = (r.get('text') or '').strip()
    b = r.get('bbox_px')
    if not t or not b or len(b) != 4: continue
    rect = pymupdf.Rect(b[0]*S, b[1]*S, b[2]*S, b[3]*S)
    if rect.width < 10 or rect.height < 5: continue
    page.draw_rect(rect, color=(1,1,1), fill=(1,1,1), overlay=True)
    en = translate(t)
    fs, lines = fit(en, rect)
    minfs = min(minfs, fs)
    if fs < 5.0: tiny += 1
    for i, ln in enumerate(lines):
        base = rect.y0 + (i + 1) * fs * 1.28 - fs * 0.28
        if base > rect.y1: break
        tw.append((rect.x0, base), ln, font=FONTOBJ, fontsize=fs)
    ok += 1

tw.write_text(page, color=(0,0,0))
doc.save(OUT_PDF)
pix = pymupdf.open(OUT_PDF)[0].get_pixmap(dpi=150)
pix.save(OUT_PNG)
print('写入 %d 块，字号<5pt 的 %d 块，最小字号 %.2fpt' % (ok, tiny, minfs))
print('PNG: %s' % OUT_PNG)
