// Notecraft · 通用控件与小图标
//
// 设计稿用的是内联 SVG symbol（每个 16×16、stroke-width 1.6、圆头圆角）。
// 这里用 CustomPainter 手绘同一套路径，避免引入图标依赖，也保证：
//   * 全部矢量、同一描边风格（不混用线性/填充）
//   * 不用任何 emoji 当结构图标
//   * 尺寸走 14 / 16 / 17 三档（和设计稿一致）

import 'package:flutter/material.dart';

import 'tokens.dart';

/// 图标语义名 —— 与设计稿里的 `i-xxx` symbol 一一对应（16×16 viewBox）。
enum NIc {
  menu,
  search,
  shelf,
  work,
  card,
  set,
  theme,
  user,
  sync,
  down,
  plus,
  grid,
  list,
  sort,
  play,
  more,
  clock,
  star,
  folder,
  tag,
  flag,
  check,
  fire,
  cal,
  layer,
  pen,
  brain,
  frame,
  close,
  edit,
  share,
  filter,
  book,
  chart,
  refresh,
  eye,
  // 下面这些是书架/开始页改版新加的
  right,
  addFolder,
  home,
  inbox,
  expand,
  swap,
  sliders,
  dot3,
  collapse,
  // 树状目录 / 文件夹菜单用
  chevDown,
  trash,
  // 阅读器用
  bookOpen,
  toc,
  zoomIn,
  zoomOut,
  fitWidth,
  fitPage,
  singlePage,
  spread,
  scroll,
  typeSize,
  moon,
  sun,
  mark,
  // 书架右键菜单与置顶标记用
  pin,
  export,
  folderOpen,
  autoOpen,
  // 详情窗用：入口图标、最小化、还原、左侧预览的视图切换
  info,
  minimize,
  restore,
  listRows,
  // 应用窗口按钮（顶栏右上角那三个）。最小化那条线比详情窗的
  // [minimize] 高一些 —— 窗口按钮是独立一格里居中画，压在底边会看着偏下。
  winMin,
  winMax,
  // 书架右上三个按钮用：新建文件夹 / 新建笔记本 / 书籍库。
  // 笔记本与书是两个概念，图标也必须分开：book 是「一本实体书」，
  // notebook 是「带书脊、可以往里塞几本的册子」。
  notebook,
  library,
}

/// 统一的 16×16 viewBox 线性图标。
class NIcon extends StatelessWidget {
  const NIcon(
    this.ic, {
    super.key,
    this.size = 16,
    this.color,
    this.stroke = 1.6,
  });

