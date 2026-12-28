// 截图留痕框 = **笔记的几何**，不是墨迹（用户裁定 2026-11-06）。
//
// 以前框是一条 ShapeStroke(InkTool.rect) 存在墨层里，笔记 body 的 `rect:` 只是
// 同一块几何的第二份拷贝 —— 两份会漂：橡皮能擦掉框、撤销能啃掉框、拖完只改了
// 笔画没改笔记，重开又按旧 rect 还原。这里把它收成一条：框的唯一真相是笔记，
// 纸上的那条线由本画笔按笔记几何画出来，墨层不再存它。
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 框的固定色（与 [kRectTraceColor] 同源）：摘录的记号，不随主题反色。
const Color kCaptureBoxColor = Color(0xFF2F6FEB);

/// 拖拽/缩放中的框身份。宿主拿它当 [_pendingSrc] 递来递去，本层不认识它。
///
/// [noteId] 为 null = 这一步还没有笔记（新拉的框还没点『加入笔记栏』）；
/// 落成笔记时宿主把 id 补进来，同一个对象继续被引用，身份不换。
class CaptureBoxRef {
  CaptureBoxRef({
    this.noteId,
    required this.page,
    required this.bookKey,
    required this.rect,
    this.movable = true,
  });

  String? noteId;
  final int page;
  final String bookKey;
  Rect rect;

  /// 这个框能不能被拖动/缩放。false = **只显示选中态**（原生图片笔记，用户
  /// 裁定 2026-11-07：「书中图片是可以被选中框中的，就是没法进行拖拽缩放」）。
  ///
  /// 判据放这里而不是靠 noteId 反查笔记 body：截图层不该知道「imgref」这种
  /// body 语法；它只需要知道「这一框是不是可动的」。
  final bool movable;
}

/// 一条截图笔记在纸上的那块矩形（渲染用的扁平视图）。
class CaptureBox {
  const CaptureBox({
    required this.noteId,
    required this.relPath,
    required this.page,
    required this.bookKey,
    required this.rect,
  });

  final String noteId;
  final String relPath;
  final int page;
  final String bookKey;
  final Rect rect;
}

/// 按笔记几何画框（纸张坐标 × [scale] = 本层像素）。
class CaptureBoxPainter extends CustomPainter {
  const CaptureBoxPainter({
    required this.boxes,
    required this.page,
    required this.scale,
    required this.widthPt,
    this.color = kCaptureBoxColor,
    this.liveRef,
    this.liveRect,
  });

  final List<CaptureBox> boxes;
  final int page;
  final double scale;

  /// 线宽（纸张点）：与画画时的笔宽同源，缩放后视觉粗细跟着纸走。
  final double widthPt;
  final Color color;

  /// 拖拽中的那一框：身份 + 实时矩形。null = 全按存档几何画。
  final Object? liveRef;
  final Rect? liveRect;

  @override
  void paint(Canvas canvas, Size size) {
    if (boxes.isEmpty) return;
    final double k = (scale.isFinite && scale > 0) ? scale : 1.0;
    final String? liveId =
        liveRef is CaptureBoxRef ? (liveRef! as CaptureBoxRef).noteId : null;
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = widthPt * k
      ..isAntiAlias = true;
    for (final CaptureBox b in boxes) {
      if (b.page != page) continue;
      Rect r = b.rect;
      if (liveId != null && b.noteId == liveId && liveRect != null) {
        r = liveRect!;
      }
      final Rect d = Rect.fromLTWH(
          r.left * k, r.top * k, r.width * k, r.height * k);
      if (d.width <= 0 || d.height <= 0) continue;
      canvas.drawRect(d, paint);
    }
  }

  @override
  bool shouldRepaint(CaptureBoxPainter old) =>
      !identical(old.boxes, boxes) ||
      old.page != page ||
      old.scale != scale ||
      old.widthPt != widthPt ||
      old.color != color ||
      !identical(old.liveRef, liveRef) ||
      old.liveRect != liveRect;
}
