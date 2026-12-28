import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/excerpt/excerpt_contract.dart';
import 'package:notecraft/proto/fixture/fake_book.dart';
import 'package:notecraft/proto/ink/ink_capture.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';
import 'package:notecraft/proto/proto_shell.dart';
import 'package:notecraft/proto/proto_store.dart';

/// 端到端验收图：把原型外壳整个渲染成 PNG。
///
/// 跑法：
///   cd H:\DSH workspace\notecraft\app
///   $env:TEMP='H:\DSH workspace\.tmp'
///   H:\dev\flutter\bin\flutter.bat test tool/ink_shell_shot.dart --update-goldens
/// 产出：notecraft\design\proto-shell.png
///
/// 为什么用 golden 而不是 Listener 截图：golden 直接在测试进程里把 widget 树光栅化，
/// 不需要真实窗口，也不受 DPI / 窗口遮挡影响，是这条链路唯一的可重复验收手段。
const double kW = 1180;
const double kH = 780;

/// 造一条像手写的笔迹：正弦中轴 + 手抖 + 两端轻中间重的压力。
InkStroke stroke({
  required String id,
  required String pageId,
  required double x0,
  required double y0,
  required double w,
  required double amp,
  required double phase,
  required Brush brush,
}) {
  final InkDraft d = InkDraft(pageId: pageId, brush: brush, startedAt: 0);
  const int n = 90;
  for (int i = 0; i < n; i++) {
    final double t = i / (n - 1);
    final double x = x0 + w * t;
    final double y = y0 + math.sin(t * math.pi * 2.0 + phase) * amp + math.cos(t * 41) * 0.35;
    final double p = (0.10 + 0.85 * math.sin(t * math.pi)).clamp(0.0, 1.0);
    d.add(InkRawSample(x: x, y: y, pressure: p, t: i * 8, isPen: true));
  }
  return d.commit(id: id, createdAt: 1);
}