  final NIc ic;
  final double size;
  final Color? color;
  final double stroke;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _IconPainter(ic, color ?? context.tok.muted, stroke),
      ),
    );
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.ic, this.color, this.stroke);

  final NIc ic;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    // 设计稿是 16×16 的 viewBox，这里按目标尺寸等比缩放。
    final s = size.width / 16.0;
    canvas.save();
    canvas.scale(s, s);

    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final f = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    Path path = Path();
    switch (ic) {
      case NIc.menu:
        path
          ..moveTo(3, 4.5)
          ..lineTo(13, 4.5)
          ..moveTo(3, 8)
          ..lineTo(13, 8)
          ..moveTo(3, 11.5)
          ..lineTo(13, 11.5);
      case NIc.search:
        canvas.drawCircle(const Offset(7, 7), 4.2, p);
        path
          ..moveTo(10.2, 10.2)
          ..lineTo(13.5, 13.5);
      case NIc.shelf:
        path
          ..addRect(const Rect.fromLTWH(2.6, 3.4, 3.2, 9.2))
          ..addRect(const Rect.fromLTWH(6.6, 3.4, 3.2, 9.2));
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(11, 3.6)
          ..lineTo(13.4, 3.0)
          ..lineTo(15.4, 11.8)
          ..lineTo(13.0, 12.4)
          ..close();
      case NIc.work:
        path.addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(2.4, 3, 11.2, 10),
            const Radius.circular(1.6),
          ),
        );
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(2.4, 6.4)
          ..lineTo(13.6, 6.4)
          ..moveTo(5.6, 9.6)
          ..lineTo(10.4, 9.6);
      case NIc.card:
        path.addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(2.6, 3.4, 10.8, 9.2),
            const Radius.circular(1.6),
          ),
        );
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(5.2, 6.6)
          ..lineTo(10.8, 6.6)
          ..moveTo(5.2, 9.4)
          ..lineTo(8.6, 9.4);
      case NIc.set:
        canvas.drawCircle(const Offset(8, 8), 2.2, p);
        path
          ..moveTo(8, 1.8)
          ..lineTo(8, 3.6)
          ..moveTo(8, 12.4)
          ..lineTo(8, 14.2)
          ..moveTo(1.8, 8)
          ..lineTo(3.6, 8)
          ..moveTo(12.4, 8)
          ..lineTo(14.2, 8)
          ..moveTo(3.6, 3.6)
          ..lineTo(4.9, 4.9)
          ..moveTo(11.1, 11.1)
          ..lineTo(12.4, 12.4)
          ..moveTo(12.4, 3.6)
          ..lineTo(11.1, 4.9)
          ..moveTo(4.9, 11.1)
          ..lineTo(3.6, 12.4);
      case NIc.theme:
        path
          ..moveTo(8, 2.4)
          ..arcToPoint(
            const Offset(8, 13.6),
            radius: const Radius.circular(5.6),
            clockwise: false,
          )
          ..arcToPoint(
            const Offset(8, 7.8),
            radius: const Radius.circular(2.9),
            clockwise: true,
          )
          ..arcToPoint(
            const Offset(8, 2.4),
            radius: const Radius.circular(2.9),
            clockwise: false,
          )
          ..close();
      case NIc.user:
        canvas.drawCircle(const Offset(8, 6), 2.6, p);
        path
          ..moveTo(3.4, 13.4)
          ..cubicTo(4.0, 11.2, 5.8, 10.0, 8.0, 10.0)
          ..cubicTo(10.2, 10.0, 12.0, 11.2, 12.6, 13.4);
      case NIc.sync:
        path
          ..moveTo(13, 8)
          ..arcToPoint(const Offset(4, 11), radius: const Radius.circular(5))
          ..moveTo(3, 8)
          ..arcToPoint(const Offset(12, 5), radius: const Radius.circular(5))
          ..moveTo(11.6, 3)
          ..lineTo(11.6, 5.4)
          ..lineTo(9.2, 5.4)
          ..moveTo(4.4, 13)
          ..lineTo(4.4, 10.6)
          ..lineTo(6.8, 10.6);
      case NIc.down:
        path
          ..moveTo(4, 6.5)
          ..lineTo(8, 10.5)
          ..lineTo(12, 6.5);
      case NIc.plus:
        path
          ..moveTo(8, 3.5)
          ..lineTo(8, 12.5)
          ..moveTo(3.5, 8)
          ..lineTo(12.5, 8);
      case NIc.grid:
        path
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(2.6, 2.6, 4.6, 4.6),
              const Radius.circular(1),
            ),
          )
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(8.8, 2.6, 4.6, 4.6),
              const Radius.circular(1),
            ),
          )
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(2.6, 8.8, 4.6, 4.6),
              const Radius.circular(1),
            ),
          )
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(8.8, 8.8, 4.6, 4.6),
              const Radius.circular(1),
            ),
          );
      case NIc.list:
        path
          ..moveTo(6, 4.4)
          ..lineTo(13, 4.4)
          ..moveTo(6, 8)
          ..lineTo(13, 8)
          ..moveTo(6, 11.6)
          ..lineTo(11, 11.6);
        canvas.drawPath(path, p);
        // 前三个点在设计稿里是「列表项目符」，用填充小圆实现
        canvas.drawCircle(const Offset(3, 4.4), 0.7, f);
        canvas.drawCircle(const Offset(3, 8), 0.7, f);
        canvas.drawCircle(const Offset(3, 11.6), 0.7, f);
        canvas.restore();
        return;
      case NIc.sort:
        path
          ..moveTo(4, 4)
          ..lineTo(12, 4)
          ..moveTo(4, 8)
          ..lineTo(9, 8)
          ..moveTo(4, 12)
          ..lineTo(7, 12);
      case NIc.play:
        path
          ..moveTo(5.4, 3.6)
          ..lineTo(12, 8)
          ..lineTo(5.4, 12.4)
          ..close();
      case NIc.more:
        canvas.drawCircle(const Offset(4, 8), 1, f);
        canvas.drawCircle(const Offset(8, 8), 1, f);
        canvas.drawCircle(const Offset(12, 8), 1, f);
        canvas.restore();
        return;
      case NIc.clock:
        canvas.drawCircle(const Offset(8, 8), 5.4, p);
        path
          ..moveTo(8, 4.8)
          ..lineTo(8, 8)
          ..lineTo(10.2, 9.6);
      case NIc.star:
        path
          ..moveTo(8, 2.6)
          ..lineTo(9.7, 6.1)
          ..lineTo(13.5, 6.6)
          ..lineTo(10.7, 9.3)
          ..lineTo(11.4, 13.1)
          ..lineTo(8, 11.3)
          ..lineTo(4.6, 13.1)
          ..lineTo(5.3, 9.3)
          ..lineTo(2.5, 6.6)
          ..lineTo(6.3, 6.1)
          ..close();
      case NIc.folder:
        path
          ..moveTo(2.6, 4.4)
          ..lineTo(6.6, 4.4)
          ..lineTo(7.8, 6.0)
          ..lineTo(13.4, 6.0)
          ..lineTo(13.4, 12.6)
          ..lineTo(2.6, 12.6)
          ..close();
      case NIc.tag:
        path
          ..moveTo(3, 8.2)
          ..lineTo(8.4, 2.8)
          ..lineTo(13.2, 2.8)
          ..lineTo(13.2, 7.6)
          ..lineTo(7.8, 13.0)
          ..close();
        canvas.drawPath(path, p);
        canvas.drawCircle(const Offset(11, 5), 0.9, p);
        canvas.restore();
        return;
      case NIc.flag:
        path
          ..moveTo(4, 13.4)
          ..lineTo(4, 3)
          ..lineTo(10.4, 3)
          ..lineTo(9.4, 5.2)
          ..lineTo(10.4, 7.4)
          ..lineTo(4, 7.4);
      case NIc.check:
        path
          ..moveTo(3.4, 8.4)
          ..lineTo(6.4, 11.4)
          ..lineTo(12.6, 4.4);
      case NIc.fire:
        path
          ..moveTo(8, 13.4)
          ..cubicTo(10.4, 13.4, 12, 11.7, 12, 9.4)
          ..cubicTo(12, 6.4, 9.4, 5.4, 9, 2.4)
          ..cubicTo(7.4, 3.8, 6.6, 5.4, 6.6, 6.8)
          ..cubicTo(6.6, 7.7, 5.9, 8.1, 5.4, 7.6)
          ..cubicTo(4.8, 7.0, 4.6, 6.2, 4.6, 5.4)
          ..cubicTo(3.4, 6.8, 3.0, 8.4, 3.0, 9.4)
          ..cubicTo(3.0, 11.7, 5.6, 13.4, 8, 13.4)
          ..close();
      case NIc.cal:
        path.addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(2.6, 3.6, 10.8, 9.8),
            const Radius.circular(1.6),
          ),
        );
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(2.6, 6.6)
          ..lineTo(13.4, 6.6)
          ..moveTo(5.6, 2.4)
          ..lineTo(5.6, 4.8)
          ..moveTo(10.4, 2.4)
          ..lineTo(10.4, 4.8);
      case NIc.layer:
        path
          ..moveTo(8, 2.4)
          ..lineTo(13, 5.0)
          ..lineTo(8, 7.6)
          ..lineTo(3, 5.0)
          ..close()
          ..moveTo(3, 8.6)
          ..lineTo(8, 11.2)
          ..lineTo(13, 8.6);
      case NIc.pen:
        path
          ..moveTo(3, 13)
          ..lineTo(4.4, 9.2)
          ..lineTo(10.8, 2.8)
          ..lineTo(13.2, 5.2)
          ..lineTo(6.8, 11.6)
          ..close();
      case NIc.brain:
        canvas.drawCircle(const Offset(3.4, 8), 1.6, p);
        canvas.drawCircle(const Offset(12.6, 4.4), 1.6, p);
        canvas.drawCircle(const Offset(12.6, 11.6), 1.6, p);
        path
          ..moveTo(5.0, 8)
          ..lineTo(8.4, 8)
          ..moveTo(8.4, 8)
          ..cubicTo(10.0, 8, 10.4, 4.4, 12.6, 4.4)
          ..moveTo(8.4, 8)
          ..cubicTo(10.0, 8, 10.4, 11.6, 12.6, 11.6);
      case NIc.frame:
        path.addRect(const Rect.fromLTWH(3, 3, 10, 10));
      case NIc.close:
        path
          ..moveTo(4.5, 4.5)
          ..lineTo(11.5, 11.5)
          ..moveTo(11.5, 4.5)
          ..lineTo(4.5, 11.5);
      case NIc.edit:
        path
          ..moveTo(2.6, 13.4)
          ..lineTo(2.6, 10.8)
          ..lineTo(10.2, 3.2)
          ..lineTo(12.8, 5.8)
          ..lineTo(5.2, 13.4)
          ..close();
      case NIc.share:
        canvas.drawCircle(const Offset(12.4, 3.6), 1.8, p);
        canvas.drawCircle(const Offset(3.6, 8.0), 1.8, p);
        canvas.drawCircle(const Offset(12.4, 12.4), 1.8, p);
        path
          ..moveTo(5.2, 7.1)
          ..lineTo(10.8, 4.5)
          ..moveTo(5.2, 8.9)
          ..lineTo(10.8, 11.5);
      case NIc.filter:
        path
          ..moveTo(2.6, 3.6)
          ..lineTo(13.4, 3.6)
          ..lineTo(9.0, 8.4)
          ..lineTo(9.0, 13.0)
          ..lineTo(7.0, 12.0)
          ..lineTo(7.0, 8.4)
          ..close();
      case NIc.book:
        path
          ..moveTo(2.8, 3.2)
          ..lineTo(2.8, 12.8)
          ..lineTo(7.4, 12.8)
          ..cubicTo(7.8, 12.8, 8, 12.6, 8, 12.2)
          ..lineTo(8, 4.0)
          ..cubicTo(8, 3.5, 7.6, 3.2, 7.2, 3.2)
          ..close()
          ..moveTo(13.2, 3.2)
          ..lineTo(13.2, 12.8)
          ..lineTo(8.6, 12.8)
          ..cubicTo(8.2, 12.8, 8, 12.6, 8, 12.2)
          ..lineTo(8, 4.0)
          ..cubicTo(8, 3.5, 8.4, 3.2, 8.8, 3.2)
          ..close();
      case NIc.chart:
        path
          ..moveTo(2.6, 13.0)
          ..lineTo(2.6, 9.4)
          ..moveTo(6.2, 13.0)
          ..lineTo(6.2, 5.6)
          ..moveTo(9.8, 13.0)
          ..lineTo(9.8, 7.8)
          ..moveTo(13.4, 13.0)
          ..lineTo(13.4, 3.4);
      case NIc.refresh:
        path
          ..moveTo(2.8, 8)
          ..arcToPoint(
            const Offset(13.2, 8),
            radius: const Radius.circular(5.2),
          )
          ..moveTo(13.2, 3.4)
          ..lineTo(13.2, 8)
          ..lineTo(8.8, 8);
      case NIc.eye:
        path
          ..moveTo(1.8, 8)
          ..cubicTo(4.0, 4.4, 12.0, 4.4, 14.2, 8)
          ..cubicTo(12.0, 11.6, 4.0, 11.6, 1.8, 8)
          ..close();
        canvas.drawPath(path, p);
        canvas.drawCircle(const Offset(8, 8), 1.9, p);
        canvas.restore();
        return;
      case NIc.right:
        path
          ..moveTo(6.2, 3.4)
          ..lineTo(10.8, 8)
          ..lineTo(6.2, 12.6);
      case NIc.addFolder:
        // 这里必须换一条新路径 —— switch 的 fallthrough 会把上面 right 的箭头
        // 一起留在同一条 path 里，画出来是「箭头 + 文件夹」的怪东西。
        path = Path()
          ..moveTo(2.0, 4.6)
          ..lineTo(6.0, 4.6)
          ..lineTo(7.2, 6.2)
          ..lineTo(11.6, 6.2)
          ..lineTo(11.6, 8.4);
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(2.0, 4.6)
          ..lineTo(2.0, 12.4)
          ..lineTo(9.6, 12.4)
          ..lineTo(9.6, 6.2);
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(11.9, 9.8)
          ..lineTo(11.9, 13.8)
          ..moveTo(9.9, 11.8)
          ..lineTo(13.9, 11.8);
      case NIc.home:
        path = Path()
          ..moveTo(2.6, 7.6)
          ..lineTo(8, 3.0)
          ..lineTo(13.4, 7.6)
          ..moveTo(4.2, 7.0)
          ..lineTo(4.2, 13.2)
          ..lineTo(11.8, 13.2)
          ..lineTo(11.8, 7.0);
      case NIc.inbox:
        // 收件匣：托盘 + 中间下凹的槽（用来标「尚未归纳的书」）
        path = Path()
          ..moveTo(2.0, 9.4)
          ..lineTo(2.0, 13.0)
          ..lineTo(14.0, 13.0)
          ..lineTo(14.0, 9.4)
          ..lineTo(11.2, 9.4)
          ..lineTo(10.0, 11.2)
          ..lineTo(6.0, 11.2)
          ..lineTo(4.8, 9.4)
          ..close();
      case NIc.expand:
        // 四角外扩：伪全屏
        path = Path()
          ..moveTo(6.0, 2.6)
          ..lineTo(2.6, 2.6)
          ..lineTo(2.6, 6.0)
          ..moveTo(10.0, 2.6)
          ..lineTo(13.4, 2.6)
          ..lineTo(13.4, 6.0)
          ..moveTo(13.4, 10.0)
          ..lineTo(13.4, 13.4)
          ..lineTo(10.0, 13.4)
          ..moveTo(6.0, 13.4)
          ..lineTo(2.6, 13.4)
          ..lineTo(2.6, 10.0);
      case NIc.swap:
        // 上下互换：两个箭头一上一下
        path = Path()
          ..moveTo(5.0, 3.0)
          ..lineTo(5.0, 12.6)
          ..moveTo(5.0, 3.0)
          ..lineTo(2.8, 5.4)
          ..moveTo(11.0, 13.0)
          ..lineTo(11.0, 3.4)
          ..moveTo(11.0, 13.0)
          ..lineTo(8.8, 10.6);
      case NIc.sliders:
        // 三横线 + 滑块：分隔比例调节
        path = Path()
          ..moveTo(2.4, 4.4)
          ..lineTo(13.6, 4.4)
          ..moveTo(2.4, 8.0)
          ..lineTo(13.6, 8.0)
          ..moveTo(2.4, 11.6)
          ..lineTo(13.6, 11.6);
        canvas.drawPath(path, p);
        canvas.drawCircle(const Offset(5.6, 4.4), 1.9, p);
        canvas.drawCircle(const Offset(10.4, 8.0), 1.9, p);
        canvas.drawCircle(const Offset(6.8, 11.6), 1.9, p);
        canvas.restore();
        return;
      case NIc.dot3:
        canvas.drawCircle(const Offset(4.0, 8), 1.45, p);
        canvas.drawCircle(const Offset(8.0, 8), 1.45, p);
        canvas.drawCircle(const Offset(12.0, 8), 1.45, p);
        canvas.restore();
        return;
      case NIc.collapse:
        // 四角内收：退出伪全屏
        path
          ..moveTo(2.6, 6.0)
          ..lineTo(6.0, 6.0)
          ..lineTo(6.0, 2.6)
          ..moveTo(10.0, 2.6)
          ..lineTo(10.0, 6.0)
          ..lineTo(13.4, 6.0)
          ..moveTo(13.4, 10.0)
          ..lineTo(10.0, 10.0)
          ..lineTo(10.0, 13.4)
          ..moveTo(6.0, 13.4)
          ..lineTo(6.0, 10.0)
          ..lineTo(2.6, 10.0);
      case NIc.chevDown:
        // 展开/收起：树状目录那一行的折叠箭头
        path
          ..moveTo(5.0, 6.4)
          ..lineTo(8.0, 9.4)
          ..lineTo(11.0, 6.4);
      case NIc.trash:
        // 删除：文件夹菜单里的那一项
        path = Path()
          ..moveTo(3.0, 4.4)
          ..lineTo(13.0, 4.4)
          ..moveTo(6.4, 4.4)
          ..lineTo(6.4, 2.9)
          ..lineTo(9.6, 2.9)
          ..lineTo(9.6, 4.4)
          ..moveTo(4.8, 4.4)
          ..lineTo(5.6, 13.1)
          ..lineTo(10.4, 13.1)
          ..lineTo(11.2, 4.4)
          ..moveTo(6.9, 6.8)
          ..lineTo(6.9, 10.8)
          ..moveTo(9.1, 6.8)
          ..lineTo(9.1, 10.8);
      // ── 阅读器 ────────────────────────────────────────────────────────
      case NIc.bookOpen:
        // 摊开的书：中缝 + 左右两页
        path
          ..moveTo(8, 4.2)
          ..lineTo(8, 13.0)
          ..moveTo(8, 4.2)
          ..cubicTo(6.2, 2.9, 3.6, 2.7, 2.2, 3.2)
          ..lineTo(2.2, 12.0)
          ..cubicTo(3.6, 11.5, 6.2, 11.7, 8, 13.0)
          ..moveTo(8, 4.2)
          ..cubicTo(9.8, 2.9, 12.4, 2.7, 13.8, 3.2)
          ..lineTo(13.8, 12.0)
          ..cubicTo(12.4, 11.5, 9.8, 11.7, 8, 13.0);
      case NIc.toc:
        // 目录：三行「条目 + 引导点」
        path
          ..moveTo(2.4, 4.4)
          ..lineTo(6.2, 4.4)
          ..moveTo(9.6, 4.4)
          ..lineTo(13.6, 4.4)
          ..moveTo(2.4, 8.0)
          ..lineTo(6.2, 8.0)
          ..moveTo(9.6, 8.0)
          ..lineTo(13.6, 8.0)
          ..moveTo(2.4, 11.6)
          ..lineTo(6.2, 11.6)
          ..moveTo(9.6, 11.6)
          ..lineTo(13.6, 11.6);
      case NIc.zoomIn:
      case NIc.zoomOut:
        // 放大镜；zoomOut 少一根横杠
        canvas.drawCircle(const Offset(7, 7), 4.3, p);
        path
          ..moveTo(10.3, 10.3)
          ..lineTo(13.6, 13.6)
          ..moveTo(4.9, 7)
          ..lineTo(9.1, 7);
        if (ic == NIc.zoomIn) {
          path
            ..moveTo(7, 4.9)
            ..lineTo(7, 9.1);
        }
      case NIc.fitWidth:
        // 适应宽度：左右双向箭头
        path
          ..moveTo(2.2, 8)
          ..lineTo(5.4, 8)
          ..moveTo(10.6, 8)
          ..lineTo(13.8, 8)
          ..moveTo(2.2, 8)
          ..lineTo(4.4, 5.8)
          ..moveTo(2.2, 8)
          ..lineTo(4.4, 10.2)
          ..moveTo(13.8, 8)
          ..lineTo(11.6, 5.8)
          ..moveTo(13.8, 8)
          ..lineTo(11.6, 10.2)
          ..moveTo(8, 2.6)
          ..lineTo(8, 13.4);
      case NIc.fitPage:
        // 适应整页：四个角朝内
        path
          ..moveTo(2.4, 5.2)
          ..lineTo(2.4, 2.4)
          ..lineTo(5.2, 2.4)
          ..moveTo(10.8, 2.4)
          ..lineTo(13.6, 2.4)
          ..lineTo(13.6, 5.2)
          ..moveTo(13.6, 10.8)
          ..lineTo(13.6, 13.6)
          ..lineTo(10.8, 13.6)
          ..moveTo(5.2, 13.6)
          ..lineTo(2.4, 13.6)
          ..lineTo(2.4, 10.8);
      case NIc.singlePage:
        // 单页：一张纸
        path.addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4.0, 2.6, 8.0, 10.8),
            const Radius.circular(1.2),
          ),
        );
      case NIc.spread:
        // 双页：两张纸并排
        path
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(1.8, 2.6, 5.8, 10.8),
              const Radius.circular(1.0),
            ),
          )
          ..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(8.4, 2.6, 5.8, 10.8),
              const Radius.circular(1.0),
            ),
          );
      case NIc.scroll:
        // 连续滚动：上下箭头 + 中间虚线
        path
          ..moveTo(8, 2.6)
          ..lineTo(8, 13.4)
          ..moveTo(5.6, 5.0)
          ..lineTo(8, 2.6)
          ..lineTo(10.4, 5.0)
          ..moveTo(5.6, 11.0)
          ..lineTo(8, 13.4)
          ..lineTo(10.4, 11.0);
      case NIc.typeSize:
        // 字号：大 A 小 a
        path
          ..moveTo(2.2, 12.2)
          ..lineTo(5.6, 4.0)
          ..lineTo(9.0, 12.2)
          ..moveTo(3.5, 9.6)
          ..lineTo(7.7, 9.6)
          ..moveTo(10.0, 12.2)
          ..lineTo(11.6, 8.2)
          ..lineTo(13.2, 12.2)
          ..moveTo(10.6, 10.7)
          ..lineTo(12.6, 10.7);
      case NIc.moon:
        // 月亮：切掉一个圆的圆
        path
          ..moveTo(12.8, 9.6)
          ..cubicTo(9.0, 10.6, 6.2, 7.4, 7.0, 3.6)
          ..cubicTo(3.6, 5.0, 2.6, 9.4, 5.2, 12.0)
          ..cubicTo(7.6, 14.4, 11.4, 13.4, 12.8, 9.6)
          ..close();
      case NIc.sun:
        // 太阳：圆 + 八道光芒
        canvas.drawCircle(const Offset(8, 8), 3.1, p);
        path
          ..moveTo(8, 1.8)
          ..lineTo(8, 3.4)
          ..moveTo(8, 12.6)
          ..lineTo(8, 14.2)
          ..moveTo(1.8, 8)
          ..lineTo(3.4, 8)
          ..moveTo(12.6, 8)
          ..lineTo(14.2, 8)
          ..moveTo(3.6, 3.6)
          ..lineTo(4.8, 4.8)
          ..moveTo(11.2, 11.2)
          ..lineTo(12.4, 12.4)
          ..moveTo(12.4, 3.6)
          ..lineTo(11.2, 4.8)
          ..moveTo(4.8, 11.2)
          ..lineTo(3.6, 12.4);
      case NIc.mark:
        // 书签带：顶部方角、底部燕尾
        path
          ..moveTo(4.2, 2.4)
          ..lineTo(11.8, 2.4)
          ..lineTo(11.8, 13.6)
          ..lineTo(8.0, 10.6)
          ..lineTo(4.2, 13.6)
          ..close();
      case NIc.pin:
        // 大头针：斜插的针身 + 顶部圆头 + 针尖
        canvas.drawCircle(const Offset(9.6, 4.4), 2.6, p);
        path
          ..moveTo(7.6, 6.2)
          ..lineTo(2.6, 11.2)
          ..moveTo(8.4, 7.0)
          ..lineTo(11.4, 10.0)
          ..moveTo(6.4, 5.0)
          ..lineTo(6.4, 1.6)
          ..moveTo(12.8, 3.2)
          ..lineTo(9.0, 7.0);
      case NIc.export:
        // 分享/导出：托盘 + 向上箭头
        path
          ..moveTo(8, 10.4)
          ..lineTo(8, 2.6)
          ..moveTo(5.0, 5.6)
          ..lineTo(8, 2.6)
          ..lineTo(11.0, 5.6)
          ..moveTo(3.0, 9.4)
          ..lineTo(3.0, 13.2)
          ..lineTo(13.0, 13.2)
          ..lineTo(13.0, 9.4);
      case NIc.folderOpen:
        // 打开的文件夹：后挡板 + 前翻盖
        path
          ..moveTo(2.2, 12.6)
          ..lineTo(2.2, 4.0)
          ..lineTo(6.2, 4.0)
          ..lineTo(7.6, 5.6)
          ..lineTo(11.2, 5.6)
          ..lineTo(11.2, 7.2)
          ..moveTo(2.2, 12.6)
          ..lineTo(4.4, 7.4)
          ..lineTo(14.2, 7.4)
          ..lineTo(12.0, 12.6)
          ..close();
      case NIc.autoOpen:
        // 开机自动打开：书本 + 闪电（「一启动就来」）
        path
          ..moveTo(3.4, 2.6)
          ..lineTo(3.4, 13.4)
          ..lineTo(8.2, 12.2)
          ..lineTo(13.0, 13.4)
          ..lineTo(13.0, 2.6)
          ..moveTo(8.2, 2.6)
          ..lineTo(8.2, 12.2);
        path = Path()
          ..moveTo(10.6, 1.2)
          ..lineTo(7.4, 6.0)
          ..lineTo(9.6, 6.0)
          ..lineTo(8.4, 9.8)
          ..lineTo(11.8, 4.8)
          ..lineTo(9.6, 4.8)
          ..close();
        canvas.drawPath(path, f);
      case NIc.info:
        // 详情：圆 + 竖点 + 竖线（i）
        canvas.drawCircle(const Offset(8, 8), 5.6, p);
        path
          ..moveTo(8, 7.2)
          ..lineTo(8, 11.0);
        canvas.drawPath(path, p);
        canvas.drawCircle(const Offset(8, 5.0), 0.75, f);
      case NIc.minimize:
        // 最小化：一条横线（降到任务栏）
        path
          ..moveTo(3.4, 12.0)
          ..lineTo(12.6, 12.0);
      case NIc.restore:
        // 还原：叠起来的两层方框（从任务栏弹回来）
        path
          ..moveTo(3.2, 5.4)
          ..lineTo(3.2, 12.8)
          ..lineTo(10.6, 12.8)
          ..lineTo(10.6, 5.4)
          ..close();
        path = Path()
          ..moveTo(5.6, 5.4)
          ..lineTo(5.6, 3.2)
          ..lineTo(12.8, 3.2)
          ..lineTo(12.8, 10.4)
          ..lineTo(10.6, 10.4);
      case NIc.listRows:
        // 详细列表：每行一个圆点 + 一条横线
        canvas.drawCircle(const Offset(3.6, 4.6), 1.0, f);
        canvas.drawCircle(const Offset(3.6, 8.0), 1.0, f);
        canvas.drawCircle(const Offset(3.6, 11.4), 1.0, f);
        path
          ..moveTo(6.4, 4.6)
          ..lineTo(13.0, 4.6)
          ..moveTo(6.4, 8.0)
          ..lineTo(13.0, 8.0)
          ..moveTo(6.4, 11.4)
          ..lineTo(13.0, 11.4);
      case NIc.winMin:
        // 窗口最小化：居中一条横线。
        path
          ..moveTo(3.6, 8.0)
          ..lineTo(12.4, 8.0);
      case NIc.winMax:
        // 窗口最大化：一个方框。要不要画成「向下还原」由顶栏换图标决定。
        path.addRect(const Rect.fromLTWH(3.8, 3.8, 8.4, 8.4));
      case NIc.notebook:
        // 笔记本：带书脊的册子。和 book（摊开的书）刻意画得不一样 ——
        // 书架上摆的是笔记本，书只在书籍库里。
        path = Path()
          ..moveTo(3.4, 3.2)
          ..lineTo(10.4, 3.2)
          ..arcToPoint(
            const Offset(12, 4.8),
            radius: const Radius.circular(1.6),
          )
          ..lineTo(12, 12.2)
          ..lineTo(5, 12.2)
          ..arcToPoint(
            const Offset(3.4, 10.6),
            radius: const Radius.circular(1.6),
          )
          ..close();
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(5.6, 3.2)
          ..lineTo(5.6, 12.2)
          ..moveTo(12, 12.2)
          ..lineTo(12.6, 12.2)
          ..moveTo(7.2, 6.4)
          ..lineTo(10.2, 6.4);
      case NIc.library:
        // 书籍库：两本立着的书 + 一本斜靠的。斜的那本正是「书架 vs 资源库」
        // 的区别所在 —— 库是堆叠，不是陈列。
        path = Path()
          ..addRect(const Rect.fromLTWH(2.6, 3.4, 3.2, 9.2))
          ..addRect(const Rect.fromLTWH(6.6, 3.4, 3.2, 9.2));
        canvas.drawPath(path, p);
        path = Path()
          ..moveTo(11, 3.6)
          ..lineTo(13.4, 3.0)
          ..lineTo(15.4, 11.8)
          ..lineTo(13, 12.4)
          ..close();
    }
    canvas.drawPath(path, p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _IconPainter old) =>
      old.ic != ic || old.color != color || old.stroke != stroke;
}

