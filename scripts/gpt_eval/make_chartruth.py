# -*- coding: utf-8 -*-
"""用本机字体把 *_truth.json 的逐行 bbox 展开成逐字 x（pt），存 *_chartruth.json。
判卷脚本只读 chartruth，不需要字体（macOS/Linux 也能判卷）。
用法：python scripts/gpt_eval/make_chartruth.py   （Windows 本机跑一次）"""
import os,sys,json
from PIL import ImageFont
ROOT=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
S=72.0/200.0
BOOKS=[('fixtures','F1'),('fixtures','F2'),('fixtures','F8b'),('fixtures','S1'),
       ('fixtures/padtest','PADZH'),('fixtures/padtest','PADEN')]
FONTS={'msyh.ttc':r'C:\Windows\Fonts\msyh.ttc','arial.ttf':r'C:\Windows\Fonts\arial.ttf'}
for sub,book in BOOKS:
    tf=os.path.join(ROOT,sub,book+'_truth.json')
    if not os.path.exists(tf):print('skip',book);continue
    T=json.load(open(tf,encoding='utf-8'))
    fontname=T.get('font','msyh.ttc')
    fp=FONTS.get(fontname,r'C:\Windows\Fonts\msyh.ttc')
    base=T.get('size',30)
    out=[]
    for b in T['pages'][0]['blocks']:
        for l in b['lines']:
            bw=l['bbox'][2]-l['bbox'][0]
            best=None;bd=1e9
            for sz in range(max(16,base-14),base+18,2):
                f=ImageFont.truetype(fp,sz)
                d=abs(f.getlength(l['text'])-bw)
                if d<bd:bd=d;best=f
            if bd>3:out.append({'text':l['text'],'x':None});continue
            x=float(l['bbox'][0]);xs=[]
            for ch in l['text']:xs.append(round(x*S,3));x+=best.getlength(ch)
            out.append({'text':l['text'],'x':xs,'bbox_pt':[round(v*S,2) for v in l['bbox']]})
    op=os.path.join(ROOT,sub,book+'_chartruth.json')
    json.dump({'book':book,'dpi':200,'lines':out},open(op,'w',encoding='utf-8'),ensure_ascii=False)
    ok=sum(1 for o in out if o['x'])
    print(book,'lines',len(out),'ok',ok)