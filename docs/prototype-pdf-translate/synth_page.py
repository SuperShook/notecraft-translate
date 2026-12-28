# -*- coding: utf-8 -*-
"""合成一页「文字 + 图 + 表格」的扫描样张，用于演示翻译时的装饰保留。"""
import sys
sys.path.insert(0, r'G:/OCRPDF/.tmp/site')
import pymupdf

OUT = r'G:/OCRPDF/.tmp/abtest/mixed_page.pdf'
doc = pymupdf.open()
page = doc.new_page(width=595, height=842)

# 标题
page.insert_text((60, 70), '3.2  DNA damage checkpoint', fontsize=15, fontname='helv')
# 正文三段（中英混排，模拟真实书页）
paras = [
 (60, 105, 'DNA 损伤检验点是一个信号转导通路，它监测 DNA 的完整性，并在损伤发生时延缓细胞周期进程。'),
 (60, 135, '当 DNA 受损时，ATM 和 ATR 激酶被招募到损伤位点，并磷酸化下游的 Chk1 和 Chk2。'),
 (60, 165, '这一过程被称为 DNA damage response (DDR)，是维持基因组稳定性的核心机制。'),
]
for x, y, t in paras:
    page.insert_text((x, y), t, fontsize=10.5, fontname='china-s')

# 图（一个示意框 + 说明）
page.draw_rect(pymupdf.Rect(60, 200, 300, 320), color=(0,0,0), width=1.2)
page.draw_line(pymupdf.Point(80, 300), pymupdf.Point(280, 220), color=(0,0,0), width=0.8)
page.draw_circle(pymupdf.Point(180, 260), 30, color=(0,0,0), width=1.0)
page.insert_text((60, 340), '图 3-2  DDR 信号通路示意', fontsize=9, fontname='china-s')

# 表格（3 行 2 列）
for r in range(4):
    y = 380 + r*26
    page.draw_line(pymupdf.Point(60, y), pymupdf.Point(360, y), color=(0,0,0), width=0.7)
for c in range(3):
    x = 60 + c*150
    page.draw_line(pymupdf.Point(x, 380), pymupdf.Point(x, 458), color=(0,0,0), width=0.7)
page.insert_text((68, 400), 'Kinase', fontsize=9.5, fontname='helv')
page.insert_text((218, 400), 'Target', fontsize=9.5, fontname='helv')
page.insert_text((68, 426), 'ATM', fontsize=9.5, fontname='helv')
page.insert_text((218, 426), 'Chk2', fontsize=9.5, fontname='helv')

# 表以下的正文
page.insert_text((60, 500), '表 3-1  主要激酶及其底物', fontsize=9, fontname='china-s')
page.insert_text((60, 540), '除了上述通路，p53 的稳定化也是 DDR 的重要输出，它导致细胞周期阻滞或凋亡。', fontsize=10.5, fontname='china-s')

doc.save(OUT)
print('合成页: %s' % OUT)

# 渲染成「扫描样」的图（200dpi），供 OCR/演示用
pix = doc[0].get_pixmap(dpi=200)
pix.save(r'G:/OCRPDF/.tmp/abtest/mixed_page.png')
print('PNG: mixed_page.png  %dx%d' % (pix.width, pix.height))