/// 顶栏/工具条上的方形小按钮：负责悬停与选中态（对应设计稿 .btn）。
class NIconButton extends StatefulWidget {
  const NIconButton({
    super.key,
    required this.ic,
    this.onTap,
    this.active = false,
    this.tooltip,
    this.size = 28,
    this.flat = true,
  });

  final NIc ic;
  final VoidCallback? onTap;
  final bool active;
  final String? tooltip;
  final double size;
  final bool flat;

  @override
  State<NIconButton> createState() => _NIconButtonState();
}

class _NIconButtonState extends State<NIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final bg = widget.active
        ? t.accentSoft
        : (_hover ? t.hover : Colors.transparent);
    final fg = widget.active ? t.accent2 : (_hover ? t.text : t.muted);

    final child = _HoverTarget(
      onHover: (v) => setState(() => _hover = v),
      child: AnimatedContainer(
        duration: NMotion.fast,
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(color: bg, borderRadius: NRadius.r7),
        alignment: Alignment.center,
        child: NIcon(widget.ic, size: widget.size * 0.52, color: fg),
      ),
    );

    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip ?? '',
        waitDuration: const Duration(milliseconds: 500),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(onTap: widget.onTap, child: child),
        ),
      ),
    );
  }
}

/// 悬停回调包装（避免每处都写 MouseRegion）。
class _HoverTarget extends StatelessWidget {
  const _HoverTarget({required this.child, required this.onHover});

