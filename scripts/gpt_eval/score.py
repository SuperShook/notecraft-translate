#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""OCRPDF 文字层判卷（自洽，克隆仓库即可跑）。

三个子命令：

  fakebook  --pdf <产物.pdf> --book F1|F2|F8b|S1|PADZH|PADEN
      用 fixtures/<book>_chartruth.json（逐字 x，pt，已入库，不需要本机字体）
      量绝对逐字误差：中位/p90/行首/行尾；并检查全文逐字一致、行数/span 数。

  grid      --pdf <产物.pdf> [--pages 51]
      中文真书（cancer）判卷：直接从页面光栅拟合字网格（不依赖任何文字层参照，
      Adobe 层不算真值）。网格法已在 F1 假书上与逐字真值交叉验证（误差吻合 <0.1pt）。
      输出：可测行数、逐字层-网格误差中位、行尾中位、行尾>2px 行数。

  english   --pdf <产物.pdf> --orig <roskin50_orig.pdf> [--pages 50]
      英文书判卷：对 Adobe 原生排版层逐字比 x。英文出版物的原生文字层是排版数据，
      可信；此命令只用于英文书，中文书禁用（中文 Adobe 层是早期 OCR，不可信）。

依赖：pip install pymupdf numpy   （fakebook 子命令只需 pymupdf）
"""
import argparse, json, os, re, sys, statistics as st, difflib
import pymupdf

ROOT=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

def norm(s): return re.sub(r'[\s\u3000]','',s)

def norm_chars(chars):
    # SequenceMatcher indices must address the same sequence as coordinates.
    # Removing spaces from text while keeping their coordinates shifted every
    # subsequent measurement (and hid the actual proportional-width defect).
    return [(c, x) for c, x in chars if norm(c)]

def lines_of(pdf, page=0, min_chars=1):
    d=pdf[page] if isinstance(page,int) else page
    out=[]
    for b in d.get_text('rawdict')['blocks']:
        for l in b.get('lines',[]):
            cc=[(c['c'],c['bbox'][0]) for sp in l['spans'] for c in sp['chars']]
            if len(cc)>=min_chars: out.append((''.join(x[0] for x in cc),cc))
    return out

def structure(pdf):
    nl=ns=0
    for p in pdf:
        for b in p.get_text('dict')['blocks']:
            for l in b.get('lines',[]):
                nl+=1; ns+=len(l['spans'])
    return nl,ns

def cmd_fakebook(a):
    tp=os.path.join(ROOT,'fixtures',a.book+'_chartruth.json')
    if not os.path.exists(tp):
        tp=os.path.join(ROOT,'fixtures','padtest',a.book+'_chartruth.json')
    if not os.path.exists(tp):
        tp=os.path.join(ROOT,'fixtures','latin-spacing',a.book+'_chartruth.json')
    with open(tp,encoding='utf-8') as source:
        T=json.load(source)
    truth=[l for l in T['lines'] if l['x']]
    d=pymupdf.open(a.pdf); p=d[0]; P=lines_of(d)
    e=[];h=[];tl=[];m=0
    for t in truth:
        key=norm(t['text'])
        reference=norm_chars(zip(t['text'], t['x']))
        best=None;bs=-1
        for ot,px in P:
            r=difflib.SequenceMatcher(None,key,norm(ot),autojunk=False).ratio()
            if r>bs:bs=r;best=px
        if best is None or bs<0.6: continue
        best=norm_chars(best)
        m+=1
        sm=difflib.SequenceMatcher(None,key,''.join(c[0] for c in best),autojunk=False)
        for i,j,k in sm.get_matching_blocks():
            for q in range(k):
                if j+q<len(best) and i+q<len(reference):
                    v=abs(reference[i+q][1]-best[j+q][1]); e.append(v)
                    if i+q<3: h.append(v)
                    if i+q>=len(reference)-3: tl.append(v)
    nl,ns=structure(d)
    print('fakebook %s: 匹配行=%d/%d 行=%d span=%d 文本长=%d'%(a.book,m,len(truth),nl,ns,len(p.get_text())))
    if e:
        print('  逐字误差(pt): 中位=%.2f p90=%.2f 行首=%.2f 行尾=%.2f n=%d'%(
            st.median(e),sorted(e)[int(len(e)*.9)],st.median(h),st.median(tl),len(e)))
    if a.baseline:
        b=norm(pymupdf.open(a.baseline)[0].get_text())
        print('  与基线全文一致 = %s'%(b==norm(p.get_text())))

def cmd_grid(a):
    import numpy as np
    d=pymupdf.open(a.pdf)
    errs=[];tails=[];S=200.0/72.0
    for pi in range(min(a.pages,d.page_count)):
        p=d[pi];pix=p.get_pixmap(dpi=200)
        img=np.frombuffer(pix.samples,np.uint8).reshape(pix.height,pix.width,pix.n)[:,:,:3].astype(np.int32)
        gray=(img[:,:,0]*299+img[:,:,1]*587+img[:,:,2]*114)//1000
        ink=gray<150
        for b in p.get_text('dict')['blocks']:
            for ln in b.get('lines',[]):
                t=''.join(x['text'] for x in ln['spans']).strip()
                if len(t)<12: continue
                if not all(0x3400<=ord(c)<=0x9FFF or 0x3001<=ord(c)<=0x303F or 0xFF01<=ord(c)<=0xFF60 for c in t): continue
                bb=ln['bbox']
                x0,x1,y0,y1=bb[0]*S,bb[2]*S,bb[1]*S,bb[3]*S
                n=len(t);pitch0=(x1-x0)/n
                if pitch0<8: continue
                band=ink[max(0,int(y0)-2):min(pix.height,int(y1)+2),:]
                col=band.any(axis=0)
                gaps=[];run=None
                for x in range(max(0,int(x0-pitch0)),min(pix.width,int(x1+pitch0))):
                    if not col[x]:
                        if run is None: run=x
                    elif run is not None:
                        if x-run<=pitch0*0.4: gaps.append((run+x)/2.0)
                        run=None
                if len(gaps)<6: continue
                g=np.array(gaps);bestfit=None
                for pp in range(-80,81):
                    pitch=pitch0*(1+pp*0.001)
                    for aa in range(-12,13):
                        origin=x0+pitch0*aa*0.05
                        idx=np.arange(1,n);tg=origin+pitch*idx
                        j=np.clip(np.searchsorted(g,tg),0,len(g)-1)
                        cand=np.minimum(np.abs(g[np.clip(j-1,0,None)]-tg),np.abs(g[j]-tg))
                        ok=cand<=pitch*0.10
                        if ok.sum()<0.55*(n-1): continue
                        rms=float(np.sqrt((cand[ok]**2).mean()))/pitch
                        if bestfit is None or rms<bestfit[0]: bestfit=(rms,pitch,origin)
                if bestfit is None: continue
                _,pitch,origin=bestfit
                chx=[]
                for bl in p.get_text('rawdict')['blocks']:
                    for l2 in bl.get('lines',[]):
                        if abs(l2['bbox'][1]-bb[1])<0.01 and sum(len(sp.get('chars',[])) for sp in l2['spans'])==n:
                            chx=[c['bbox'][0]*S for sp in l2['spans'] for c in sp['chars']];break
                    if chx: break
                if not chx: continue
                e=np.abs(np.array(chx)-(origin+pitch*np.arange(n)))
                errs.append(float(np.median(e)));tails.append(float(e[-3:].mean()))
    print('grid: 可测行=%d'%len(errs))
    if errs:
        print('  层-网格误差: 中位=%.2fpx(%.2fpt) 行尾=%.2fpx(%.2fpt) 行尾>2px=%d 行'%(
            st.median(errs),st.median(errs)*72/200,st.median(tails),st.median(tails)*72/200,
            sum(1 for t in tails if t>2)))

def cmd_english(a):
    d=pymupdf.open(a.pdf); ref=pymupdf.open(a.orig)
    errs=[];heads=[];tails=[];n_line=0
    for pi in range(min(a.pages,d.page_count,ref.page_count)):
        R=lines_of(ref,pi,min_chars=9);O=lines_of(d,pi,min_chars=9)
        if not R or not O: continue
        for rt,rcc in R:
            key=norm(rt)
            rcc=norm_chars(rcc)
            if len(key)<20: continue
            best=None;bs=-1
            for ot,occ in O:
                r=difflib.SequenceMatcher(None,key,norm(ot),autojunk=False).ratio()
                if r>bs:bs=r;best=occ
            if best is None or bs<0.75: continue
            best=norm_chars(best)
            sm=difflib.SequenceMatcher(None,key,norm(''.join(c[0] for c in best)),autojunk=False)
            got=[]
            for i,j,k in sm.get_matching_blocks():
                for q in range(k):
                    if j+q<len(best) and i+q<len(rcc):
                        got.append((i+q,abs(rcc[i+q][1]-best[j+q][1])))
            if len(got)<15: continue
            n_line+=1
            es=[e for _,e in got];errs.extend(es)
            heads.extend([e for i,e in got if i<5]);tails.extend([e for i,e in got if i>=len(rcc)-5])
    print('english: 行=%d'%n_line)
    if errs:
        print('  逐字误差(pt): 中位=%.2f p90=%.2f 行首=%.2f 行尾=%.2f'%(
            st.median(errs),sorted(errs)[int(len(errs)*.9)],
            st.median(heads) if heads else float('nan'),
            st.median(tails) if tails else float('nan')))

def main():
    ap=argparse.ArgumentParser()
    sub=ap.add_subparsers(dest='cmd',required=True)
    f=sub.add_parser('fakebook');f.add_argument('--pdf',required=True);f.add_argument('--book',required=True);f.add_argument('--baseline')
    g=sub.add_parser('grid');g.add_argument('--pdf',required=True);g.add_argument('--pages',type=int,default=51)
    e=sub.add_parser('english');e.add_argument('--pdf',required=True);e.add_argument('--orig',required=True);e.add_argument('--pages',type=int,default=50)
    a=ap.parse_args()
    {'fakebook':cmd_fakebook,'grid':cmd_grid,'english':cmd_english}[a.cmd](a)

if __name__=='__main__': main()
