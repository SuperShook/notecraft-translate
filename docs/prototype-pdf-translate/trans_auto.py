# -*- coding: utf-8 -*-
"""自动版：版面模型分块 -> OCR 取原文 -> redaction 真删 -> 回填。

先用「原文当译文」，这样链路正确的话输出应该和输入几乎一样；
任何差异都能归因到链路本身（遮不干净 / 字号不适配 / 块漏检）。
"""
import sys, json
sys.path.insert(0, r'G:/OCRPDF/.tmp/site')
import numpy as np, pymupdf, onnxruntime as ort
from rapidocr import RapidOCR

SRC = r'G:/OCRPDF/.tmp/abtest/mixed_page.pdf'
OUT_PDF = r'G:/OCRPDF/.tmp/abtest/trans_auto.pdf'
OUT_PNG = r'G:/OCRPDF/.tmp/abtest/trans_auto.png'
BLOCKS_JSON = r'G:/OCRPDF/.tmp/abtest/trans_blocks.json'
FONT = 'china-s'
SIZE = 480
MEAN = np.array([0.485,0.456,0.406], np.float32)
STD = np.array([0.229,0.224,0.225], np.float32)
LBL = ['paragraph_title','image','text','number','abstract','content','figure_title','formula',
       'table','table_title','reference','doc_title','footnote','header','algorithm','footer',
       'seal','chart_title','chart','formula_number','header_image','footer_image','aside_text']
TEXT_KINDS = {'paragraph_title','text','abstract','content','figure_title',
              'table_title','reference','doc_title','footnote','aside_text','number'}

# ---------- 1. 版面分块 ----------
d = pymupdf.open(SRC)
pix = d[0].get_pixmap(dpi=200)
img = np.frombuffer(pix.samples, np.uint8).reshape(pix.height, pix.width, pix.n)[:,:,:3]
h, w = img.shape[:2]
ys = (np.arange(SIZE)*h/SIZE).astype(int); xs = (np.arange(SIZE)*w/SIZE).astype(int)
xin = ((img[ys][:,xs].astype(np.float32)/255.0 - MEAN)/STD).transpose(2,0,1)[None].astype(np.float32)
sf = np.array([[SIZE/float(h), SIZE/float(w)]], np.float32)
sess = ort.InferenceSession(r'G:/OCRPDF/flutter_ocr/assets/models/pp_doclayout_s.onnx',
                            providers=['CPUExecutionProvider'])
raw = np.asarray(sess.run(None, {'image': xin, 'scale_factor': sf})[0]).reshape(-1, 6)
raw = raw[raw[:,1] > 0.45]
blocks = []
for r in raw:
    cid = int(r[0])
    blocks.append({'kind': LBL[cid] if 0 <= cid < len(LBL) else '?',
                   'score': float(r[1]),
                   'bbox': [float(r[2]), float(r[3]), float(r[4]), float(r[5])]})

# ---------- 2. 文字块 OCR ----------
ocr = RapidOCR()
for b in blocks:
    if b['kind'] not in TEXT_KINDS:
        b['source'] = None
        continue
    x0, y0, x1, y1 = [int(v) for v in b['bbox']]
    x0 = max(0, x0); y0 = max(0, y0); x1 = min(w, x1); y1 = min(h, y1)
    if x1 <= x0 or y1 <= y0:
        b['source'] = ''
        continue
    crop = np.ascontiguousarray(img[y0:y1, x0:x1])
    res = ocr(crop)
    b['source'] = ' '.join(t for t in (res.txts or ()) if t) if res.txts else ''

with open(BLOCKS_JSON, 'w', encoding='utf-8') as f:
    json.dump(blocks, f, ensure_ascii=False, indent=1)
print('版面块 %d 个，其中文字块 %d 个：' % (len(blocks), sum(1 for b in blocks if b['source'] is not None)))
for b in blocks:
    print('  %-16s %.2f  %s' % (b['kind'], b['score'], (b.get('source') or '')[:38] if b['source'] is not None else '(非文字块, 保留)'))

# ---------- 3. redaction 真删原文字 ----------
S = 72.0/200.0
page = d[0]
pad = 2.5
for b in blocks:
    if b['source'] is None: continue
    x0, y0, x1, y1 = b['bbox']
    r = pymupdf.Rect(x0*S-pad, y0*S-pad, x1*S+pad, y1*S+pad)
    page.add_redact_annot(r)
page.apply_redactions(images=pymupdf.PDF_REDACT_IMAGE_NONE)

# ---------- 4. 回填（原文当译文，验证链路） ----------
def wrap(text, width, fs, font):
    out, cur = [], ''
    for ch in text:
        t = cur + ch
        if pymupdf.get_text_length(t, fontsize=fs, fontname=font) <= width:
            cur = t
        else:
            if cur: out.append(cur)
            cur = ch
    if cur: out.append(cur)
    return out

def fit(text, rect, font):
    lo, hi = 1.0, min(rect.height, 60.0)
    best = (lo, wrap(text, rect.width, lo, font))
    for _ in range(18):
        mid = (lo+hi)/2
        lines = wrap(text, rect.width, mid, font)
        if len(lines)*mid*1.25 <= rect.height:
            best = (mid, lines); lo = mid
        else:
            hi = mid
    return best

fo = pymupdf.Font(FONT)
tw = pymupdf.TextWriter(page.rect)
filled = 0
for b in blocks:
    en = b.get('source')
    if not en: continue
    x0, y0, x1, y1 = b['bbox']
    rect = pymupdf.Rect(x0*S, y0*S, x1*S, y1*S)
    fs, lines = fit(en, rect, FONT)
    for i, ln in enumerate(lines):
        base = rect.y0 + (i+1)*fs*1.25 - fs*0.25
        if base > rect.y1 + 1: break
        tw.append((rect.x0, base), ln, font=fo, fontsize=fs)
    filled += 1
tw.write_text(page, color=(0,0,0))
d.save(OUT_PDF)
pymupdf.open(OUT_PDF)[0].get_pixmap(dpi=150).save(OUT_PNG)
print()
print('回填 %d 块；产物 %s' % (filled, OUT_PDF))