/// 返回同一本书 + 基于它的数据。**两者必须配对**：摘录的文本指纹来自这本书的 lineAt。
(FakeBook, ProtoDoc) seeded() {
  final FakeBook book = FakeBook(lineFraction: 0.58);
  final ProtoDoc doc = ProtoDoc();

  doc.excerpts.add(Excerpt.fromRuns(
    id: 'e1',
    docId: 'fake',
    runs: <ExcerptRun>[
      ExcerptRun(
        start: const BookLocator(chapter: 0, block: 1, charOffset: 4),
        end: const BookLocator(chapter: 0, block: 1, charOffset: 17),
        text: book.lineAt(1).substring(4, 17),
      ),
    ],
    text: book.lineAt(1).substring(4, 17),
    kind: ExcerptKind.highlight,
    color: 0xFFFFE082,
    createdAt: 1,
  ));

  doc.excerpts.add(Excerpt.fromRuns(
    id: 'e2',
    docId: 'fake',
    runs: <ExcerptRun>[
      ExcerptRun(
        start: const BookLocator(chapter: 0, block: 4, charOffset: 0),
        end: const BookLocator(chapter: 0, block: 4, charOffset: 20),
        text: book.lineAt(4),
      ),
    ],
    text: book.lineAt(4),
    kind: ExcerptKind.underline,
    color: 0xFF4FC3F7,
    createdAt: 2,
  ));

  // 这条故意给不存在的文本：要看到它进「未定位」列表 ——
  // 这是 §A4「宁可不画也不画错」的可视证明。
  doc.excerpts.add(Excerpt.fromRuns(
    id: 'e3',
    docId: 'fake',
    runs: const <ExcerptRun>[
      ExcerptRun(
        start: BookLocator(chapter: 0, block: 7, charOffset: 0),
        end: BookLocator(chapter: 0, block: 7, charOffset: 9),
        text: '这段文字已经不在书里了',
      ),
    ],
    text: '这段文字已经不在书里了',
    kind: ExcerptKind.wavy,
    color: 0xFF81C784,
    createdAt: 3,
  ));

  // ★ 多段摘录：同一条高亮由三段不连续的区间组成（Ctrl 多选）。
  // 图上必须能看出 P1L3 的 2..7 与 13..18 之间那道 7..13 的空隙**没有被涂色** ——
  // 一旦并框，那道空隙会被整块染色，这是多段高亮最常见的 bug（§E3-1）。
  final List<ExcerptRun> multi = <ExcerptRun>[
    ExcerptRun(
      start: const BookLocator(chapter: 0, block: 2, charOffset: 2),
      end: const BookLocator(chapter: 0, block: 2, charOffset: 7),
      text: book.lineAt(2).substring(2, 7),
    ),
    ExcerptRun(
      start: const BookLocator(chapter: 0, block: 2, charOffset: 13),
      end: const BookLocator(chapter: 0, block: 2, charOffset: 18),
      text: book.lineAt(2).substring(13, 18),
    ),
    ExcerptRun(
      start: const BookLocator(chapter: 0, block: 3, charOffset: 0),
      end: const BookLocator(chapter: 0, block: 3, charOffset: 6),
      text: book.lineAt(3).substring(0, 6),
    ),
  ];
  doc.excerpts.add(Excerpt.fromRuns(
    id: 'e6',
    docId: 'fake',
    runs: multi,
    text: multi.map((ExcerptRun r) => r.text).join(),
    kind: ExcerptKind.highlight,
    color: 0xFFBA68C8,
    createdAt: 6,
  ));

  // 另外两条能定位的摘录，让「波浪」和「删除线」两种样式也能在图上核对。
  doc.excerpts.add(Excerpt.fromRuns(
    id: 'e4',
    docId: 'fake',
    runs: <ExcerptRun>[
      ExcerptRun(
        start: const BookLocator(chapter: 0, block: 5, charOffset: 5),
        end: const BookLocator(chapter: 0, block: 5, charOffset: 18),
        text: book.lineAt(5).substring(5, 18),
      ),
    ],
    text: book.lineAt(5).substring(5, 18),
    kind: ExcerptKind.wavy,
    color: 0xFF81C784,
    createdAt: 4,
  ));
  doc.excerpts.add(Excerpt.fromRuns(
    id: 'e5',
    docId: 'fake',
    runs: <ExcerptRun>[
      ExcerptRun(
        start: const BookLocator(chapter: 0, block: 6, charOffset: 0),
        end: const BookLocator(chapter: 0, block: 6, charOffset: 12),
        text: book.lineAt(6).substring(0, 12),
      ),
    ],
    text: book.lineAt(6).substring(0, 12),
    kind: ExcerptKind.strike,
    color: 0xFFE57373,
    createdAt: 5,
  ));

  // 笔迹：三笔钢笔（压感可见）+ 一条荧光笔横线。
  final InkPage page = doc.pageFor('fake:0');
  page.add(stroke(
    id: 's1', pageId: 'fake:0',
    x0: 52, y0: 418, w: 250, amp: 11, phase: 0.2, brush: Brushes.pen,
  ));
  page.add(stroke(
    id: 's2', pageId: 'fake:0',
    x0: 74, y0: 468, w: 286, amp: 15, phase: 1.4, brush: Brushes.pen,
  ));
  page.add(stroke(
    id: 's3', pageId: 'fake:0',
    x0: 110, y0: 522, w: 200, amp: 7, phase: 2.7, brush: Brushes.pencil,
  ));
  return (book, doc);
}

Future<void> loadFont() async {
  final FontLoader loader = FontLoader('NotoSansSC');
  loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
  await loader.load();
}

void main() {
  testWidgets('原型外壳整屏', (WidgetTester tester) async {
    await loadFont();
    final (FakeBook seededBook, ProtoDoc seededDoc) = seeded();
    tester.view.physicalSize = const Size(kW, kH);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          useMaterial3: true,
          fontFamily: kProtoFontFamily,
        ),
        home: ProtoShell(store: MemoryProtoStore(seededDoc), book: seededBook),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(ProtoShell),
      matchesGoldenFile('../../design/proto-shell.png'),
    );
  });
}