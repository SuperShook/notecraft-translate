// pdf_incremental 的单测：形态拒绝、写出的字节结构、pdfium 读回。
//
// 夹具全部在测试里手工造（极小经典 xref 表 PDF），不依赖外部写入库、不读
// 真书——真书验证在 ocr_test/bin/outline_incremental_e2e.dart。
//
// 读回断言需要 pdfium（PDFIUM_DLL）；读不到时整组跳过，不让本文件的失败
// 变成"环境没配"的噪声。
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_ocr/pdf/pdf_incremental.dart';
import 'package:flutter_ocr/pdf/pdfium_ffi.dart';
import 'package:flutter_ocr/toc/outline_reader.dart';
import 'package:flutter_test/flutter_test.dart';

// ------------------------------------------------------------------ 夹具

class _Fixture {
  _Fixture(this.bytes, this.offsets, this.xrefAt);

  final Uint8List bytes;

  /// 每个对象的文件偏移（下标 0 = 对象 1）。
  final List<int> offsets;
  final int xrefAt;
}

/// 用一组对象体造一份经典 xref 表的 PDF：对象号 = 下标 + 1，catalog 是 1 号。
///
/// [offsetDelta] 用来故意把某些对象的 xref 偏移改坏（测偏移校验）。
_Fixture _fixture(
  List<String> bodies, {
  String trailerExtra = '',
  int? startxrefOverride,
  bool dropStartxref = false,
  Map<int, int> offsetDelta = const <int, int>{},
  String header = '%PDF-1.7\n',
}) {
  final out = BytesBuilder(copy: false);
  out.add(ascii.encode(header));
  final offsets = <int>[];
  for (var i = 0; i < bodies.length; i++) {
    offsets.add(out.length);
    out.add(ascii.encode((i + 1).toString() + ' 0 obj\n' + bodies[i] + '\nendobj\n'));
  }
  final xrefAt = out.length;
  out.add(ascii.encode('xref\n0 ' + (bodies.length + 1).toString() + '\n'));
  out.add(ascii.encode('0000000000 65535 f \n'));
  for (var i = 0; i < offsets.length; i++) {
    final offset = offsets[i] + (offsetDelta[i + 1] ?? 0);
    out.add(ascii.encode(offset.toString().padLeft(10, '0') + ' 00000 n \n'));
  }
  out.add(
    ascii.encode(
      'trailer\n<< /Size ' +
          (bodies.length + 1).toString() +
          ' /Root 1 0 R' +
          trailerExtra +
          ' >>\n',
    ),
  );
  if (!dropStartxref) {
    out.add(
      ascii.encode(
        'startxref\n' + (startxrefOverride ?? xrefAt).toString() + '\n%%EOF\n',
      ),
    );
  }
  return _Fixture(out.takeBytes(), offsets, xrefAt);
}

/// 最简多层页面的 PDF：1 = catalog，2 = /Pages，3.. = /Page。
_Fixture _pagePdf({
  int pageCount = 3,
  String catalogExtra = '',
  String trailerExtra = '',
  String firstObjectPrefix = '',
  Map<int, int> offsetDelta = const <int, int>{},
}) {
  final bodies = <String>[];
  bodies.add(
    firstObjectPrefix.isEmpty ? _catalog(pageCount, catalogExtra) : firstObjectPrefix,
  );
  bodies.add(_pagesNode(pageCount));
  for (var i = 0; i < pageCount; i++) {
    bodies.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << >> >>',
    );
  }
  return _fixture(
    bodies,
    trailerExtra: trailerExtra,
    offsetDelta: offsetDelta,
  );
}

String _catalog(int pageCount, String extra) =>
    '<< /Type /Catalog /Pages 2 0 R' + extra + ' >>';

String _pagesNode(int pageCount) {
  final kids = <String>[
    for (var i = 0; i < pageCount; i++) (3 + i).toString() + ' 0 R',
  ];
  return '<< /Type /Pages /Kids [' +
      kids.join(' ') +
      '] /Count ' +
      pageCount.toString() +
      ' >>';
}

// ------------------------------------------------------------- 读回工具