  final Widget child;
  final ValueChanged<bool> onHover;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => onHover(true),
    onExit: (_) => onHover(false),
    child: child,
  );
}

/// 带边框的文字小按钮（对应设计稿 .btnp）。
class NPillButton extends StatefulWidget {
  const NPillButton({
    super.key,
    required this.label,
    this.ic,
    this.onTap,
    this.primary = false,
    this.tooltip,
  });

  final String label;
  final NIc? ic;
  final VoidCallback? onTap;
  final bool primary;
  final String? tooltip;

  @override
  State<NPillButton> createState() => _NPillButtonState();
}

class _NPillButtonState extends State<NPillButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final bg = widget.primary
        ? (_hover ? t.accent2 : t.accent)
        : (_hover ? t.hover : t.bg);
    final fg = widget.primary ? Colors.white : (_hover ? t.text : t.muted);
    final border = widget.primary ? bg : (_hover ? t.line2 : t.line2);

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (widget.ic != null) ...<Widget>[
          NIcon(widget.ic!, size: 14, color: fg),
          const SizedBox(width: 6),
        ],
        Text(
          widget.label,
          style: TextStyle(
            fontSize: 12,
            color: fg,
            fontWeight: widget.primary ? FontWeight.w500 : FontWeight.w400,
          ),
        ),
      ],
    );

    return Semantics(
      button: true,
      label: widget.tooltip ?? widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: NMotion.fast,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: bg,
              border: Border.all(color: border),
              borderRadius: NRadius.r8,
            ),
            child: Center(child: content),
          ),
        ),
      ),
    );
  }
}

