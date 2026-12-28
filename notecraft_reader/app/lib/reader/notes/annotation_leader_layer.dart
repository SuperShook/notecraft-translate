/// 边注框与高亮之间的**连线层**（2026-11-17）。
///
/// 为什么单独一层：连线要同时知道「高亮在舞台里的位置」和「框在屏幕上的位置」，
/// 而这两者分属两棵子树（高亮在舞台里、框是 Row 的兄弟）。
/// 把线画在**整行之上**，是唯一不用让两棵子树互相耦合的做法。
///
/// 坐标口径：两端都换算成**这一层的本地坐标**（= 整行的坐标），
/// 所以调用方传进来的必须是同一坐标系下的矩形。
library;

import 'package:flutter/material.dart';

/// 一条连线：从高亮边缘到框边缘。
@immutable
class AnnotationLeader {
  const AnnotationLeader({
    required this.from,
    required this.to,
    required this.color,
  });

  /// 起点（高亮靠框那一侧的边缘中点）。
  final Offset from;

  /// 终点（框靠高亮那一侧的边缘中点）。
  final Offset to;

  final Color color;
}

/// 画所有连线。装饰性提示（谁连谁），不参与布局、不接指针。
class AnnotationLeaderLayer extends StatelessWidget {
  const AnnotationLeaderLayer({super.key, required this.leaders});

  final List<AnnotationLeader> leaders;

  @override
  Widget build(BuildContext context) {
    if (leaders.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: CustomPaint(
        painter: _LeaderPainter(leaders),
        // 铺满父级：连线可能横跨整个阅读区。
        size: Size.infinite,
      ),
    );
  }
}

class _LeaderPainter extends CustomPainter {
  const _LeaderPainter(this.leaders);

  final List<AnnotationLeader> leaders;

  @override
  void paint(Canvas canvas, Size size) {
    for (final AnnotationLeader l in leaders) {
      final Paint p = Paint()
        ..color = l.color.withValues(alpha: 0.55)
        ..strokeWidth = 1.0
        ..style = PaintingStyle.stroke;
      // 折线：先水平出高亮，再斜到框 —— 比直线更容易看出「谁连谁」，
      // 也不会横穿正文（Word 的边注引线就是这个形状）。
      final double midX = (l.from.dx + l.to.dx) / 2;
      final Path path = Path()
        ..moveTo(l.from.dx, l.from.dy)
        ..lineTo(midX, l.from.dy)
        ..lineTo(l.to.dx, l.to.dy);
      canvas.drawPath(path, p);
      // 两端各一个小圆点：起点标在高亮上，终点标在框边。
      canvas.drawCircle(l.from, 1.8, Paint()..color = l.color);
      canvas.drawCircle(l.to, 1.8, Paint()..color = l.color);
    }
  }

  @override
  bool shouldRepaint(covariant _LeaderPainter old) =>
      old.leaders != leaders;
}