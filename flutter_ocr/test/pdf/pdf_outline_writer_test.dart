// pdf_outline_writer 的单测：y 翻转、原子性、清空重建、原文前缀逐字节保留。
//
// 夹具在测试里手工造（极小经典 xref 表 PDF），纯 Dart 读回（pdf_document 自带的
// /Outlines 读器 + COS 读 /Annots），**不依赖 pdfium、不读真书**——真书验收在
// ocr_test/bin/pdf_outline_e2e.dart。
//
// 这里最要紧的一条是 planRectToPdfRect：翻错一行，书签和文字层全都正常，只有
// 内链整体上下颠倒，肉眼只能发现"点了跳不到"。
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_ocr/pdf/pdf_outline_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_cos/pdf_cos.dart' as cos;
import 'package:pdf_document/pdf_document.dart' as pd;

// ------------------------------------------------------------------ 夹具

/// 经典 xref 表的 PDF：对象号 = 下标 + 1，catalog 是 1 号。
Uint8List _pdf(List<String> bodies) {
  final out = BytesBuilder(copy: false);
  out.add(ascii.encode('%PDF-1.7' + '\n'));
  final offsets = <int>[];
  for (var i = 0; i < bodies.length; i++) {
    offsets.add(out.length);
    out.add(ascii.encode((i + 1).toString() + ' 0 obj' + '\n' + bodies[i] + '\nendobj\n'));
  }
  final xrefAt = out.length;
  out.add(ascii.encode('xref\n0 ' + (bodies.length + 1).toString() + '\n'));
  out.add(ascii.encode('0000000000 65535 f \n'));
  for (final offset in offsets) {
    out.add(ascii.encode(offset.toString().padLeft(10, '0') + ' 00000 n \n'));
  }
  out.add(
    ascii.encode(
      'trailer\n<< /Size ' + (bodies.length + 1).toString() + ' /Root 1 0 R >>\n'
      'startxref\n' + xrefAt.toString() + '\n%%EOF\n',
    ),
  );
  return out.takeBytes();
}

/// 三页、非零左下角（10 20 210 420）。用非零原点是为了钉住"翻 y 用 /MediaBox
/// 而不是裸页高"，用不对左原点也是同一类错。
const String _mediaBox = '/MediaBox [10 20 210 420]';

Uint8List _plainPdf({String catalogExtra = ''}) {
  final bodies = <String>[
    '<< /Type /Catalog /Pages 2 0 R' + catalogExtra + ' >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
    for (var i = 0; i < 3; i++)
      '<< /Type /Page /Parent 2 0 R ' + _mediaBox + ' /Resources << >> >>',
  ];
  return _pdf(bodies);
}

/// 带一组**间接对象** /Outlines 的文件：
/// 1 catalog / 2 Pages / 3-5 Page / 6 书签根 / 7,8 两条顶层条目。
Uint8List _withOutlinePdf() {
  final bodies = <String>[
    '<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
    for (var i = 0; i < 3; i++)
      '<< /Type /Page /Parent 2 0 R ' + _mediaBox + ' /Resources << >> >>',
    '<< /Type /Outlines /First 7 0 R /Last 8 0 R /Count 2 >>',
    '<< /Title (Existing-A) /Parent 6 0 R /Next 8 0 R /Dest [3 0 R /Fit] >>',
    '<< /Title (Existing-B) /Parent 6 0 R /Prev 7 0 R /Dest [4 0 R /Fit] >>',
  ];
  return _pdf(bodies);
}

/// /Outlines 是**直接字典**（不是间接对象）的形态。子条目照旧是间接对象，只是
/// 没有 /Parent（直接字典没有引用可指）。
Uint8List _withDirectOutlinePdf() {
  final bodies = <String>[
    '<< /Type /Catalog /Pages 2 0 R /Outlines '
        '<< /Type /Outlines /First 6 0 R /Last 7 0 R /Count 2 >> >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>',
    for (var i = 0; i < 3; i++)
      '<< /Type /Page /Parent 2 0 R ' + _mediaBox + ' /Resources << >> >>',
    '<< /Title (Direct-A) /Next 7 0 R /Dest [3 0 R /Fit] >>',
    '<< /Title (Direct-B) /Prev 6 0 R /Dest [3 0 R /Fit] >>',
  ];
  return _pdf(bodies);
}