/// 胶囊筛选项（对应设计稿 .chip）。
class NChip extends StatefulWidget {
  const NChip({
    super.key,
    required this.label,
    this.count,
    this.ic,
    this.on = false,
    this.onTap,
  });

  final String label;
  final int? count;

  /// 可选的左侧小图标（例如「清空筛选」前的叉）
  final NIc? ic;
  final bool on;
  final VoidCallback? onTap;

  @override
  State<NChip> createState() => _NChipState();
}

class _NChipState extends State<NChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final on = widget.on;
    final border = on ? t.accent : (_hover ? t.accent : t.line2);
    final fg = on ? t.accent2 : (_hover ? t.text : t.muted);

    return Semantics(
      button: true,
      selected: on,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: NMotion.fast,
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: on ? t.accentSoft : t.bg,
              border: Border.all(color: border),
              borderRadius: const BorderRadius.all(Radius.circular(20)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (widget.ic != null) ...<Widget>[
                  NIcon(widget.ic!, size: 12, color: fg),
                  const SizedBox(width: 5),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12,
                    color: fg,
                    fontWeight: on ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
                if (widget.count != null) ...<Widget>[
                  const SizedBox(width: 6),
                  Text(
                    '${widget.count}',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: on ? t.accent2 : t.faint,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 细分隔线。
class NSep extends StatelessWidget {
  const NSep({super.key, this.height = 18, this.vertical = true});

  final double height;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Container(
      width: vertical ? 1 : null,
      height: vertical ? height : 1,
      margin: vertical
          ? const EdgeInsets.symmetric(horizontal: 6)
          : const EdgeInsets.symmetric(vertical: 6),
      color: t.line,
    );
  }
}

/// 进度条（设计稿 .mini / .bar2 / .ft 都用它）。
class NProgress extends StatelessWidget {
  const NProgress({
    super.key,
    required this.value,
    required this.color,
    this.height = 5,
    this.track,
  });

  final double value;
  final Color color;
  final double height;
  final Color? track;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: Container(
        height: height,
        color: track ?? t.line2,
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: value.clamp(0.0, 1.0),
          child: Container(color: color),
        ),
      ),
    );
  }
}

/// 星级显示（列表/网格都用）。
/// 0 分显示「未评分」而不是 5 颗空星 —— 空星看起来像「评价很低」，会误导。
///
/// [onTap] 非空时整块可点（书架列表与网格里点一下就改分）。
/// 命中区按 12px 的星算只有 12×12，四端里最难戳的就是它，
/// 所以上下各补一圈 padding，落点松一点也能中。
class NStars extends StatelessWidget {
  const NStars({
    super.key,
    required this.rating,
    this.size = 12,
    this.showEmpty = true,
    this.onTap,
  });

  final int rating;
  final double size;

  /// 是否在 0 分时显示「未评分」文字
  final bool showEmpty;

  /// 点一下要做什么（通常是弹星级编辑窗）。null = 只读。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    if (rating <= 0 && showEmpty) {
      final Widget label = Text(
        '未评分',
        style: TextStyle(fontSize: 10.5, color: t.faint),
      );
      if (onTap == null) return label;
      return Tooltip(
        message: '点一下给这本书打分',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: label,
          ),
        ),
      );
    }
    final Widget row = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 0; i < 5; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 1),
          NIcon(
            NIc.star,
            size: size,
            color: i < rating ? t.accent : t.line2,
            // 填充实心星表示已给分，描边空星表示未给
            stroke: i < rating ? 1.2 : 1.2,
          ),
        ],
      ],
    );
    if (onTap == null) {
      return Semantics(label: rating > 0 ? '$rating 星' : '未评分', child: row);
    }
    return Semantics(
      label: rating > 0 ? '$rating 星' : '未评分',
      child: Tooltip(
        message: '点一下修改评分',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: row,
            ),
          ),
        ),
      ),
    );
  }
}

