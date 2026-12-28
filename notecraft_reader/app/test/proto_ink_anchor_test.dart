import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/engines/book_locator.dart';
import 'package:notecraft/proto/anchor/anchor.dart';
import 'package:notecraft/proto/ink/ink_contract.dart';

/// 内存假书：0..pages-1 页存在，每页只有一行 200x20 的文字框（40,120 起）。
/// 只看定位，不做排版 —— project 不读 style，所以它抛。
class FakeBook implements LocatableBook {
  FakeBook({this.pages = 2});
  final int pages;
  @override
  BookLocator? locatorAtPage(int page) =>
      page < 0 || page >= pages ? null : BookLocator(chapter: 0, block: page);
  @override
  Future<BookLocator?> locatorAt(int page, Offset pagePoint) async => locatorAtPage(page);
  @override
  Future<int> pageOf(BookLocator locator) async => locator.block;
  @override
  Future<BookSelection?> selectionBetween(BookLocator a, BookLocator b) async =>
      BookSelection(start: a, end: b, text: 'note', quads: <SelectionQuad>[
        SelectionQuad(page: a.block, rect: const Rect.fromLTWH(40, 120, 200, 20)),
      ]);
  @override
  BookStyle get style => throw UnimplementedError('假书不排版');
  @override
  Future<void> applyStyle(BookStyle style) async {}
  @override
  int get chapterCount => 1;
  @override
  Future<String> chapterTitle(int chapter) async => '第 ${chapter + 1} 章';
}

const Size kPaper = Size(420, 630); // PageSize.ebook（§D1）

/// 一笔固定形状的采样，第一个点正好落在 [at]（= 落笔时的锚点位置）。
InkStroke strokeAt(Offset at, {Anchor? anchor}) {
  const List<Offset> shape = <Offset>[
    Offset(0, 0),
    Offset(10, 5),
    Offset(25, 0),
    Offset(40, 10),
  ];
  return InkStroke(
    id: 's1',
    pageId: 'p0',
    brush: Brushes.pen,
    createdAt: 0,
    anchor: anchor,
    points: <InkPoint>[
      for (int i = 0; i < shape.length; i++)
        InkPoint(
          x: at.dx + shape[i].dx,
          y: at.dy + shape[i].dy,
          pressure: 0.5,
          t: i,
        ),
    ],
  );
}

void expectOffset(Offset actual, Offset expected, {double eps = 1e-9}) {
  expect(actual.dx, closeTo(expected.dx, eps));
  expect(actual.dy, closeTo(expected.dy, eps));
}

