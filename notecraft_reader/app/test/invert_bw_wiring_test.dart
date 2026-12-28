// 反色（深色主题）接线的源码级守卫：少一环就是「切了主题墨色不动」或
// 「切了主题还复用旧缓存 = 字还是旧颜色」。用户 m06661 起的要求。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final String layer =
      File('lib/reader/paged/paged_ink_layer.dart').readAsStringSync();
  final String host = File('lib/hybrid_main.dart').readAsStringSync();

  test('绘图层：带压感/普通/草稿三条路都吃 invertBW', () {
    expect(layer.contains('paintPagedPressureStroke(cv, s, inkColor: inkColor, invertBW: invertBW);'),
        isTrue, reason: '带压感的已提交笔迹：不传就永远不反色');
    expect(layer.contains('invertBlackWhite: invertBW'), isTrue,
        reason: '普通笔迹（含留痕框 / 草稿形状）要走 paintInkStroke 那条');
    expect(layer.contains('color: invertBW ? invertBlackWhiteColor(inkColor) : inkColor,'),
        isTrue, reason: '手写草稿用 inkColor 直画，必须自己转');
  });

  test('绘图层：签名与 shouldRepaint 都认 invertBW', () {
    expect(layer.contains('final bool invertBW;'), isTrue);
    expect(layer.contains('invert: invertBW ? 1 : 0,'), isTrue,
        reason: '不进签名 = 切主题后复用旧 Picture，字还是旧颜色');
    expect(layer.contains('old.invertBW != invertBW ||'), isTrue,
        reason: 'shouldRepaint 少这条 = 切主题不重画');
    expect(layer.contains('invertBW: widget.invertBW,'), isTrue,
        reason: 'widget → painter 必须透传');
  });

  test('宿主：两处挂载都传 invertBW: _dark', () {
    expect(RegExp(r'invertBW: _dark,').allMatches(host).length, 2,
        reason: 'EPUB 与 PDF 两处墨层都要传');
  });

  test('框几何撤销步：ValueStep<Rect> + 只改 rect 行', () {
    final int i = host.indexOf('void _pushBoxRectStep(');
    expect(i, greaterThan(-1));
    final String body = host.substring(i, i + 1200);
    expect(body.contains('ValueStep<Rect>('), isTrue);
    expect(body.contains("what: '调整截图框'"), isTrue);
    expect(body.contains('bodyWithRectLine(cur.body, r)'), isTrue,
        reason: '撤销只回写 rect 行，图名留给重裁那一步');
    expect(body.contains('_notesWriter.schedule()'), isTrue,
        reason: '撤销后要落盘，否则重开又回到新位置');
    expect(host.contains('_pushBoxRectStep(n, old, paper);'), isTrue,
        reason: '松手写笔记几何的同一步里必须入栈');
  });
}