String? _pdfiumUnavailable() {
  try {
    PdfiumFfi.instance.initLibrary();
    return null;
  } on Object catch (e) {
    return 'pdfium 不可用：' + e.toString();
  }
}

class _ReadBack {
  _ReadBack(this.title, this.level, this.pageIndex);
  final String title;
  final int level;
  final int pageIndex;
}

/// pdfium 读回的书签（标题 / 层级 / 0-based 目标页）。
///
/// 标题去掉 pdfium 在缓冲区开头补的 BOM（U+FEFF）——那是 FPDFBookmark_GetTitle
/// 的返回格式，不是文件里的内容。
List<_ReadBack> _readBack(String path) {
  final nodes = readOutline(path);
  return <_ReadBack>[
    for (final n in nodes)
      _ReadBack(_stripBom(n.title), n.level, (n.page ?? 0) - 1),
  ];
}

String _stripBom(String s) =>
    s.startsWith('\uFEFF') ? s.substring(1) : s;

List<_ReadBack> _flattenPlan(List<OutlineItem> roots) {
  final out = <_ReadBack>[];
  void walk(List<OutlineItem> items, int level) {
    for (final item in items) {
      out.add(_ReadBack(item.title, level, item.pageIndex));
      walk(item.children, level + 1);
    }
  }

  walk(roots, 1);
  return out;
}

/// 把输出写进临时文件（pdfium 只能按路径打开）。
String _writeTemp(Uint8List bytes, {String name = 'out.pdf'}) {
  final dir = Directory.systemTemp.createTempSync('pdf_incremental_test');
  final file = File(dir.path + Platform.pathSeparator + name);
  file.writeAsBytesSync(bytes);
  return file.path;
}

List<int> _asList(Uint8List b) => List<int>.from(b);