// ------------------------------------------------------------- 读回工具

class _Read {
  _Read(this.title, this.level, this.pageIndex, this.open);
  final String title;
  final int level;

  /// 0-based 物理页；-1 = 读不到目标页。
  final int pageIndex;
  final bool open;

  @override
  String toString() => 'L' + level.toString() + ' p' + pageIndex.toString() + ' ' + title;
}

List<_Read> _readBack(Uint8List bytes) {
  final doc = pd.PdfDocument.open(bytes);
  final out = <_Read>[];
  void walk(List<pd.PdfOutlineItem> items, int level) {
    for (final it in items) {
      out.add(_Read(it.title, level, it.destination?.pageIndex ?? -1, it.open));
      walk(it.children, level + 1);
    }
  }

  walk(pd.PdfOutline.of(doc).items, 1);
  return out;
}

double _num(cos.CosDocument c, cos.CosObject? o) {
  final v = c.resolve(o);
  if (v is cos.CosInteger) return v.value.toDouble();
  if (v is cos.CosReal) return v.value;
  throw StateError('不是数字: ' + v.runtimeType.toString());
}

/// 第 [pageIndex] 页上所有 /Link 的 ( /Rect, 目标页 0-based )。
List<({List<double> rect, int targetPage})> _links(Uint8List bytes, int pageIndex) {
  final doc = pd.PdfDocument.open(bytes);
  final c = doc.cos;
  final out = <({List<double> rect, int targetPage})>[];
  final annots = c.resolve(doc.page(pageIndex).dict['Annots']);
  if (annots is! cos.CosArray) return out;
  for (var i = 0; i < annots.length; i++) {
    final a = c.resolve(annots[i]);
    if (a is! cos.CosDictionary) continue;
    final subtype = c.resolve(a['Subtype']);
    if (subtype is! cos.CosName || subtype.value != 'Link') continue;
    final rectMax = c.resolve(a['Rect']);
    final rect = <double>[
      for (var k = 0; k < 4 && rectMax is cos.CosArray; k++) _num(c, rectMax[k]),
    ];
    var target = -1;
    final action = c.resolve(a['A']);
    if (action is cos.CosDictionary) {
      final d = c.resolve(action['D']);
      if (d is cos.CosArray && d.length > 0) {
        final ref = d[0];
        if (ref is cos.CosReference) {
          for (var p = 0; p < doc.pageCount; p++) {
            if (c.referenceTo(doc.page(p).dict)?.objectNumber == ref.objectNumber) {
              target = p;
            }
          }
        }
      }
    }
    out.add((rect: rect, targetPage: target));
  }
  return out;
}

