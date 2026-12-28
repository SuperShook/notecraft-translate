// 重构安全网：**绘制指令 golden**（与字体无关）。
//
// 为什么不做 pixel golden：仓库既有决定（epub_render_snapshot_test.dart 开头）
// ——「golden 基准图在不同机器/字体上不稳定」。这条是对的。
//
// 但重构（尤其搬 widget / 搬画笔）最怕的是「画出来的东西悄悄变了」。
// 于是这里录的是 Canvas 的**调用序列**：方法名 + 参数（矩形/颜色/线宽/顺序），
// 不涉及任何字形栅格 ⟹ 跨机器稳定，且能精确回答「搬完之后画的是不是同一批指令」。
//
// 基准文件首次运行自动生成（test/oracle/*.ops.json），之后逐字比对。
// 基准变更必须**显式**：删掉文件重跑，等于承认「绘制行为改了」。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_text_selection.dart';

/// 只记录、不真正光栅化。
class _RecordingCanvas implements Canvas {
  _RecordingCanvas();

  final List<String> ops = <String>[];

  static String _fmt(Object? v) {
    if (v == null) return 'null';
    if (v is Rect) {
      return 'R(${v.left.toStringAsFixed(2)},${v.top.toStringAsFixed(2)},'
          '${v.right.toStringAsFixed(2)},${v.bottom.toStringAsFixed(2)})';
    }
    if (v is Offset) {
      return 'O(${v.dx.toStringAsFixed(2)},${v.dy.toStringAsFixed(2)})';
    }
    if (v is Color) return 'C(${v.toARGB32().toRadixString(16)})';
    if (v is Paint) {
      return 'P(color=${v.color.toARGB32().toRadixString(16)},'
          'stroke=${v.strokeWidth.toStringAsFixed(2)},'
          'style=${v.style.name},blur=${v.maskFilter != null})';
    }
    if (v is RRect) return 'RR(${_fmt(v.outerRect)},r=${v.tlRadiusX.toStringAsFixed(2)})';
    if (v is Path) return 'Path';
    if (v is double) return v.toStringAsFixed(2);
    if (v is List) return '[${v.map(_fmt).join(",")}]';
    return v.toString();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final String name = invocation.memberName.toString().replaceAll('Symbol("', '').replaceAll('")', '');
    if (name.startsWith('get') || name == 'getSaveCount') return 0;
    if (name == 'getTransform') return Float64List(16);
    if (name == 'getLocalClipBounds' || name == 'getDestinationClipBounds') {
      return Rect.zero;
    }
    ops.add('$name(${invocation.positionalArguments.map(_fmt).join(",")})');
    return null;
  }
}

PagedMark _mark({required PagedMarkStyle style, required bool selected}) {
  return PagedMark(
    uid: 'u1',
    text: 'Countries and Concepts',
    style: style,
    color: const Color(0xFFFFC107),
    segments: <PagedMarkSegment>[
      PagedMarkSegment(
        page: 3,
        rects: <Rect>[
          const Rect.fromLTWH(40, 30, 220, 18),
          const Rect.fromLTWH(40, 52, 180, 18),
          const Rect.fromLTWH(40, 74, 200, 18),
        ],
      ),
    ],
  );
}

List<String> _record(void Function(Canvas c) paint) {
  final _RecordingCanvas c = _RecordingCanvas();
  paint(c);
  return c.ops;
}

void _compareOrCreate(String name, List<String> ops) {
  final Directory dir = Directory('test/oracle');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final File f = File('test/oracle/$name.ops.json');
  final String json = const JsonEncoder.withIndent('  ').convert(ops);
  if (!f.existsSync()) {
    f.writeAsStringSync(json);
    // 首次运行：只生成基准，不判失败（否则第一次永远是红的）。
    return;
  }
  expect(json, f.readAsStringSync(),
      reason: '$name 的绘制指令变了 —— 若不是有意的，请回退那次重构');
}

void main() {
  test('绘制指令 golden：高亮（普通 / 选中）', () {
    for (final bool sel in <bool>[false, true]) {
      final List<String> ops = _record((Canvas c) {
        PagedMarkPainter(
          marks: <PagedMark>[_mark(style: PagedMarkStyle.highlighter, selected: sel)],
          page: 3,
          scale: 1.0,
          fallbackColor: const Color(0xFFFFC107),
          selectedUid: sel ? 'u1' : null,
          selectedColor: const Color(0xFF2196F3),
        ).paint(c, const Size(300, 120));
      });
      expect(ops, isNotEmpty);
      _compareOrCreate('mark_highlighter_${sel ? "selected" : "plain"}', ops);
    }
  });

  test('绘制指令 golden：下划线 / 波浪线', () {
    for (final PagedMarkStyle st in <PagedMarkStyle>[
      PagedMarkStyle.underline,
      PagedMarkStyle.wavy,
    ]) {
      final List<String> ops = _record((Canvas c) {
        PagedMarkPainter(
          marks: <PagedMark>[_mark(style: st, selected: false)],
          page: 3,
          scale: 1.0,
          fallbackColor: const Color(0xFFFFC107),
        ).paint(c, const Size(300, 120));
      });
      expect(ops, isNotEmpty);
      _compareOrCreate('mark_${st.name}', ops);
    }
  });

  test('绘制指令 golden：真抓手（选中段）', () {
    final List<String> ops = _record((Canvas c) {
      PagedMarkHandlesPainter(
        mark: _mark(style: PagedMarkStyle.highlighter, selected: true),
        page: 3,
        scale: 1.0,
        accent: const Color(0xFF2196F3),
        hovered: PagedMarkHandle.none,
        previewRects: null,
        previewHandle: PagedMarkHandle.none,
        segIndex: 0,
      ).paint(c, const Size(300, 120));
    });
    expect(ops, isNotEmpty);
    _compareOrCreate('handles_active', ops);
  });

  test('绘制指令 golden：幽灵抓手（非激活段）', () {
    final List<String> ops = _record((Canvas c) {
      PagedMarkGhostHandlesPainter(
        mark: _mark(style: PagedMarkStyle.highlighter, selected: true),
        page: 3,
        scale: 1.0,
        accent: const Color(0xFF2196F3),
        activeSeg: -1,
      ).paint(c, const Size(300, 120));
    });
    expect(ops, isNotEmpty);
    _compareOrCreate('handles_ghost', ops);
  });
}