void main() {
  final FakeBook book = FakeBook();

  test('① 无锚的老笔画：project 原样返回，坐标一个不差', () async {
    final InkStroke s = strokeAt(const Offset(100, 300));
    final List<Offset>? out =
        await s.project(AnchorContext(book: book, pageFrame: kPaper));
    expect(out, isNotNull);
    expect(out!.length, s.points.length);
    for (int i = 0; i < s.points.length; i++) {
      expect(out[i], s.points[i].offset); // 精确相等，不是近似
    }
    // 老数据里不该出现 'a' 字段
    expect(s.toJson().containsKey('a'), isFalse);
  });

  test('② 页锚 + 换纸张尺寸：锚点位置按比例翻倍（跟纸走，不是死坐标）', () async {
    final PageAnchor a = PageAnchor(
      docId: 'd',
      page: 0,
      u: 0.25,
      v: 0.5,
      pageW: kPaper.width,
      pageH: kPaper.height,
    );
    // 落笔时的锚点位置：(0.25*420, 0.5*630) = (105, 315)
    expectOffset(a.pointIn(kPaper), const Offset(105, 315));
    final InkStroke s = strokeAt(const Offset(105, 315), anchor: a);

    final List<Offset> small =
        (await s.project(AnchorContext(book: book, pageFrame: kPaper)))!;
    final List<Offset> big = (await s.project(AnchorContext(
      book: book,
      pageFrame: const Size(840, 1260), // 纸张翻倍
    )))!;

    expectOffset(small.first, const Offset(105, 315));
    expectOffset(big.first, const Offset(210, 630)); // 正好翻倍
    expectOffset(big.first, small.first * 2);

    // 整体平移 ⟹ 内部形状一模一样（没有被拉变形）
    for (int i = 1; i < s.points.length; i++) {
      expectOffset(big[i] - big.first, small[i] - small.first);
    }
  });

  test('③ 页锚 + 旋转：整体跟着转，笔画内部形状不变', () async {
    final PageAnchor a = PageAnchor(
      docId: 'd',
      page: 0,
      u: 0.25,
      v: 0.5,
      pageW: kPaper.width,
      pageH: kPaper.height,
    );
    final InkStroke s = strokeAt(const Offset(105, 315), anchor: a);

    final List<Offset> flat =
        (await s.project(AnchorContext(book: book, pageFrame: kPaper)))!;
    final List<Offset> turned = (await s.project(
      AnchorContext(book: book, pageFrame: kPaper, rotation: 90),
    ))!;

    // 转屏后位置变了，且正是锚在当前页框里的位置
    expect(turned.first, isNot(flat.first));
    expectOffset(turned.first, a.pointIn(kPaper, rotationOverride: 90));

    // 形状不变：两两相邻点的距离一模一样的
    for (int i = 1; i < s.points.length; i++) {
      expect(
        (turned[i] - turned[i - 1]).distance,
        closeTo((flat[i] - flat[i - 1]).distance, 1e-9),
      );
    }
  });

  test('④ 锚解析不出来（页号越界）→ project 返回 null', () async {
    final PageAnchor gone = PageAnchor(
      docId: 'd',
      page: 7, // 假书只有 2 页
      u: 0.25,
      v: 0.5,
      pageW: kPaper.width,
      pageH: kPaper.height,
    );
    await expectLater(
      strokeAt(const Offset(105, 315), anchor: gone)
          .project(AnchorContext(book: book, pageFrame: kPaper)),
      completion(isNull),
    );

    // 页边锚同理：那一行取不到（指纹为空）→ 不画
    const MarginAnchor drifted = MarginAnchor(
      docId: 'd',
      locator: BookLocator(chapter: 0, block: 0),
      anchorText: '',
      side: 'left',
      dx: 12,
      dy: 4,
    );
    await expectLater(
      strokeAt(const Offset(400, 200), anchor: drifted)
          .project(AnchorContext(book: book, pageFrame: kPaper)),
      completion(isNull),
    );
  });

  test('⑤ JSON 往返：带锚的笔画 toJson→fromJson→project 结果一致', () async {
    final List<Anchor> anchors = <Anchor>[
      PageAnchor(
        docId: 'd',
        page: 0,
        u: 0.25,
        v: 0.5,
        pageW: kPaper.width,
        pageH: kPaper.height,
        rotation: 90,
      ),
      TextRangeAnchor(
        docId: 'd',
        runs: <TextRange>[
          const TextRange(
            start: BookLocator(chapter: 0, block: 0),
            end: BookLocator(chapter: 0, block: 0, charOffset: 4),
          ),
        ],
        fingerprint: TextRangeAnchor.fingerprintOf(<String>['note']),
      ),
      const MarginAnchor(
        docId: 'd',
        locator: BookLocator(chapter: 0, block: 0),
        anchorText: 'note',
        side: 'left',
        dx: 12,
        dy: 4,
      ),
      PairAnchor(
        a: PageAnchor(
          docId: 'd',
          page: 0,
          u: 0.1,
          v: 0.2,
          pageW: kPaper.width,
          pageH: kPaper.height,
        ),
        b: const MarginAnchor(
          docId: 'd',
          locator: BookLocator(chapter: 0, block: 0),
          anchorText: 'note',
          side: 'right',
          dx: 8,
          dy: 12,
        ),
      ),
    ];

    for (final Anchor a in anchors) {
      final InkStroke s = strokeAt(const Offset(105, 315), anchor: a);
      final InkStroke back = InkStroke.fromJson(s.toJson());
      expect(back.anchor, isNotNull, reason: '${a.runtimeType} 没被解码出来');
      expect(back.anchor.runtimeType, a.runtimeType);
      expect(back.pageId, s.pageId);
      expect(back.points.length, s.points.length);

      final List<Offset>? before =
          await s.project(AnchorContext(book: book, pageFrame: kPaper));
      final List<Offset>? after =
          await back.project(AnchorContext(book: book, pageFrame: kPaper));
      expect(before, isNotNull, reason: '${a.runtimeType} 投影失败');
      expect(after!.length, before!.length);
      for (int i = 0; i < before.length; i++) {
        expectOffset(after[i], before[i], eps: 1e-6);
      }
    }
  });
}
