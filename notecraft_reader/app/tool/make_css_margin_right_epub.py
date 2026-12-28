
import zipfile, os

out = "assets/books/css-margin-right.epub"
ch = '''<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
<head><meta charset="utf-8"/><title>右边距验收</title>
<style>
  body { margin: 0; }
  p { font-size: 1em; line-height: 1.7; }
  .mr2 { margin-right: 2em; }
  .mr6 { margin-right: 6em; }
  .mr0 { margin-right: 0; }
  .ml3mr3 { margin-left: 3em; margin-right: 3em; }
  .mr2bg { margin-right: 2em; background-color: #eaf2ff; }
  .pr2 { padding-right: 2em; }
  .pr4mr2 { padding-right: 4em; margin-right: 2em; }
  .pr0 { padding-right: 0; }
  .bd { border: 1px solid #888888; }
  .bdR { border: 1px solid #888888; border-radius: 10px; }
  .ws { word-spacing: 0.8em; }
  .wavy { text-decoration: underline; text-decoration-style: wavy; }
  table { border: 1px solid #999999; }
  th { background-color: #e8e8e8; }
</style>
</head>
<body>
<h1>右边距验收（margin-right）</h1>
<p id="p1">第1段 对照：没有任何右边距。这一行文字应该一直排到右边的页边距为止，右端与下面那几段的右端对齐。为了能看出折行位置，这段故意写长一些，让它在两行以上结束，这样右边界在哪里一眼就能看出来。</p>
<p id="p2" class="mr2">第2段 margin-right:2em：右边应该空出两个字的宽度，所以这一行比第1段早两个字折行，右端明显比第1段短两个字。</p>
<p id="p3" class="mr6">第3段 margin-right:6em：右边应该空出六个字的宽度，右端比第2段再短很多，折行也更早。这一段和第二段一样长，但占的行数应该更多。</p>
<p id="p4" class="mr0">第4段 margin-right:0：明确写 0，效果应该和第1段完全一样，右端对齐。</p>
<p id="p5" class="ml3mr3">第5段 margin-left:3em 加 margin-right:3em：整段左右各收三字，应该居中收窄；这一条同时说明左边距和右边距互不干扰。</p>
<p id="p6" class="mr2bg">第6段 margin-right:2em 加背景色：文字收窄两字，蓝色底色也只铺到收窄后的右边界，不该铺满整页宽。</p>
<p id="p8" class="pr2">第8段 padding-right:2em：右边应该空出两个字的宽度，和第2段的右端一样短；内边距和右边距在观感上是同一种收窄。</p>
<p id="p9" class="pr4mr2">第9段 padding-right:4em 加 margin-right:2em：两者相加共六字，右端应该和第3段一样短。</p>
<p id="p10" class="pr0">第10段 padding-right:0：明确写 0，右端应该和第1段完全对齐。</p>
<p id="p11" class="bd">第11段 border:1px solid #888888 —— 本段应该看到：整段文字外面围着一圈细实线方框，四条边都有，框比文字宽一点点，字没有被框压住。</p>
<p id="p12" class="bdR">第12段 border:1px solid #888888 加 border-radius:10px —— 本段应该看到：和第11段一样的一圈细实线，但四个角是圆角，不是直角。</p>
<p id="p13" class="ws">第13段 word-spacing:0.8em —— 本段应该看到：This paragraph has several English words such as border radius and table line，这些英文单词之间的空隙明显比正常排版更松；同一段里的汉字间距不变（汉字不受 word-spacing 影响），所以中文部分看起来和普通段落一样。</p>
<p id="p14" class="wavy">第14段 text-decoration:underline 加 text-decoration-style:wavy —— 本段应该看到：这一段文字下面是一条波浪形的下划线，而不是一条笔直的横线。</p>
<p id="p15">第15段 表格线：table 带 border:1px solid #999999，th 带 background-color:#e8e8e8 —— 本段应该看到：下面这张 3 行 2 列的小表格，第一行两个表头格子有浅灰色底色，整张表格外面有一圈细实线框。</p>
<table><tr><th>表头甲</th><th>表头乙</th></tr><tr><td>单元格一</td><td>单元格二</td></tr><tr><td>单元格三</td><td>单元格四</td></tr></table>
<p id="p7">第7段 收尾对照：没有右边距，右端应该与第1段、第4段对齐。</p>
</body></html>'''

opf = '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="uid">urn:uuid:notecraft-css-margin-right</dc:identifier>
    <dc:title>CSS 右边距验收</dc:title>
    <dc:language>zh-CN</dc:language>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="ch1"/></spine>
</package>'''

nav = '''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head>
<body><nav epub:type="toc"><ol><li><a href="ch1.xhtml">右边距验收</a></li></ol></nav></body>
</html>'''

container = '''<?xml version="1.0" encoding="utf-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>'''

if os.path.exists(out):
    os.remove(out)
z = zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED)
z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", zipfile.ZIP_STORED)
for name, data in [("META-INF/container.xml", container), ("OEBPS/content.opf", opf),
                   ("OEBPS/nav.xhtml", nav), ("OEBPS/ch1.xhtml", ch)]:
    info = zipfile.ZipInfo(name)
    info.compress_type = zipfile.ZIP_DEFLATED
    z.writestr(info, data)
z.close()
print("WROTE", out, os.path.getsize(out), "bytes")
z = zipfile.ZipFile(out)
print("CRC test:", z.testzip())
print("entries:", z.namelist())
