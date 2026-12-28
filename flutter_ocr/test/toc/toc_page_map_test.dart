// toc_page_map 的单测：印刷页码 -> PDF 物理页 映射表。
//
// 覆盖 toc_forge 里那套启发式的四个关键点：等偏移切段、丢单页段、段间空隙取
// 近端、奇偶分组中位数过滤；外加真实书（348 页中文数学书，前置 12 页）的端到端
// 验证。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_ocr/toc/toc_page_map.dart';
import 'package:flutter_test/flutter_test.dart';

/// 造一块文本 span。
Map<String, Object?> _span(
  String text,
  double x0,
  double y0,
  double x1,
  double y1,
) => <String, Object?>{
  'text': text,
  'bbox_px': <Object?>[x0, y0, x1, y1],
};

/// 正文占位块：给页宽/页高估计一个来源（y1 = 1800，下部窄带阈值约 1785）。
Map<String, Object?> _body() => _span('正文占位一行文字', 100, 100, 900, 1800);

/// 底部的印刷页码：奇数页靠右、偶数页靠左（镜像），y 落在下部窄带里。
Map<String, Object?> _number(
  int printed,
  int pdfPage, {
  double? centerX,
  String? text,
}) {
  final cx = centerX ?? (pdfPage.isOdd ? 900.0 : 100.0);
  return _span(text ?? printed.toString(), cx - 20, 1880, cx + 20, 1920);
}

/// 一页：正文 + 可选页码。
Map<String, Object?> _page({Map<String, Object?>? number}) => <String, Object?>{
  'spans': <Object?>[_body(), if (number != null) number],
};

/// 造一本 [pageCount] 页的书；[printedOf] 返回该物理页上的印刷页码（null = 没印）。
List<Object?> _book(int pageCount, int? Function(int pdfPage) printedOf) {
  final pages = <Object?>[];
  for (var p = 1; p <= pageCount; p++) {
    final printed = printedOf(p);
    pages.add(_page(number: printed == null ? null : _number(printed, p)));
  }
  return pages;
}

