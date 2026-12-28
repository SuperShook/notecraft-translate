import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';

class _HighlightPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = const Color(0x80FFFF00)
        ..blendMode = BlendMode.multiply,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

Widget _page(GlobalKey capture, {required bool isolatedContent}) {
  final Widget content = Container(
    width: 120,
    height: 60,
    color: const Color(0xFF8080FF),
    alignment: Alignment.center,
    child: const Text('文字',
        textDirection: TextDirection.ltr,
        style: TextStyle(color: Color(0xFF000000), fontSize: 14)),
  );
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: RepaintBoundary(
        key: capture,
        child: SizedBox(
          width: 120,
          height: 60,
          child: Stack(
            children: <Widget>[
              if (isolatedContent)
                RepaintBoundary(child: content)
              else
                content,
              Positioned.fill(
                child: CustomPaint(painter: _HighlightPainter()),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<List<int>> _pixel(
    WidgetTester tester, GlobalKey key, int x, int y) async {
  final RenderRepaintBoundary rb =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final ui.Image? img =
      await tester.runAsync<ui.Image>(() => rb.toImage(pixelRatio: 1.0));
  final ByteData? bd = await tester.runAsync<ByteData?>(
      () => img!.toByteData(format: ui.ImageByteFormat.rawRgba));
  final Uint8List b = bd!.buffer.asUint8List();
  final int i = (y * img!.width + x) * 4;
  return <int>[b[i], b[i + 1], b[i + 2], b[i + 3]];
}

void main() {
  testWidgets('multiply 跨合成层探针', (WidgetTester tester) async {
    final GlobalKey k1 = GlobalKey();
    await tester.pumpWidget(_page(k1, isolatedContent: false));
    await tester.pump();
    final List<int> same = await _pixel(tester, k1, 5, 5);

    final GlobalKey k2 = GlobalKey();
    await tester.pumpWidget(_page(k2, isolatedContent: true));
    await tester.pump();
    final List<int> isolated = await _pixel(tester, k2, 5, 5);

    final Map<String, Object> out = <String, Object>{
      'content': '0xFF8080FF (128,128,255)',
      'highlight': '0x80FFFF00 multiply',
      'same_layer_rgba': same,
      'isolated_layer_rgba': isolated,
      'multiply_reaches_content_in_same_layer': same[0] < 160,
      'multiply_reaches_content_across_layer': isolated[0] < 160,
  'note': '共同合成祖先存在时子 RepaintBoundary 不阻断 multiply',
    };
    const String path = 'H:/DSH workspace/_lab/multiply_probe_result.json';
    File(path).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(out));
    // ignore: avoid_print
    print('MULTIPLY_PROBE ' + jsonEncode(out));
    // 实测（本机 Flutter 引擎）：把内容套进子 RepaintBoundary 后，multiply
    // **依然**把 128 压到 128，而不是 srcOver 的 191 —— 只要有共同合成祖先，
    // 兄弟 RenderObject 间的 blend 就能生效。这推翻了「跨层够不到文字图片」的
    // 旧假设。hybrid_main.dart:3160 的纸面 RepaintBoundary 与 :3235 的
    // PagedInkLayer 正是这种「同一 Stack 下的兄弟」结构。
    expect(same[0], lessThan(160),
        reason: '同一合成层 multiply 把 128 压到约 128（srcOver 会是 191）');
    expect(isolated[0], lessThan(160),
        reason: '实测：共同合成祖先存在时，子 RepaintBoundary 不阻断 multiply');
    expect(same[0], isolated[0],
        reason: '两种层结构实测像素完全一致');
  });
}
