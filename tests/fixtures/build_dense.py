
# -*- coding: utf-8 -*-
import os, sys, json, random
HERE=r"G:\OCRPDF\tests\fixtures"
sys.path.insert(0, r"G:\OCRPDF\.tmp\site")
for k in ("TMP","TEMP"): os.environ[k]=r"G:\OCRPDF\.tmp"
from PIL import Image, ImageDraw, ImageFont
from fpdf import FPDF
DPI=200.0; SCALE=DPI/72.0
PAGE_W_PT=595.0; PAGE_H_PT=842.0
FONT=r"C:\Windows\Fonts\simhei.ttf"
pool="的一是在不了有和人这中大为上个国我以要他时来用们生到作地于出就分对成会可主发年动同工也能下过子说产种面而方后多定行学法所民得经十三之进着等部度家电力里如水化高自二理起小物现实加量都两体制机当使点从业本去把性好应开它合还因由其些然前外天政四日那社义事平形相全表间样与关各重新线内数正心反你明看原又么利比或但质气第向道命此变条只没结解问意建月公无系军很情者最立代想已通并提直题党程展五果料象员革位入常文总次品式活设及管特件长求老头基资边流路级少图山统接知较将组见计别她手角期根论运农指几九区强放决西被干做必战先回则任取据处队南给色光门即保治北造百规热领七海口东导器压志世金增争济阶油思术极交受联什认六共权收证改清己美再采转更单风切打白教速花带安场身车例真务具万每目至达走积示议声报斗完类八离华名确才科张信马节话米整空元况今集温传土许步群广石记需段研界拉林律叫且究观越织装影算低持音众书布复容儿须际商非验连断深难近矿千周委素技备半办青省列习响约支般史感劳便团往酸历市克何除消构府称太准精值号率族维划选标写存候毛亲快效斯院查江型眼王按格养易置派层片始却专状育厂京识适属圆包火住调满县局照参红细引听该铁价严龙飞"
chars=list(dict.fromkeys(pool))[:600]
random.seed(11); random.shuffle(chars)
ROWS=20; COLS=30
img=Image.new("RGB",(int(PAGE_W_PT*SCALE),int(PAGE_H_PT*SCALE)),(252,252,250))
d=ImageDraw.Draw(img)
f=ImageFont.truetype(FONT,26)
spans=[]
for r in range(ROWS):
    seg=chars[r*COLS:(r+1)*COLS]
    if not seg: break
    y=int(90+r*70); x0=int(80)
    d.text((x0,y),"".join(seg),font=f,fill=(20,20,22))
    bb=d.textbbox((x0,y),"".join(seg),font=f)
    spans.append({"text":"".join(seg),"bbox_px":[float(bb[0]),float(bb[1]),float(bb[2]),float(bb[3])],"conf":1.0})
png=os.path.join(HERE,"_dense_tmp.png"); img.save(png)
fp=FPDF(unit="pt",format=(PAGE_W_PT,PAGE_H_PT))
fp.add_page(); fp.image(png,0,0,PAGE_W_PT,PAGE_H_PT)
out=os.path.join(HERE,"dense.pdf"); fp.output(out)
os.remove(png)
sl={"schema":"ocrpdf.spans/1","page_index":0,"source":{"kind":"pdf","dpi":DPI},
    "media_box":[0.0,0.0,PAGE_W_PT,PAGE_H_PT],"rotation":0,
    "display":{"width_pt":PAGE_W_PT,"height_pt":PAGE_H_PT},"spans":spans}
tru=os.path.join(HERE,"truth.json")
data=json.load(open(tru,encoding="utf-8"))
data["dense.pdf"]=[sl]
json.dump(data,open(tru,"w",encoding="utf-8"),ensure_ascii=False,indent=1)
uniq=len({c for s in spans for c in s["text"]})
print("生成 %s (%d B), 行数=%d, 总字=%d, 唯一字=%d"%(out,os.path.getsize(out),len(spans),sum(len(s['text']) for s in spans),uniq))