void main() {
  group('buildPageMapFromSpans — 恒定偏移', () {
    test('20 页恒定 +12 -> 段数 1，印刷 6 映射到物理 18', () {
      // 物理 1..12 是前置页（不印页码），物理 13..32 印 1..20。
      final segs = buildPageMapFromSpans(
        _book(32, (p) => p >= 13 ? p - 12 : null),
      );
      expect(segs.length, 1);
      final s = segs.single;
      expect(s.printedStart, 1);
      expect(s.printedEnd, 20);
      expect(s.pdfStart, 13);
      expect(s.offset, 12);
      expect(s.length, 20);
      expect(mapPrintedToPdf(segs, 6), 18);
      expect(mapPrintedToPdf(segs, 1), 13);
      expect(mapPrintedToPdf(segs, 20), 32);
    });
  });

  group('buildPageMapFromSpans — 分段偏移', () {
    test('前 73 页 +13、之后 +12 -> 段数 2，各自映射正确', () {
      // 物理 14..86 印 1..73（章首不印，跳掉印刷 74），物理 87..150 印 75..138。
      final segs = buildPageMapFromSpans(
        _book(150, (p) {
          if (p < 14) {
            return null;
          }
          return p <= 86 ? p - 13 : p - 12;
        }),
      );
      expect(segs.length, 2);
      expect(segs[0].printedStart, 1);
      expect(segs[0].printedEnd, 73);
      expect(segs[0].pdfStart, 14);
      expect(segs[0].offset, 13);
      expect(segs[1].printedStart, 75);
      expect(segs[1].printedEnd, 138);
      expect(segs[1].pdfStart, 87);
      expect(segs[1].offset, 12);

      expect(mapPrintedToPdf(segs, 1), 14);
      expect(mapPrintedToPdf(segs, 73), 86);
      expect(mapPrintedToPdf(segs, 75), 87);
      expect(mapPrintedToPdf(segs, 138), 150);
      // 空隙页 74：两端等距 -> 取前端（与 toc_forge 的 map_arabic_page 一致）。
      expect(mapPrintedToPdf(segs, 74), 87);
    });
  });

  group('buildPageMapFromSpans — 单页异常值', () {
    test('误读出来的孤立页码不进段，被丢弃', () {
      final segs = buildPageMapFromSpans(
        _book(33, (p) {
          if (p == 24) {
            return 999; // 误读：与前后都不同偏移 -> 单页段
          }
          if (p == 33) {
            return 5; // 误读：书末多一页怪数字 -> 单页段
          }
          if (p >= 13 && p <= 32) {
            return p - 12;
          }
          return null;
        }),
      );
      expect(segs.length, 1);
      expect(segs.single.printedStart, 1);
      expect(segs.single.printedEnd, 20);
      expect(segs.single.offset, 12);
      // 误读页不参与建段，但线性外推仍然给出正确物理页。
      expect(mapPrintedToPdf(segs, 12), 24);
      expect(mapPrintedToPdf(segs, 20), 32);
    });
  });

  group('buildPageMapFromSpans — 奇偶镜像过滤', () {
    test('偶数页组里一个明显偏右的误检被剔除', () {
      final pages = <Object?>[];
      for (var p = 1; p <= 32; p++) {
        if (p < 13) {
          pages.add(_page());
          continue;
        }
        if (p == 22) {
          // 偶数页的页码本该在左侧，这里只有一个贴最右边（cx 900）的误检。
          pages.add(_page(number: _number(500, p, centerX: 900)));
          continue;
        }
        pages.add(_page(number: _number(p - 12, p)));
      }
      final segs = buildPageMapFromSpans(pages);
      expect(segs.length, 1);
      expect(segs.single.printedEnd, 20);
      expect(segs.single.offset, 12);
      expect(mapPrintedToPdf(segs, 10), 22);
    });

    test('连续 6 个同偏移的离群误检整簇被剔除（不是靠丢单页段侥幸过关）', () {
      // 若不做奇偶过滤，物理 22..27 这 6 个误检是恒定偏移（22-500 = -478），
      // 会拼出一个 6 页长的假段；cx 400 对两组中位数（100 / 900）都算离群。
      final pages = <Object?>[];
      for (var p = 1; p <= 32; p++) {
        if (p < 13) {
          pages.add(_page());
          continue;
        }
        if (p >= 22 && p <= 27) {
          pages.add(
            _page(number: _number(500 + (p - 22), p, centerX: 400)),
          );
          continue;
        }
        pages.add(_page(number: _number(p - 12, p)));
      }
      final segs = buildPageMapFromSpans(pages);
      expect(segs.length, 1);
      expect(segs.single.printedStart, 1);
      expect(segs.single.printedEnd, 20);
      expect(segs.single.offset, 12);
      expect(mapPrintedToPdf(segs, 10), 22);
    });
  });

  group('buildPageMapFromSpans — 数字块识别', () {
    test('前后空白与全角数字都认，混排文字不认', () {
      final pages = <Object?>[];
      for (var p = 1; p <= 32; p++) {
        if (p < 13) {
          pages.add(_page());
          continue;
        }
        final printed = p - 12;
        if (p == 20) {
          pages.add(_page(number: _number(printed, p, text: ' 8 ')));
          continue;
        }
        if (p == 21) {
          pages.add(_page(number: _number(printed, p, text: '９')));
          continue;
        }
        if (p == 25) {
          // 底部正文里的数字（公式编号、脚注）不该当页码：这一页底部只有它。
          pages.add(_page(number: _span('1.2', 860, 1880, 940, 1920)));
          continue;
        }
        pages.add(_page(number: _number(printed, p)));
      }
      final segs = buildPageMapFromSpans(pages);
      expect(segs.length, 1);
      expect(segs.single.offset, 12);
      expect(segs.single.printedEnd, 20);
      // ' 8 ' / '９' 被认出来（该页有页码），物理 25 那页的 '1.2' 没被当成
      // 印刷页 12 —— 否则印刷 12 会被拉到物理 25。
      expect(mapPrintedToPdf(segs, 8), 20);
      expect(mapPrintedToPdf(segs, 9), 21);
      expect(mapPrintedToPdf(segs, 12), 24);
      expect(mapPrintedToPdf(segs, 13), 25);
    });
  });

  group('buildPageMapFromSpans — 边界', () {
    test('空输入 -> 空表', () {
      expect(buildPageMapFromSpans(<Object?>[]), isEmpty);
    });

    test('异物元素不崩', () {
      final junk = <Object?>[
        null,
        42,
        'x',
        <String, Object?>{'spans': null},
        <String, Object?>{
          'spans': <Object?>[
            <String, Object?>{'text': '12'},
            <String, Object?>{'text': '13', 'bbox_px': <Object?>[1, 2]},
            <String, Object?>{'text': '14', 'bbox_px': <Object?>['a', 2, 3, 4]},
          ],
        },
        3.5,
      ];
      expect(buildPageMapFromSpans(junk), isEmpty);
    });

    test('只有 1 页 -> 单页段被丢掉，空表', () {
      expect(
        buildPageMapFromSpans(<Object?>[_page(number: _number(1, 1))]),
        isEmpty,
      );
    });

    test('印刷页码乱序：不崩，多出来的段仍是合法段', () {
      // 20/21 两页的印刷页码互换了，切出两段，中间两页各自成立单页段被丢。
      final segs = buildPageMapFromSpans(
        _book(32, (p) {
          if (p < 13) {
            return null;
          }
          if (p == 20) {
            return 9;
          }
          if (p == 21) {
            return 8;
          }
          return p - 12;
        }),
      );
      // 互换的两个点各自是单页段，被丢掉；主体仍是一段 +12。
      expect(segs, isNotEmpty);
      for (final s in segs) {
        expect(s.printedEnd, greaterThan(s.printedStart));
      }
      expect(segs.length, 1);
      expect(segs.single.printedStart, 1);
      expect(segs.single.printedEnd, 20);
      expect(segs.single.offset, 12);
      expect(mapPrintedToPdf(segs, 1), 13);
      expect(mapPrintedToPdf(segs, 20), 32);
      expect(mapPrintedToPdf(segs, 5), 17);
      expect(mapPrintedToPdf(segs, 15), 27);
    });

    test('空段表 / 段外推算出物理页 < 1 时返回 null', () {
      expect(mapPrintedToPdf(<PageSegment>[], 5), isNull);
      const seg = PageSegment(printedStart: 2, pdfStart: 14, printedEnd: 30);
      expect(mapPrintedToPdf(<PageSegment>[seg], 1), 13);
      expect(mapPrintedToPdf(<PageSegment>[seg], -11), 1);
      expect(mapPrintedToPdf(<PageSegment>[seg], -12), isNull);
      expect(mapPrintedToPdf(<PageSegment>[seg], 40), 52);
    });
  });

  group('真实书 book_rapid（348 页中文数学书）', () {
    final spansFile = File('../.tmp/book_rapid/spans.json');
    final tocFile = File('../.tmp/book_rapid/toc.json');

    test('段数 1、偏移 +12，逐页与书签全量对齐', () {
      if (!spansFile.existsSync()) {
        // 数据集不在仓库里时跳过（不是失败）。
        // ignore: avoid_print
        print('skip: ${spansFile.path} 不存在');
        return;
      }
      final spans = jsonDecode(spansFile.readAsStringSync()) as List<Object?>;
      expect(spans.length, 348);

      final segs = buildPageMapFromSpans(spans);
      // ignore: avoid_print
      print('spans.json: pages=${spans.length} segments=${segs.length}');
      for (final s in segs) {
        // ignore: avoid_print
        print('  ${s}');
      }
      expect(segs.length, 1);
      expect(segs.single.offset, 12);
      expect(segs.single.printedStart, 2);
      expect(segs.single.pdfStart, 14);
      expect(segs.single.printedEnd, 335);

      // 抽查：物理 14/15/30/100 上的印刷页码是 2/3/18/88。
      expect(mapPrintedToPdf(segs, 2), 14);
      expect(mapPrintedToPdf(segs, 3), 15);
      expect(mapPrintedToPdf(segs, 18), 30);
      expect(mapPrintedToPdf(segs, 88), 100);
      expect(mapPrintedToPdf(segs, 87), 99);
      expect(mapPrintedToPdf(segs, 89), 101);

      // 独立 oracle：每页下部窄带里「唯一」的纯数字块就是该页的印刷页码，
      // 它必须映射回本页。两个例外是目录页 pdf8（底部数字是最后一条目录的
      // 页码 42）和 pdf328（OCR 把某个数字读成了 1），都不是页码。
      var total = 0;
      var ok = 0;
      final bad = <int>[];
      for (var i = 0; i < spans.length; i++) {
        final page = spans[i] as Map;
        final list = (page['spans'] as List?) ?? const <Object?>[];
        var maxY = 0.0;
        for (final item in list) {
          final bbox = (item as Map)['bbox_px'] as List;
          final y1 = (bbox[3] as num).toDouble();
          if (y1 > maxY) {
            maxY = y1;
          }
        }
        final candidates = <int>[];
        for (final item in list) {
          final m = item as Map;
          final text = ((m['text'] as String?) ?? '').trim();
          final bbox = m['bbox_px'] as List;
          if ((bbox[3] as num).toDouble() < maxY * 0.93) {
            continue;
          }
          final value = text.length <= 4 ? int.tryParse(text) : null;
          if (value == null || value <= 0) {
            continue;
          }
          candidates.add(value);
        }
        if (candidates.length != 1) {
          continue;
        }
        total++;
        if (mapPrintedToPdf(segs, candidates.first) == i + 1) {
          ok++;
        } else {
          bad.add(i + 1);
        }
      }
      // ignore: avoid_print
      print('oracle: pages-with-single-bottom-number=${total} ok=${ok} bad=${bad}');
      expect(total, 290);
      expect(ok, 288);
      expect(bad, <int>[8, 328]);

      if (!tocFile.existsSync()) {
        return;
      }
      final toc = jsonDecode(tocFile.readAsStringSync()) as Map;
      var nodes = 0;
      var body = 0;
      var matched = 0;
      final mismatches = <String>[];
      void walk(List<Object?> ns) {
        for (final raw in ns) {
          final node = raw as Map;
          nodes++;
          final printed = node['print_page'];
          final page = node['page'];
          if (printed is int && page is int) {
            if (printed >= 1) {
              body++;
            }
            final got = mapPrintedToPdf(segs, printed);
            if (got == page) {
              matched++;
            } else {
              mismatches.add('printed ${printed} expect ${page} got ${got}');
            }
          }
          walk((node['children'] as List?) ?? const <Object?>[]);
        }
      }

      walk((toc['tree'] as List?) ?? const <Object?>[]);
      // ignore: avoid_print
      print(
        'toc.json: nodes=${nodes} body(printed>=1)=${body} '
        'matched=${matched} mismatches=${mismatches.length}',
      );
      expect(nodes, 151);
      expect(body, 146);
      expect(mismatches, isEmpty);
    });

  group('buildPageMapFromSpans — 装饰符夹住的页码（页码与 running head 同 span）', () {
    // 《癌症的分子基础》（603 页）的页眉把页码、装饰符和书名/部名放进**同一块**
    // 文本：「整块都是数字」判据对它全部落空，旧实现返回 0 段，63 条书签全落在
    // 印刷页上（跳转 9.5%）。
    Map<String, Object?> head(String text) => _span(text, 100, 112, 900, 149);
    Map<String, Object?> body() => _span('正文占位一行文字', 100, 300, 1500, 2140);

    test('·22·书名 / - 20 • 书名 两种形态都抠得出页码 -> 1 段', () {
      final pages = <Object?>[];
      for (var pdf = 1; pdf <= 10; pdf++) {
        final printed = pdf + 4; // 印刷 5..14
        final h = pdf.isOdd
            ? '- ' + printed.toString() + ' • 癌症的分子基础'
            : '·' + printed.toString() + '·癌症的分子基础（原书第三版）';
        pages.add(<String, Object?>{'spans': <Object?>[head(h), body()]});
      }
      final segs = buildPageMapFromSpans(pages);
      expect(segs.length, 1);
      expect(segs.first.printedStart, 5);
      expect(segs.first.printedEnd, 14);
      expect(segs.first.pdfStart, 1);
      expect(mapPrintedToPdf(segs, 14), 10);
    });

    test('部号 Ⅲ 不被当成页码：Ⅲ分子病例和诊断·283· 取到 283 而不是 3', () {
      final pages = <Object?>[];
      for (var pdf = 1; pdf <= 10; pdf++) {
        final printed = 282 + pdf; // 283..292
        pages.add(<String, Object?>{
          'spans': <Object?>[
            head('Ⅲ分子病例和诊断·' + printed.toString() + '·'),
            body(),
          ],
        });
      }
      final segs = buildPageMapFromSpans(pages);
      expect(segs.length, 1);
      expect(segs.first.printedStart, 283);
      expect(segs.first.pdfStart, 1);
    });
  });

  group('buildPageMapFromSpans — 聚簇取段（支持度 / 多套编号 / 单调性）', () {
    // 旧实现按「相邻页偏移相同」切段：一页误读就把一段切成两截，单页段被丢掉，
    // 活下来的段是零碎的噪声。改成按偏移聚簇 + 支持度下限之后，这三条行为必须钉住。
    test('3 页一致但支持度不足 -> 0 段（证据不够就不给段）', () {
      final segs = buildPageMapFromSpans(
        _book(40, (p) => p >= 20 && p <= 22 ? p - 12 : null),
      );
      expect(segs, isEmpty);
    });

    test('两套编号各自 >=4 页 -> 两段，互不吞并', () {
      final segs = buildPageMapFromSpans(
        _book(30, (p) {
          if (p >= 11 && p <= 18) {
            return p - 10; // 印刷 1..8，偏移 +10
          }
          if (p >= 20 && p <= 27) {
            return p + 81; // 另一套编号：印刷 101..108，偏移 -81
          }
          return null;
        }),
      );
      expect(segs.length, 2);
      expect(segs[0].printedStart, 1);
      expect(segs[0].offset, 10);
      expect(segs[1].printedStart, 101);
      expect(segs[1].offset, -81);
      expect(mapPrintedToPdf(segs, 5), 15);
      expect(mapPrintedToPdf(segs, 105), 24);
    });

    test('后一段物理页反而更靠前（非单调）-> 该段丢弃', () {
      final segs = buildPageMapFromSpans(
        _book(40, (p) {
          if (p >= 10 && p <= 17) {
            return p + 10; // 印刷 20..27，偏移 -10
          }
          if (p >= 30 && p <= 37) {
            return p - 29; // 印刷 1..8，偏移 +29（物理页却在更前面）
          }
          return null;
        }),
      );
      expect(segs.length, 1);
      expect(segs.single.printedStart, 1);
      expect(segs.single.printedEnd, 8);
      expect(segs.single.offset, 29);
    });
  });
  });
}
