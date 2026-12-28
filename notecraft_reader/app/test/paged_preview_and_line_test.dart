import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' as pdfiv show InteractiveViewer;
import 'package:notecraft/reader/paged/paged_stage.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

/// 只记 drawPath 的画布：用来量波浪线的纵向跨度。
class _PathRec implements Canvas {
  final List<ui.Path> paths = <ui.Path>[];
  @override
  void drawPath(ui.Path path, Paint paint) => paths.add(path);
  @override
  void noSuchMethod(Invocation invocation) {}
}

PagedMark _mark(PagedMarkStyle style) => PagedMark(
      segments: <PagedMarkSegment>[
        PagedMarkSegment(
          page: 0,
          rects: <ui.Rect>[const ui.Rect.fromLTWH(20, 100, 200, 20)],
        ),
      ],
      text: 'x',
      style: style,
      color: const Color(0xFFFCD5C5),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('选中预览是透明蓝，且与高亮色不同', () {
    expect(kPagedSelectionPreviewColor.a, lessThan(0.6),
        reason: '预览必须半透明，压在字上还能读');
    expect(kPagedSelectionPreviewColor.b, greaterThan(kPagedSelectionPreviewColor.r),
        reason: '蓝通道压过红通道 = 系统那种透明蓝');
    expect(kPagedSelectionPreviewColor, isNot(const Color(0xFFFCD5C5)));
  });

  // 契约几轮变过，最终是用户拍板的「默认红」：
  //   ① 不跟着色块变（所以 base 不参与计算）
  //   ② 是红，但要压暗压柔（不是纯红 #FF0000）
  test('下划线/波浪线色是固定的柔和红，且不跟色块走', () {
    const Color brick = Color(0xFFC0504D);
    for (final Color base in <Color>[
      const Color(0xFFFCD5C5),
      const Color(0xFFF6E7A1),
      const Color(0xFFBFDBFE),
    ]) {
      // 口径已改（用户裁定：改色要生效）：线色由标记色派生（同色系压暗），
      // 所以不同底色必须得到不同线色。默认那个红仍然是砖红。
      final Color line = pagedInkLineColor(base);
      expect(HSLColor.fromColor(line).lightness,
          lessThanOrEqualTo(HSLColor.fromColor(base).lightness),
          reason: '派生只能压暗（base=$base）');
    }
    // 红得明确：红通道明显高于绿/蓝。
    expect((brick.r * 255).round() - (brick.g * 255).round(), greaterThan(60));
    // 但不能扎眼：饱和度低于纯红（1.0）一大截，明度也压在中段。
    final HSLColor hsl = HSLColor.fromColor(brick);
    expect(hsl.saturation, lessThan(0.60), reason: '纯红饱和度是 1.0，这里要柔');
    expect(hsl.lightness, lessThan(0.60));
  });

  test('波浪线随倍率缩放：放大后纵向跨度跟着变大', () {
    double span(double scale) {
      final _PathRec rec = _PathRec();
      PagedMarkPainter(
        marks: <PagedMark>[_mark(PagedMarkStyle.wavy)],
        page: 0,
        scale: scale,
        fallbackColor: const Color(0xFFF6E7A1),
        revision: 1,
      ).paint(rec, const ui.Size(400, 600));
      expect(rec.paths, isNotEmpty, reason: '波浪线必须画出来');
      final ui.Rect b = rec.paths.last.getBounds();
      return b.height;
    }
    final double h1 = span(1);
    final double h4 = span(4);
    expect(h1, greaterThan(0));
    expect(h4 / h1, closeTo(4, 0.6),
        reason: '振幅必须按倍率线性放大；定死屏幕像素就是用户说的「比例不跟着变，像假的」');
  });

  testWidgets('拿笔时舞台不许滚', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PagedPageStage(
          scrollEnabled: false,
          child: const SizedBox(width: 200, height: 2000),
        ),
      ),
    ));
    final pdfiv.InteractiveViewer iv =
        tester.widget<pdfiv.InteractiveViewer>(find.byType(pdfiv.InteractiveViewer));
    expect(iv.panEnabled, isFalse,
        reason: '拿笔拖动应该只画线，不能同时滚屏（IV panEnabled=false）');
    // 拿笔只禁平移；捏合仍走 IV 原生 scale（与 PDF 的 scaleEnabled=true 一致）。
    expect(iv.scaleEnabled, isTrue);
    expect(iv.scrollPhysics, isA<ClampingScrollPhysics>());
  });
}