void main() {
  group('planRectToPdfRect：左上原点 y 向下 -> PDF 左下原点 y 向上', () {
    test('y 用 mediaBox.top 翻，x 加 mediaBox.left（非零左下角）', () {
      final mb = pd.PdfRect(10, 20, 210, 420);
      final got = planRectToPdfRect(const Rect.fromLTRB(100, 200, 400, 220), mb);
      // bottom = mediaBox.top - rect.bottom = 420-220 = 200
      // top    = mediaBox.top - rect.top    = 420-200 = 220
      expect(got.left, 110);
      expect(got.right, 410);
      expect(got.bottom, 200);
      expect(got.top, 220);
      expect(got.height, 20); // 与计划矩形等高，方向没翻反
    });

    test('页顶的矩形落在 /Rect 顶部而不是底部', () {
      final mb = pd.PdfRect(10, 20, 210, 420);
      final nearTop = planRectToPdfRect(const Rect.fromLTRB(0, 0, 50, 10), mb);
      final nearBottom = planRectToPdfRect(const Rect.fromLTRB(0, 190, 50, 200), mb);
      expect(nearTop.top, 420);
      expect(nearTop.bottom, 410);
      // y=190..200（离页顶 190pt）-> [220, 230]；翻反了会变成 [190, 200]
      expect(nearBottom.bottom, 220);
      expect(nearBottom.top, 230);
    });
  });

  group('写内链：落到 PDF 里的 /Rect 与目标页', () {
    test('/Rect 逐位等于翻好的计划矩形，/A /D 指向目标页', () {
      final input = _plainPdf();
      final res = writeOutline(
        inputBytes: input,
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[
          InternalLinkSpec(
            pageIndex: 0,
            rect: Rect.fromLTRB(100, 200, 400, 220),
            targetPageIndex: 2,
          ),
        ],
      );
      final links = _links(res.bytes, 0);
      expect(links.length, 1);
      expect(links.single.rect, <double>[110, 200, 410, 220]);
      expect(links.single.targetPage, 2);
      expect(res.linksAdded, 1);
    });

    test('多条内链各写各的，不会串页', () {
      final input = _plainPdf();
      final res = writeOutline(
        inputBytes: input,
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[
          InternalLinkSpec(pageIndex: 0, rect: Rect.fromLTRB(0, 0, 10, 10), targetPageIndex: 1),
          InternalLinkSpec(pageIndex: 0, rect: Rect.fromLTRB(0, 20, 10, 30), targetPageIndex: 2),
          InternalLinkSpec(pageIndex: 1, rect: Rect.fromLTRB(0, 20, 10, 30), targetPageIndex: 0),
        ],
      );
      expect(_links(res.bytes, 0).map((l) => l.targetPage).toList(), <int>[1, 2]);
      expect(_links(res.bytes, 1).map((l) => l.targetPage).toList(), <int>[0]);
      // 第 1 页那条的点 y 与第 0 页第二条一致（同一个计划口径）
      expect(_links(res.bytes, 0)[1].rect, _links(res.bytes, 1)[0].rect);
    });
  });

  group('写书签：层级 / 折叠 / 目标页', () {
    test('三层嵌套与 /Count 折叠（expandChildren 默认 false）', () {
      final input = _plainPdf();
      final res = writeOutline(
        inputBytes: input,
        bookmarks: const <TocBookmarkSpec>[
          TocBookmarkSpec(title: '第一章', level: 1, pageIndex: 0),
          TocBookmarkSpec(title: '1.1 节', level: 2, pageIndex: 1),
          TocBookmarkSpec(title: '1.1.1 小节', level: 3, pageIndex: 2),
          TocBookmarkSpec(title: '第二章', level: 1, pageIndex: 2),
        ],
      );
      final back = _readBack(res.bytes);
      expect(back.map((b) => b.title).toList(), <String>['第一章', '1.1 节', '1.1.1 小节', '第二章']);
      expect(back.map((b) => b.level).toList(), <int>[1, 2, 3, 1]);
      expect(back.map((b) => b.pageIndex).toList(), <int>[0, 1, 2, 2]);
      // 有子项的条目默认折叠（/Count 取负），读者看到的就是一级条目
      expect(back[0].open, isFalse);
      expect(back[1].open, isFalse);
    });

    test('expandChildren: true -> /Count 取正（默认展开）', () {
      final input = _plainPdf();
      final res = writeOutline(
        inputBytes: input,
        bookmarks: const <TocBookmarkSpec>[
          TocBookmarkSpec(title: '章', level: 1, pageIndex: 0),
          TocBookmarkSpec(title: '节', level: 2, pageIndex: 1),
        ],
        expandChildren: true,
      );
      expect(_readBack(res.bytes)[0].open, isTrue);
    });

    test('生僻字 / emoji 标题逐字回读', () {
      const weird = '第三章 䶮𠀀字🙂标题（测试）';
      final res = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[
          TocBookmarkSpec(title: weird, level: 1, pageIndex: 0),
        ],
      );
      expect(_readBack(res.bytes).single.title, weird);
    });
  });

  group('原子性：任何一步失败都不产出字节', () {
    test('书签页码越界 -> ArgumentError，且输入不被改动', () {
      final input = _plainPdf();
      final before = Uint8List.fromList(input);
      expect(
        () => writeOutline(
          inputBytes: input,
          bookmarks: const <TocBookmarkSpec>[
            TocBookmarkSpec(title: 'ok', level: 1, pageIndex: 0),
            TocBookmarkSpec(title: '越界', level: 1, pageIndex: 99),
          ],
        ),
        throwsArgumentError,
      );
      expect(input, before);
      // 输入本来就没有书签：失败没有留下任何"半棵树"
      expect(_readBack(input), isEmpty);
    });

    test('内链目标页越界 -> 在动任何状态之前就抛（书签一条都没写进去）', () {
      final input = _plainPdf();
      expect(
        () => writeOutline(
          inputBytes: input,
          bookmarks: const <TocBookmarkSpec>[
            TocBookmarkSpec(title: '会先被加进内存', level: 1, pageIndex: 0),
          ],
          links: const <InternalLinkSpec>[
            InternalLinkSpec(pageIndex: 0, rect: Rect.fromLTRB(0, 0, 10, 10), targetPageIndex: -1),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('失败之后同一次调用链上再写一次仍然干净', () {
      final input = _plainPdf();
      expect(
        () => writeOutline(
          inputBytes: input,
          bookmarks: const <TocBookmarkSpec>[TocBookmarkSpec(title: 'x', level: 1, pageIndex: 5)],
        ),
        throwsArgumentError,
      );
      final ok = writeOutline(
        inputBytes: input,
        bookmarks: const <TocBookmarkSpec>[TocBookmarkSpec(title: 'y', level: 1, pageIndex: 0)],
      );
      expect(_readBack(ok.bytes).map((b) => b.title).toList(), <String>['y']);
    });
  });

  group('追加 / 清空重建', () {
    test('追加：原有 /Outlines 原样保留，新条目接在后面', () {
      final res = writeOutline(
        inputBytes: _withOutlinePdf(),
        bookmarks: const <TocBookmarkSpec>[
          TocBookmarkSpec(title: '新增', level: 1, pageIndex: 2),
        ],
      );
      final back = _readBack(res.bytes);
      expect(back.map((b) => b.title).toList(), <String>['Existing-A', 'Existing-B', '新增']);
      expect(back[0].pageIndex, 0);
      expect(back[1].pageIndex, 1);
      expect(res.removedExisting, 0);
    });

    test('clearFirst：顶层条目全清（子树一起走），只剩新写的', () {
      final res = writeOutline(
        inputBytes: _withOutlinePdf(),
        bookmarks: const <TocBookmarkSpec>[
          TocBookmarkSpec(title: '重写-1', level: 1, pageIndex: 0),
          TocBookmarkSpec(title: '重写-1.1', level: 2, pageIndex: 1),
        ],
        clearFirst: true,
      );
      final back = _readBack(res.bytes);
      expect(back.map((b) => b.title).toList(), <String>['重写-1', '重写-1.1']);
      expect(back.map((b) => b.level).toList(), <int>[1, 2]);
      expect(res.removedExisting, 2);
    });

    test('clearFirst 对「/Outlines 是直接字典」的输入同样有效', () {
      final res = writeOutline(
        inputBytes: _withDirectOutlinePdf(),
        bookmarks: const <TocBookmarkSpec>[
          TocBookmarkSpec(title: '直接字典-新', level: 1, pageIndex: 0),
        ],
        clearFirst: true,
      );
      expect(_readBack(res.bytes).map((b) => b.title).toList(), <String>['直接字典-新']);
      expect(res.removedExisting, 2);
    });

    test('直接字典输入追加也能写（不用再把 /Outlines 改成间接对象）', () {
      final res = writeOutline(
        inputBytes: _withDirectOutlinePdf(),
        bookmarks: const <TocBookmarkSpec>[
          TocBookmarkSpec(title: '追加', level: 1, pageIndex: 1),
        ],
      );
      expect(
        _readBack(res.bytes).map((b) => b.title).toList(),
        <String>['Direct-A', 'Direct-B', '追加'],
      );
    });
  });

  group('增量语义：输出 = 原文 + 追加段', () {
    test('输出前缀与输入逐字节相同，体积增量 = tailBytes', () {
      final input = _withOutlinePdf();
      final res = writeOutline(
        inputBytes: input,
        bookmarks: const <TocBookmarkSpec>[TocBookmarkSpec(title: 'a', level: 1, pageIndex: 0)],
        links: const <InternalLinkSpec>[
          InternalLinkSpec(pageIndex: 0, rect: Rect.fromLTRB(0, 0, 10, 10), targetPageIndex: 1),
        ],
      );
      expect(res.bytes.sublist(0, input.length), input);
      expect(res.bytes.length, input.length + res.tailBytes);
      expect(res.bytesIn, input.length);
    });

    test('输入 List<int> 也能吃（不是 Uint8List 时内部再包一层）', () {
      final input = _plainPdf();
      final res = writeOutline(
        inputBytes: List<int>.of(input),
        bookmarks: const <TocBookmarkSpec>[TocBookmarkSpec(title: 'b', level: 1, pageIndex: 0)],
      );
      expect(_readBack(res.bytes).single.title, 'b');
      expect(res.bytes.sublist(0, input.length), input);
    });
  });

  group('内链去重：linksOnly 的幂等性', () {
    // 计划矩形（左上原点、y 向下）；mediaBox 是 [10 20 210 420]，翻成 PDF 原生
    // 之后 /Rect = [110, 200, 410, 220]。
    const planA = InternalLinkSpec(
      pageIndex: 0,
      rect: Rect.fromLTRB(100, 200, 400, 220),
      targetPageIndex: 2,
    );

    test('同一份计划写第二遍 -> 0 条新增，/Link 不翻倍', () {
      final once = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA],
      );
      expect(once.linksAdded, 1);
      expect(once.linksSkippedAsDuplicate, 0);

      final twice = writeOutline(
        inputBytes: once.bytes,
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA],
      );
      expect(twice.linksAdded, 0, reason: '第 2 次运行必须一条都不写');
      expect(twice.linksSkippedAsDuplicate, 1);
      expect(_links(twice.bytes, 0).length, 1, reason: 'PDF 里的 /Link 总数不能增长');
      expect(_links(twice.bytes, 0).single.rect, <double>[110, 200, 410, 220]);
    });

    test('跑三次仍然是 1 条（幂等，不是"只挡第二遍"）', () {
      var bytes = _plainPdf();
      for (var i = 0; i < 3; i++) {
        bytes = writeOutline(
          inputBytes: bytes,
          bookmarks: const <TocBookmarkSpec>[],
          links: const <InternalLinkSpec>[planA],
        ).bytes;
        expect(_links(bytes, 0).length, 1,
            reason: '第 ' + (i + 1).toString() + ' 次之后');
      }
    });

    test('dedupeExistingLinks: false -> 纯追加的旧行为（2 条）', () {
      final once = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA],
      );
      final twice = writeOutline(
        inputBytes: once.bytes,
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA],
        dedupeExistingLinks: false,
      );
      expect(twice.linksAdded, 1);
      expect(twice.linksSkippedAsDuplicate, 0);
      expect(_links(twice.bytes, 0).length, 2);
    });

    test('部分重叠（IoU 0.5）照常写：不替用户删改他自己那条链接', () {
      // 同页、同目标页，点区整体下移 6pt（行高 20pt 的 30%）-> IoU = 0.5。
      const shifted = InternalLinkSpec(
        pageIndex: 0,
        rect: Rect.fromLTRB(100, 206, 400, 226),
        targetPageIndex: 2,
      );
      final once = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[shifted],
      );
      final twice = writeOutline(
        inputBytes: once.bytes,
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA],
      );
      expect(twice.linksSkippedAsDuplicate, 0, reason: 'IoU 0.5 不算重复');
      expect(twice.linksAdded, 1);
      final both = _links(twice.bytes, 0);
      expect(both.length, 2);
      // 原有那条原封不动：下移 6pt，翻成 PDF 原生 y 也整体下移 6
      expect(both.first.rect, <double>[110, 194, 410, 214]);
    });

    test('同页但目标页不同 -> 照常写（判据要「目标页 + 矩形」两条都满足）', () {
      final once = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[
          InternalLinkSpec(
            pageIndex: 0,
            rect: Rect.fromLTRB(100, 200, 400, 220),
            targetPageIndex: 1,
          ),
        ],
      );
      final twice = writeOutline(
        inputBytes: once.bytes,
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA],
      );
      expect(twice.linksAdded, 1);
      expect(twice.linksSkippedAsDuplicate, 0);
    });

    test('同一次调用里的重复计划只写一条（第 1 次与第 2 次结果一致）', () {
      final res = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA, planA],
      );
      expect(res.linksAdded, 1);
      expect(res.linksSkippedAsDuplicate, 1);
      expect(_links(res.bytes, 0).length, 1);
    });

    test('只跳过重复的，别的计划照写', () {
      const second = InternalLinkSpec(
        pageIndex: 0,
        rect: Rect.fromLTRB(100, 300, 400, 320),
        targetPageIndex: 1,
      );
      final once = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA, second],
      );
      expect(_links(once.bytes, 0).length, 2);
      final twice = writeOutline(
        inputBytes: once.bytes,
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[planA, second],
      );
      expect(twice.linksSkippedAsDuplicate, 2);
      expect(twice.linksAdded, 0);
      expect(_links(twice.bytes, 0).length, 2);
    });
  });

  group('linkRectIou / 已有注解读取', () {
    test('IoU：完全重合 = 1，位移半高 = 1/3，不相交 = 0', () {
      const a = pd.PdfRect(0, 0, 100, 10);
      expect(linkRectIou(a, a), 1);
      // 下移 5（半高）：交 5*100，并 15*100 -> 1/3
      expect(linkRectIou(a, const pd.PdfRect(0, 5, 100, 15)), closeTo(1 / 3, 1e-9));
      expect(linkRectIou(a, const pd.PdfRect(0, 20, 100, 30)), 0);
      // 退化矩形（面积 0）不参与比较
      expect(linkRectIou(a, const pd.PdfRect(0, 0, 0, 0)), 0);
    });

    test('readExistingLinkAnnots 只认站内 /GoTo，URI 链接不算内链', () {
      // 一条 /URI 的 /Link：pdf_document 解析得出来，但没有目标页。
      final uriOnly = _pdf(<String>[
        '<< /Type /Catalog /Pages 2 0 R >>',
        '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
        '<< /Type /Page /Parent 2 0 R /MediaBox [10 20 210 420] /Resources << >> /Annots [4 0 R] >>',
        '<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] /A << /S /URI /URI (https://example.com) >> >>',
      ]);
      expect(countLinkAnnotations(uriOnly), 1);
      expect(readExistingLinkAnnots(pd.PdfDocument.open(uriOnly), 0), isEmpty);

      final internal = writeOutline(
        inputBytes: _plainPdf(),
        bookmarks: const <TocBookmarkSpec>[],
        links: const <InternalLinkSpec>[
          InternalLinkSpec(
            pageIndex: 0,
            rect: Rect.fromLTRB(100, 200, 400, 220),
            targetPageIndex: 2,
          ),
        ],
      ).bytes;
      final found = readExistingLinkAnnots(pd.PdfDocument.open(internal), 0);
      expect(found.length, 1);
      expect(found.single.targetPageIndex, 2);
      expect(found.single.rect, const pd.PdfRect(110, 200, 410, 220));
      expect(countLinkAnnotations(internal), 1);
      expect(countLinkAnnotations(_plainPdf()), 0);
    });
  });
}
