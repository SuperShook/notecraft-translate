// XHTML「非空元素自闭合」预处理的回归测试。
//
// 钉住的是一个**不报错**的坑：解析器既不抛异常也不记 warning，只是块数骤降、
// 图片块全变行内图 run —— 真实那本书（OPS/c03.xhtml）从 145 块 / 10 图片块 /
// 11 标题塌成 8 块 / 0 图片块 / 1 标题，屏幕上就是「图缩成一行高的小图挤在
// 图注文字里」。所以这里不看观感，只数块。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_document.dart';
import 'package:notecraft/legacy/epub_engine/epub_xhtml_sanitize.dart';

ChapterContent _parse(String html, {bool preFix = false}) => parseChapterHtml(
      html,
      basePath: 'OPS',
      resolveHref: (base, href) => href,
      skipSelfClosingSanitize: preFix,
    );

int _imgBlocks(ChapterContent c) =>
    c.blocks.where((b) => b.kind == BlockKind.image).length;

int _inlineImgs(ChapterContent c) =>
    c.blocks.expand((b) => b.runs).where((r) => r.imagePath != null).length;

int _headings(ChapterContent c) =>
    c.blocks.where((b) => b.kind == BlockKind.heading).length;

void main() {
  group('sanitizeXhtmlSelfClosing', () {
    test('① 非 void 元素的自闭合被配成对，id 不丢', () {
      expect(sanitizeXhtmlSelfClosing('<p>a<span id="x"/>b</p>'),
          '<p>a<span id="x"></span>b</p>');
      // 没有属性、标签名大写：按原样保留大小写，只补结束标签。
      expect(sanitizeXhtmlSelfClosing('<div/>'), '<div></div>');
      expect(sanitizeXhtmlSelfClosing('<SPAN class="k" />'),
          '<SPAN class="k"></SPAN>');
    });

    test('② 引号里的 /> 与 > 不被当成标签边界', () {
      // href 里的 "/" 在引号内，<a> 不是自闭合；只有 span 该改。
      expect(
          sanitizeXhtmlSelfClosing('<a href="x/">a</a><span title="a > b"/>t</span>'),
          '<a href="x/">a</a><span title="a > b"></span>t</span>');
      // 属性值里就写着 "/>"
      expect(sanitizeXhtmlSelfClosing('<span data-x="a/>b" />'),
          '<span data-x="a/>b"></span>');
      // 引号里的 ">" 不能让标签提前结束
      expect(sanitizeXhtmlSelfClosing('<span title="a>b"/>'),
          '<span title="a>b"></span>');
      // 单引号同理
      expect(sanitizeXhtmlSelfClosing("<span data-x='a/>b' />"),
          "<span data-x='a/>b'></span>");
    });

    test('③ void 元素保持原样', () {
      expect(sanitizeXhtmlSelfClosing('<p>a<br/>b</p>'), '<p>a<br/>b</p>');
      expect(sanitizeXhtmlSelfClosing('<img src="a.png"/>'),
          '<img src="a.png"/>');
      const voids = '<hr/><input type="text"/><meta charset="utf-8"/>'
          '<link rel="x"/><area/><base/><col/><embed/><param/><source/>'
          '<track/><wbr/>';
      expect(sanitizeXhtmlSelfClosing(voids), voids);
    });

    test('④ 注释 / CDATA / 处理指令 / DOCTYPE 不受影响', () {
      const src = '<?xml version="1.0" encoding="utf-8"?>\n'
          '<!DOCTYPE html>\n'
          '<html><body><!-- <span id="x"/> 不要改 -->'
          '<![CDATA[ <span id="y"/> ]]>'
          '<span id="z"/></body></html>';
      expect(
          sanitizeXhtmlSelfClosing(src),
          '<?xml version="1.0" encoding="utf-8"?>\n'
          '<!DOCTYPE html>\n'
          '<html><body><!-- <span id="x"/> 不要改 -->'
          '<![CDATA[ <span id="y"/> ]]>'
          '<span id="z"></span></body></html>');
      // 文本里的裸 "<" 不是标签
      expect(sanitizeXhtmlSelfClosing('<p>a < b <span/></p>'),
          '<p>a < b <span></span></p>');
    });

    test('⑥ 幂等：处理两次与一次相同', () {
      const src = '<div><span id="a"/><p>t<img src="i.png"/></p></div>';
      final once = sanitizeXhtmlSelfClosing(src);
      expect(sanitizeXhtmlSelfClosing(once), once);
      // 本来就没有可改的文本，一个字都不动
      const clean = '<p>a<br/>b</p><figure><img src="i.png"/></figure>';
      expect(sanitizeXhtmlSelfClosing(clean), clean);
    });

    test('⑤ 最小 fixture：span 自闭合吞掉后面的 figure/table/标题', () {
      // 一个 <span ... /> 开头，后面是标题、段落、插图、表格、段落 ——
      // 正是 c03.xhtml 的缩小版（那里是 42 个分页 span 夹在正文之间）。
      const fixture = '<html><body><div>'
          '<span epub:type="pagebreak" id="p1"/>'
          '<h2>标题一</h2>'
          '<p>正文一</p>'
          '<figure><img src="a.jpg" alt="图一"/><figcaption>图注</figcaption></figure>'
          '<table><tr><td>甲</td><td>乙</td></tr></table>'
          '<p>正文二</p>'
          '</div></body></html>';

      final before = _parse(fixture, preFix: true);
      final after = _parse(fixture);
      print('FIXTURE before: blocks=${before.blocks.length} '
          'imgBlocks=${_imgBlocks(before)} inlineImgs=${_inlineImgs(before)} '
          'headings=${_headings(before)}');
      print('FIXTURE after:  blocks=${after.blocks.length} '
          'imgBlocks=${_imgBlocks(after)} inlineImgs=${_inlineImgs(after)} '
          'headings=${_headings(after)}');

      // 修复前：整章被那个 span 吞成一段，没有图片块、没有标题。
      expect(_imgBlocks(before), 0);
      expect(_headings(before), 0);
      expect(_inlineImgs(before), 1);
      expect(before.blocks.length, lessThan(after.blocks.length));
      // 修复后：图片是块级图片，标题是标题，表格那行文字还在。
      expect(_imgBlocks(after), 1);
      expect(_inlineImgs(after), 0);
      expect(_headings(after), 1);
      expect(after.blocks.any((b) => b.plainText.contains('甲')), isTrue);
      // span 本身没被丢掉：id 还在，只是补了结束标签。
      expect(sanitizeXhtmlSelfClosing(fixture),
          contains('<span epub:type="pagebreak" id="p1"></span>'));
    });
  });
}