/// 小标签（设计稿里的 .tagx）。
class NTag extends StatelessWidget {
  const NTag(this.label, {super.key, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final c = color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: c == null ? t.panel2 : c.withValues(alpha: 0.14),
        borderRadius: NRadius.r5,
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 9.5, color: c ?? t.muted),
      ),
    );
  }
}

/// 书封（渐变 + 书脊暗边 + 右上角格式角标 + 右下角笔迹标记 + 底部进度）。
/// 网格视图和开始页都用同一个，保证观感一致。
class NBookCover extends StatelessWidget {
  const NBookCover({
    super.key,
    required this.c1,
    required this.c2,
    required this.kind,
    this.title = '',
    this.author = '',
    this.progress = 0,
    this.writing = false,
    this.radius = 5,
    this.showText = true,
  });

  final Color c1, c2;
  final String kind;
  final String title, author;
  final double progress;
  final bool writing;
  final double radius;

  /// 小尺寸封面（列表行的缩略图）不必画字
  final bool showText;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    final br = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: br,
      child: Stack(
        children: <Widget>[
          // 渐变底
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[c1, c2],
                ),
              ),
            ),
          ),
          // 书脊暗边（让色块看起来像书，不是卡片）
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: radius + 2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: <Color>[
                    Colors.black.withValues(alpha: 0.34),
                    Colors.black.withValues(alpha: 0.10),
                  ],
                ),
              ),
            ),
          ),
          // 内高光
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: br,
                border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
              ),
            ),
          ),
          if (showText) ...<Widget>[
            Positioned(
              left: radius + 10,
              right: 30,
              top: 11,
              child: Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  shadows: <Shadow>[
                    Shadow(color: Color(0x59000000), blurRadius: 2, offset: Offset(0, 1)),
                  ],
                ),
              ),
            ),
            Positioned(
              left: radius + 10,
              right: 10,
              bottom: 12,
              child: Text(
                author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9,
                  color: Colors.white.withValues(alpha: 0.72),
                  shadows: const <Shadow>[
                    Shadow(color: Color(0x4D000000), blurRadius: 2, offset: Offset(0, 1)),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.94),
                  borderRadius: NRadius.r5,
                ),
                child: Text(
                  kind,
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF3F3A33),
                  ),
                ),
              ),
            ),
            if (writing)
              Positioned(
                bottom: 9,
                right: 8,
                child: Container(
                  width: 17,
                  height: 17,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.94),
                    shape: BoxShape.circle,
                    boxShadow: NShadow.sh1,
                  ),
                  alignment: Alignment.center,
                  child: NIcon(NIc.pen, size: 11, color: t.accent2),
                ),
              ),
          ],
          // 底部进度
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.22)),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: progress.clamp(0.0, 1.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 带点实心/描边的小圆点（状态、颜色图例）。
class NDot extends StatelessWidget {
  const NDot(this.color, {super.key, this.size = 7});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// 空状态：图标 + 一句话 + 可选动作。
/// 设计规范要求空状态必须有设计，不能只留一片空白。
class NEmpty extends StatelessWidget {
  const NEmpty({
    super.key,
    required this.ic,
    required this.title,
    this.hint,
    this.action,
  });

  final NIc ic;
  final String title;
  final String? hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = context.tok;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: t.panel2, borderRadius: NRadius.r12),
              alignment: Alignment.center,
              child: NIcon(ic, size: 24, color: t.faint),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: t.muted),
            ),
            if (hint != null) ...<Widget>[
              const SizedBox(height: 5),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: t.faint),
              ),
            ],
            if (action != null) ...<Widget>[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// 一句话反馈。增删改查都走它。
///
/// 不用 `ScaffoldMessenger.showSnackBar`：书籍库、详情窗都是挂在 `Stack` 上的
/// 浮层，SnackBar 会跑到最底下那一层去 —— 用户正看着浮层，提示却在它背后。
/// 这里用 `OverlayEntry` 自己在最上层飘一条。
///
/// 多本操作必须说清「几条成功、几条失败、失败的原因」，只说「成功」等于
/// 让用户自己去发现少了什么。
void showToast(BuildContext context, String message) {
  final NoteTokens t = context.tok;
  final OverlayState overlay = Overlay.of(context, rootOverlay: true);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (BuildContext c) => Positioned(
      left: 0,
      right: 0,
      bottom: 28,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: t.text,
              borderRadius: NRadius.r8,
              boxShadow: NShadow.sh2,
            ),
            child: Text(message, style: TextStyle(fontSize: 12, color: t.bg)),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  Future<void>.delayed(const Duration(milliseconds: 1800), () {
    // 用户可能在 1.8 秒内就关了窗、退了页面 —— 那时 entry 已不在树上，
    // 直接 remove 会抛「not mounted」。
    if (entry.mounted) entry.remove();
  });
}

