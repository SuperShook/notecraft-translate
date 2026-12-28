# -*- coding: utf-8 -*-
"""看版面模型在这张合成页上能分出什么。"""
import sys, collections
sys.path.insert(0, r'G:/OCRPDF/.tmp/site')
import numpy as np, pymupdf, onnxruntime as ort
SIZE = 480
MEAN = np.array([0.485,0.456,0.406], np.float32); STD = np.array([0.229,0.224,0.225], np.float32)
LBL = ['paragraph_title','image','text','number','abstract','content','figure_title','formula',
       'table','table_title','reference','doc_title','footnote','header','algorithm','footer',
       'seal','chart_title','chart','formula_number','header_image','footer_image','aside_text']
d = pymupdf.open(r'G:/OCRPDF/.tmp/abtest/mixed_page.pdf')
pix = d[0].get_pixmap(dpi=200)
img = np.frombuffer(pix.samples, np.uint8).reshape(pix.height, pix.width, pix.n)[:,:,:3].astype(np.float32)/255.0
h, w = img.shape[:2]
ys = (np.arange(SIZE)*h/SIZE).astype(int); xs = (np.arange(SIZE)*w/SIZE).astype(int)
x = ((img[ys][:,xs] - MEAN)/STD).transpose(2,0,1)[None].astype(np.float32)
sf = np.array([[SIZE/float(h), SIZE/float(w)]], np.float32)
s = ort.InferenceSession(r'G:/OCRPDF/flutter_ocr/assets/models/pp_doclayout_s.onnx', providers=['CPUExecutionProvider'])
outs = s.run(None, {'image': x, 'scale_factor': sf})
arr = np.asarray(outs[0]).reshape(-1, 6)
keep = arr[arr[:,1] > 0.45]
keep = keep[np.argsort(keep[:,3])]
print('检出 %d 个块：' % len(keep))
for r in keep:
    cid = int(r[0]); lab = LBL[cid] if 0 <= cid < len(LBL) else '?'
    print('  %-16s score %.2f  [%.0f,%.0f,%.0f,%.0f]' % (lab, r[1], r[2], r[3], r[4], r[5]))