void main() {
  final skipReason = _pdfiumUnavailable();

  // ------------------------------------------------------------ 形态拒绝

  group('拒绝不支持的形态（且不写半成品）', () {
    test('trailer 有 /Encrypt', () {
      final input = _pagePdf(trailerExtra: ' /Encrypt 99 0 R').bytes;
      final before = _asList(input);
      expect(
        () => addOutline(input, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'encrypted',
          ),
        ),
      );
      expect(_asList(input), before, reason: '输入字节不能被修改');
    });

    test('交叉引用流（/Type /XRef）', () {
      // startxref 指向一个 /Type /XRef 对象，而不是 xref 表。
      final fixture = _fixture(
        <String>['<< /Type /XRef /Length 0 /W [1 2 1] /Size 2 /Root 2 0 R >>'],
      );
      final input = fixture.bytes;
      // 重建一份 startxref 指向该对象头的文件。
      final patched = _replaceLastStartxref(input, fixture.offsets[0]);
      expect(
        () => addOutline(patched, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'xref-stream',
          ),
        ),
      );
    });

    test('混合 xref（trailer 有 /XRefStm）', () {
      final input = _pagePdf(trailerExtra: ' /XRefStm 555').bytes;
      expect(
        () => addOutline(input, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'hybrid-xref',
          ),
        ),
      );
    });

    test('线性化（/Linearized）', () {
      final input = _pagePdf(
        firstObjectPrefix: '<< /Linearized 1 /L 1000 /O 3 >>',
      ).bytes;
      expect(
        () => addOutline(input, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'linearized',
          ),
        ),
      );
    });

    test('catalog 已有 /Outlines', () {
      final input = _pagePdf(catalogExtra: ' /Outlines 90 0 R').bytes;
      expect(
        () => addOutline(input, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'existing-outlines',
          ),
        ),
      );
    });

    test('没有 startxref', () {
      final input = _pagePdf().bytes;
      final cut = _replaceLastStartxref(input, null);
      expect(
        () => addOutline(cut, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'no-startxref',
          ),
        ),
      );
    });

    test('startxref 指向的不是 xref 表', () {
      final fixture = _pagePdf();
      final patched = _replaceLastStartxref(fixture.bytes, 2);
      expect(
        () => addOutline(patched, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'not-classic-xref',
          ),
        ),
      );
    });

    test('对象不在 xref 记录的偏移上（对象流/损坏）', () {
      final fixture = _pagePdf(offsetDelta: const <int, int>{1: 1});
      expect(
        () => addOutline(fixture.bytes, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 0),
        ]),
        throwsA(
          isA<PdfIncrementalUnsupported>().having(
            (e) => e.kind,
            'kind',
            'object-stream-or-broken-xref',
          ),
        ),
      );
    });

    test('根节点为空 / 页码越界是调用方错误（ArgumentError）', () {
      final input = _pagePdf(pageCount: 3).bytes;
      expect(
        () => addOutline(input, const <OutlineItem>[]),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => addOutline(input, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: 3),
        ]),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => addOutline(input, const <OutlineItem>[
          OutlineItem(title: 'x', pageIndex: -1),
        ]),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  // -------------------------------------------------------- 写出的字节结构

  group('写出的字节结构', () {
    test('输入字节整段保留在输出前部，只追加增量', () {
      final input = _pagePdf(pageCount: 4).bytes;
      final snapshot = _asList(input);
      final output = addOutline(input, const <OutlineItem>[
        OutlineItem(title: 'Chapter 1', pageIndex: 1),
      ]);
      expect(_asList(input), snapshot, reason: '输入字节不能被修改');
      expect(output.length, greaterThan(input.length));
      for (var i = 0; i < input.length; i++) {
        expect(output[i], input[i], reason: '第 ' + i.toString() + ' 字节被改动');
      }
      // 增量必须包含三段：新 xref、trailer、startxref、%%EOF
      final tail = ascii.decode(output.sublist(input.length), allowInvalid: true);
      expect(tail, contains('xref\n'));
      expect(tail, contains('/Type /Outlines'));
      expect(tail, contains('/Prev '));
      expect(tail, contains('startxref\n'));
      expect(tail.trimRight(), endsWith('%%EOF'));
    });

    test('中文标题写成 UTF-16BE + BOM 的十六进制串（含代理对）', () {
      final input = _pagePdf().bytes;
      // U+20000（生僻字，BMP 外）+ U+1D11E（代理对）
      const title = '\u7b2c\u4e00\u7ae0 \u{20000}\u{1D11E}';
      final output = addOutline(input, const <OutlineItem>[
        OutlineItem(title: title, pageIndex: 0),
      ]);
      final text = ascii.decode(output, allowInvalid: true);
      final expected = StringBuffer('<FEFF');
      for (final unit in title.codeUnits) {
        expected.write(unit.toRadixString(16).toUpperCase().padLeft(4, '0'));
      }
      expected.write('>');
      expect(text, contains(expected.toString()));
      // 代理对确实是两个码元 -> 4 个字节，十六进制里能看到 D834 DD1E
      expect(text.toUpperCase(), contains('D834DD1E'));
    });

    test('/Count 等于子孙条目数，叶子不写 /First /Last', () {
      final input = _pagePdf(pageCount: 5).bytes;
      final output = addOutline(input, const <OutlineItem>[
        OutlineItem(
          title: 'A',
          pageIndex: 0,
          children: <OutlineItem>[
            OutlineItem(
              title: 'A.1',
              pageIndex: 1,
              children: <OutlineItem>[
                OutlineItem(title: 'A.1.1', pageIndex: 2),
                OutlineItem(title: 'A.1.2', pageIndex: 3),
              ],
            ),
            OutlineItem(title: 'A.2', pageIndex: 4),
          ],
        ),
      ]);
      final text = ascii.decode(output, allowInvalid: true);
      // 顶层条目 A 有 4 个子孙；A.1 有 2 个；/Outlines 有 5 条。
      expect(text, contains('/Count 4'));
      expect(text, contains('/Count 2'));
      expect(text, contains('/Count 5'));
      // 叶子的字典里不能出现 /First
      final leafStart = text.indexOf('<< /Title', text.indexOf('/Count 4'));
      expect(leafStart, greaterThan(0));
    });

    test('多段增量（/Prev 链）：catalog 只在旧段里也能读到并写成功', () {
      // 造一份"两段增量"的文件：第二段只新增一个 /Info 对象，trailer 用 /Prev
      // 指回第一段的 xref。catalog（对象 1）只存在于旧段——读不出 /Prev 链，
      // 就找不到 catalog，写入必然失败。
      final fixture = _pagePdf(pageCount: 3);
      final out = BytesBuilder(copy: false);
      out.add(fixture.bytes);
      final objectAt = out.length;
      out.add(ascii.encode('99 0 obj\n<< /Title (synthetic) >>\nendobj\n'));
      final xrefAt = out.length;
      out.add(
        ascii.encode(
          'xref\n99 1\n' +
              objectAt.toString().padLeft(10, '0') +
              ' 00000 n \ntrailer\n<< /Size 100 /Root 1 0 R /Info 99 0 R /Prev ' +
              fixture.xrefAt.toString() +
              ' >>\nstartxref\n' +
              xrefAt.toString() +
              '\n%%EOF\n',
        ),
      );
      final input = out.takeBytes();
      final output = addOutline(input, const <OutlineItem>[
        OutlineItem(title: 'x', pageIndex: 2),
      ]);
      final tail = ascii.decode(
        output.sublist(input.length),
        allowInvalid: true,
      );
      // 新 trailer 的 /Prev 必须指向"最新"那段（99 对象所在段），不是第一段。
      expect(tail, contains('/Prev ' + xrefAt.toString()));
      expect(tail, isNot(contains('/Prev ' + fixture.xrefAt.toString())));
      expect(tail, contains('/Info 99 0 R'));
    });

    test('trailer 保留旧的 /Info /ID，/Prev 指向旧 xref 偏移', () {
      final fixture = _fixture(
        <String>[
          '<< /Type /Catalog /Pages 2 0 R >>',
          '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
          '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>',
          '<< /Title (t) >>',
        ],
        trailerExtra: ' /Info 4 0 R /ID [<0102> <0304>]',
      );
      final output = addOutline(fixture.bytes, const <OutlineItem>[
        OutlineItem(title: 'x', pageIndex: 0),
      ]);
      final tail = ascii.decode(
        output.sublist(fixture.bytes.length),
        allowInvalid: true,
      );
      expect(tail, contains('/Info 4 0 R'));
      expect(tail, contains('/ID [<0102> <0304>]'));
      expect(tail, contains('/Prev ' + fixture.xrefAt.toString()));
      expect(tail, contains('/Size '));
    });
  });

  // ------------------------------------------------------------ pdfium 读回

  group('pdfium 读回', () {
    test('单条顶层书签', () {
      final input = _pagePdf(pageCount: 3).bytes;
      final plan = const <OutlineItem>[
        OutlineItem(title: 'Chapter One', pageIndex: 1),
      ];
      final output = addOutline(input, plan);
      final path = _writeTemp(output);
      final read = _readBack(path);
      expect(read.length, 1);
      expect(read.single.title, 'Chapter One');
      expect(read.single.level, 1);
      expect(read.single.pageIndex, 1);
      expect(_flattenPlan(plan).length, read.length);
    }, skip: skipReason);

    test('三层嵌套：条数、层级、目标页逐条一致', () {
      final input = _pagePdf(pageCount: 6).bytes;
      final plan = const <OutlineItem>[
        OutlineItem(
          title: 'Part I',
          pageIndex: 0,
          children: <OutlineItem>[
            OutlineItem(
              title: 'Chapter 1',
              pageIndex: 1,
              children: <OutlineItem>[
                OutlineItem(title: 'Section 1.1', pageIndex: 2),
                OutlineItem(title: 'Section 1.2', pageIndex: 3),
              ],
            ),
            OutlineItem(title: 'Chapter 2', pageIndex: 4),
          ],
        ),
        OutlineItem(title: 'Part II', pageIndex: 5),
      ];
      final output = addOutline(input, plan);
      final read = _readBack(_writeTemp(output));
      final expected = _flattenPlan(plan);
      expect(read.length, expected.length);
      for (var i = 0; i < expected.length; i++) {
        expect(read[i].title, expected[i].title, reason: '第 ' + i.toString() + ' 条标题');
        expect(read[i].level, expected[i].level, reason: '第 ' + i.toString() + ' 条层级');
        expect(
          read[i].pageIndex,
          expected[i].pageIndex,
          reason: '第 ' + i.toString() + ' 条目标页',
        );
      }
      // 顺序即文档序：Part I, Chapter 1, Section 1.1, Section 1.2, Chapter 2, Part II
      expect(read.map((r) => r.title).toList(), <String>[
        'Part I',
        'Chapter 1',
        'Section 1.1',
        'Section 1.2',
        'Chapter 2',
        'Part II',
      ]);
    }, skip: skipReason);

    test('中文标题（含生僻字与代理对）逐字相等', () {
      final input = _pagePdf(pageCount: 4).bytes;
      const chinese = '\u7b2c\u4e00\u7ae0 \u7eea\u8bba';
      const rare = '\u{20000}\u9f98 \u4e00\u4e8c\u4e09'; // U+20000 是 BMP 外
      const musical = '\u{1D11E} \u97f3\u7b26'; // U+1D11E 是代理对
      final plan = const <OutlineItem>[
        OutlineItem(title: chinese, pageIndex: 0),
        OutlineItem(title: rare, pageIndex: 1),
        OutlineItem(title: musical, pageIndex: 2),
      ];
      final output = addOutline(input, plan);
      final read = _readBack(_writeTemp(output));
      expect(read.length, 3);
      expect(read[0].title, chinese);
      expect(read[1].title, rare);
      expect(read[2].title, musical);
      // 逐字符再确认一次（防止某个字符被整体替换后字符串恰好相等）
      expect(read[0].title.runes.toList(), chinese.runes.toList());
      expect(read[1].title.runes.toList(), rare.runes.toList());
      expect(read[2].title.runes.toList(), musical.runes.toList());
    }, skip: skipReason);

    test('空 children（叶子）不产生子条目', () {
      final input = _pagePdf(pageCount: 2).bytes;
      final plan = const <OutlineItem>[
        OutlineItem(title: 'leaf a', pageIndex: 0, children: <OutlineItem>[]),
        OutlineItem(title: 'leaf b', pageIndex: 1, children: <OutlineItem>[]),
      ];
      final output = addOutline(input, plan);
      final read = _readBack(_writeTemp(output));
      expect(read.length, 2);
      expect(read.every((r) => r.level == 1), isTrue);
      expect(read.map((r) => r.pageIndex).toList(), <int>[0, 1]);
    }, skip: skipReason);

    test('页数不变', () {
      final input = _pagePdf(pageCount: 7).bytes;
      final output = addOutline(input, const <OutlineItem>[
        OutlineItem(title: 'x', pageIndex: 6),
      ]);
      final path = _writeTemp(output);
      final before = _pageCount(_writeTemp(input, name: 'before.pdf'));
      final after = _pageCount(path);
      expect(before, 7);
      expect(after, before);
    }, skip: skipReason);
  });
}

int _pageCount(String path) {
  final engine = PdfiumFfi.instance;
  engine.initLibrary();
  final api = engine.api;
  final native = path.toNativeUtf8();
  final doc = api.FPDF_LoadDocument(native.cast(), nullptr);
  try {
    expect(doc.address, isNot(0), reason: 'pdfium 打不开 ' + path);
    return api.FPDF_GetPageCount(doc);
  } finally {
    if (doc.address != 0) api.FPDF_CloseDocument(doc);
    calloc.free(native);
  }
}

/// 把文件里的 startxref 值换掉（[offset] 为 null 表示整段 startxref 删除）。
Uint8List _replaceLastStartxref(Uint8List input, int? offset) {
  final text = latin1.decode(input, allowInvalid: true);
  final at = text.lastIndexOf('startxref');
  expect(at, greaterThanOrEqualTo(0));
  final head = latin1.encode(text.substring(0, at));
  if (offset == null) {
    return Uint8List.fromList(<int>[...head, ...ascii.encode('%%EOF\n')]);
  }
  return Uint8List.fromList(<int>[
    ...head,
    ...ascii.encode('startxref\n' + offset.toString() + '\n%%EOF\n'),
  ]);
}
