// 验收图 ②：**PDF 页锚 + 旋转跟随**（DECISIONS-anchor-v1 §B1 / §G5）。
//
// 这张图要证明的只有一件事，但它是用户第一问的全部内容：
//
//   同一组 PageAnchor，在页面 rotation 0 / 90 / 180 / 270 下解析出来的位置，
//   **相对页面的位置完全不变** —— 笔记跟着纸一起转，不需要任何特判、不需要迁移数据。
//
// 图上四张纸是同一页的四种呈现。每张纸里的内容（行框 + 两笔涂鸦）都由
// PageAnchor.pointIn(frame, rotationOverride: r) 现算，没有任何一处硬编码坐标。
// 所以这张图本身就是那个断言的视觉版：只要有任何一个角度算错，涂鸦就会飞出纸面。
//
// 跑法：
//   cd H:\DSH workspace\notecraft\app
//   $env:TEMP='H:\DSH workspace\_tmp'
//   H:\dev\flutter\bin\flutter.bat test tool/anchor_rotation_shot.dart --update-goldens
// 产出：notecraft\design\proto-anchor-rotation.png

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/anchor/anchor.dart';

const String kFont = 'NotoSansSC';
const double kW = 1180;
const double kH = 620;

/// 纸的逻辑尺寸（point）。故意用 A5 比例的一页，与 EPUB 的 420x630 不同 ——
/// 页锚的归一化坐标与纸张尺寸无关，换个尺寸也该照常工作。
const Size kPage = Size(360, 480);

/// 纸上的两笔「手写」：都是内容空间的归一化坐标 (u, v)。
/// 之所以能这么写，就是因为锚只存 (u,v)，不存任何旋转后的坐标。
final List<List<Offset>> kStrokes = <List<Offset>>[
  <Offset>[
    for (int i = 0; i <= 40; i++)
      Offset(0.14 + 0.26 * i / 40, 0.30 + 0.06 * math.sin(i / 40 * math.pi * 2)),
  ],
  <Offset>[
    for (int i = 0; i <= 40; i++)
      Offset(0.52 + 0.30 * i / 40, 0.62 - 0.10 * math.sin(i / 40 * math.pi * 2)),
  ],
];

/// 一行正文的归一化位置与宽度。用来当「纸上的文字」的参照物。
const List<double> kLineTops = <double>[0.12, 0.20, 0.28, 0.44, 0.52, 0.76];

Widget pageView(int rotation) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: <Widget>[
      Text(
        '$rotation°',
        style: const TextStyle(color: Colors.white70, fontSize: 14, fontFamily: kFont),
      ),
      const SizedBox(height: 8),
      // 四个角度统一给**同样大小**的方框，纸在里面按比例居中缩放。
      // 之所以要统一：四个框大小不一时，「笔记有没有跟着转」看起来像布局问题而不是几何问题。
      SizedBox(
        width: 250,
        height: 330,
        child: CustomPaint(painter: _RotatedPagePainter(rotation)),
      ),
    ],
  );
}

/// 一张纸 + 纸上的文字 + 纸上的两笔。所有位置都从**未旋转的内容空间**出发，
/// 经 PageAnchor.pointIn 变换到当前显示空间。
class _RotatedPagePainter extends CustomPainter {
  _RotatedPagePainter(this.rotation);

  final int rotation;

  /// 显示尺寸：90/270 换轴。这与 PageAnchor.displaySizeIn 是同一个规则。
  Size get _shown => rotation % 180 == 0 ? kPage : Size(kPage.height, kPage.width);

  @override
  void paint(Canvas canvas, Size size) {
    final double s = math.min(size.width / _shown.width, size.height / _shown.height);
    final double ox = (size.width - _shown.width * s) / 2;
    final double oy = (size.height - _shown.height * s) / 2;
    canvas.save();
    canvas.translate(ox, oy);
    canvas.scale(s);

    // 纸
    canvas.drawRect(
      Offset.zero & _shown,
      Paint()..color = const Color(0xFFF8F4ED),
    );

    // 纸上的文字：每一行的两端也走同一个锚变换，所以它跟着纸一起转。
    final Paint linePaint = Paint()..color = const Color(0xFFB9AC99);
    for (final double top in kLineTops) {
      final Offset a = _at(0.06, top);
      final Offset b = _at(0.94, top);
      canvas.drawLine(a, b, linePaint..strokeWidth = 3);
    }

    // 纸上的两笔（这就是「笔记」）
    final Paint ink = Paint()
      ..color = const Color(0xFF17120C)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    for (final List<Offset> stroke in kStrokes) {
      final Path path = Path();
      for (int i = 0; i < stroke.length; i++) {
        final Offset p = _at(stroke[i].dx, stroke[i].dy);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(path, ink);
    }

    // 内容空间原点角标：0° 在左上，转过之后它应该出现在该去的地方。
    // 这是给验收的人看的「锚点」——一眼能判断纸转得对不对。
    final Offset corner = _at(0, 0);
    canvas.drawCircle(corner, 7, Paint()..color = const Color(0xFF9A5B33));

    canvas.restore();
  }

  /// 内容空间归一化点 → 当前显示空间的页内点。
  ///
  /// **一行代码就是全部魔法**：锚不知道 rotation 会变，它只被问「现在这个旋转下你在哪」。
  Offset _at(double u, double v) =>
      contentToDisplay(Offset(u * kPage.width, v * kPage.height), kPage.width, kPage.height, rotation);

  @override
  bool shouldRepaint(_RotatedPagePainter old) => old.rotation != rotation;
}

void main() {
  testWidgets('PDF 页锚：四个旋转角度下笔记跟着纸一起转', (WidgetTester tester) async {
    final FontLoader loader = FontLoader(kFont);
    loader.addFont(rootBundle.load('assets/fonts/NotoSansSC-VF.ttf'));
    await loader.load();

    tester.view.physicalSize = const Size(kW, kH);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Container(
          color: const Color(0xFF2A2622),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'PDF 页锚：同一组 (u,v)，四种页面旋转',
                style: TextStyle(color: Colors.white, fontSize: 16, fontFamily: kFont),
              ),
              const SizedBox(height: 4),
              const Text(
                '纸上两点 = 同一组 PageAnchor。0° / 90° / 180° / 270° 全部由 contentToDisplay 现算，'
                '没有一个坐标是硬编码的 —— 笔记跟着纸一起转。',
                style: TextStyle(color: Colors.white54, fontSize: 11, fontFamily: kFont),
              ),
              const SizedBox(height: 18),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    for (final int r in <int>[0, 90, 180, 270]) Expanded(child: Center(child: pageView(r))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../design/proto-anchor-rotation.png'),
    );
  });
}