// EPUB 正文链接的纯函数层：href 解析 / 全局页换算 / 矩形命中。
//
// 为什么单测放在这一层而不是去开真书：「跳得对不对」全由这三个纯函数决定，
// 真书在这里只提供输入形状（章文件全路径 + 锚点表）。真书探针负责证明形状
// 与书对得上，这里负责证明算得对。

import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/epub_links.dart';

const String _ch3 = 'OEBPS/text/ch3.xhtml';
const String _ch6 = 'OEBPS/text/c06.xhtml';

void main() {
  const Map<String, int> firstPage = <String, int>{_ch3: 40, _ch6: 120};
  final Map<String, Map<String, int>> anchors = <String, Map<String, int>>{
    _ch3: <String, int>{'c03-note-0003': 2, 'c03-fig-0003': 0},
    _ch6: <String, int>{'c06-sec-2': 7},
  };
  final EpubJumpIndex index = EpubJumpIndex(
    firstPage: firstPage,
    anchors: anchors,
    headings: <String, Map<String, int>>{},
  );

  group('isExternalHref', () {
    test('站外协议一律认成外链（含大小写变体与协议相对 URL）', () {
      expect(isExternalHref('http://example.com'), isTrue);
      expect(isExternalHref('HTTPS://example.com/a'), isTrue);
      expect(isExternalHref('mailto:a@b.c'), isTrue);
      expect(isExternalHref('tel:+123'), isTrue);
      expect(isExternalHref('//example.com/a'), isTrue);
    });

    test('站内 href 不是外链', () {
      expect(isExternalHref('#c03-note-0003'), isFalse);
      expect(isExternalHref('c06.xhtml'), isFalse);
      expect(isExternalHref('OEBPS/text/ch3.xhtml#x'), isFalse);
    });
  });

  group('splitEpubHref', () {
    test('拆成路径与锚点', () {
      final at = splitEpubHref('OEBPS/text/ch3.xhtml#c03-note-0003')!;
      expect(at.path, 'OEBPS/text/ch3.xhtml');
      expect(at.fragment, 'c03-note-0003');
    });

    test('锚点里的百分号编码要解码（书里常把非 ASCII 的 id 编码过）', () {
      expect(splitEpubHref('#note%20one')!.fragment, 'note one');
    });

    test('没有可跳目标就返回 null', () {
      expect(splitEpubHref(''), isNull);
      expect(splitEpubHref('   '), isNull);
      expect(splitEpubHref('#'), isNull);
    });
  });

  group('resolveEpubLinkPage', () {
    test('同章脚注：章首页 + 章内页序号', () {
      expect(
        index.linkPage(_ch3, '#c03-note-0003'),
        42,
        reason: 'ch3 首页 40，脚注落在章内第 3 页（序号 2）',
      );
      expect(index.linkPage(_ch3, 'OEBPS/text/ch3.xhtml#c03-note-0003'), 42);
    });

    test('跨章不带锚点：落到那一章的第一页', () {
      expect(index.linkPage(_ch3, 'OEBPS/text/c06.xhtml'), 120);
    });

    test('跨章带锚点：锚点也算进目标章', () {
      expect(index.linkPage(_ch3, 'OEBPS/text/c06.xhtml#c06-sec-2'), 127);
    });

    test('锚点在本章不存在：回退到章首页，不崩', () {
      expect(index.linkPage(_ch3, '#no-such-anchor'), 40);
      expect(index.linkPage(_ch3, 'OEBPS/text/c06.xhtml#no-such'), 120);
    });

    test('不该跳的情况一律 null（空 / 外链 / 站外章 / 同章无锚点）', () {
      expect(index.linkPage(_ch3, ''), isNull);
      expect(index.linkPage(_ch3, '   '), isNull);
      expect(index.linkPage(_ch3, 'https://example.com'), isNull);
      expect(index.linkPage(_ch3, 'mailto:a@b.c'), isNull);
      expect(index.linkPage(_ch3, 'OEBPS/text/not-in-spine.xhtml'), isNull);
      expect(
        index.linkPage(_ch3, 'OEBPS/text/ch3.xhtml'),
        isNull,
        reason: '同章不带锚点 = 本来就在这一章，不跳',
      );
    });
  });

  group('linkAt（矩形命中）', () {
    const PageLinkRect a = PageLinkRect(
      rect: Rect.fromLTWH(0, 0, 10, 10),
      href: 'a',
    );
    const PageLinkRect b = PageLinkRect(
      rect: Rect.fromLTWH(10, 0, 10, 10),
      href: 'b',
    );

    test('点在矩形内命中', () {
      expect(linkAt(<PageLinkRect>[a, b], const Offset(5, 5))?.href, 'a');
      expect(linkAt(<PageLinkRect>[a, b], const Offset(15, 5))?.href, 'b');
    });

    test('接缝只命中右边那条（Rect.contains 左闭右开）', () {
      expect(linkAt(<PageLinkRect>[a, b], const Offset(10, 5))?.href, 'b');
      expect(linkAt(<PageLinkRect>[a, b], const Offset(9.99, 5))?.href, 'a');
    });

    test('边界外不命中（含右/下边界，含相邻链接缝隙外）', () {
      expect(linkAt(<PageLinkRect>[a, b], const Offset(20, 5)), isNull);
      expect(linkAt(<PageLinkRect>[a, b], const Offset(-0.1, 5)), isNull);
      expect(linkAt(<PageLinkRect>[a, b], const Offset(5, 10)), isNull);
      expect(linkAt(const <PageLinkRect>[], const Offset(5, 5)), isNull);
    });

    test('两条重叠时取后一条（后画的在上）', () {
      const PageLinkRect top = PageLinkRect(
        rect: Rect.fromLTWH(0, 0, 10, 10),
        href: 'top',
      );
      expect(linkAt(<PageLinkRect>[a, top], const Offset(5, 5))?.href, 'top');
    });
  });
}
