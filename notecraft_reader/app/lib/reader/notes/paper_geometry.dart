/// 「纸几何」抽象：**气球层唯一需要知道的东西**。
///
/// 为什么要有它（2026-11-15）：EPUB 与 PDF 的纸/高亮坐标来自两条完全不同的链
/// （EPUB 自己排版、`_paperOnStage` 直接量；PDF 靠 pdfrx 的
/// `calcRectForRectInsidePage` + `documentToGlobal` 换算）。气球层如果直接读宿主
/// 字段，就只能服务一种格式，而且双书/拆分时"读哪一格"会变成一堆 if。
///
/// 抽成接口之后：**每个 pane×col 一个气球层实例，各自拿自己的 PaperGeometry**，
/// 双书与拆分不需要任何特判 —— 它们本来就是各自独立的窗口/栏。
library;

import 'dart:ui' show Rect;

abstract class PaperGeometry {
  /// 纸在**舞台坐标**里的矩形；量不到（首帧/切书瞬间）返回 null。
  ///
  /// 返回 null 时调用方**不画气球**（宁可这一帧没有，也不要画到错位置）。
  Rect? paperOnStage(int page);

  /// 一条批注（标记 uid 或 `note:<id>`）在本页的**高亮矩形**（舞台坐标）。
  Rect? markOnStage(String uid, int page);

  /// 页面缩放：pt → px。
  double get scale;
}

/// 用回调实现的 [PaperGeometry]（宿主把现有 helper 传进来即可，不新增状态）。
class CallbackPaperGeometry implements PaperGeometry {
  const CallbackPaperGeometry({
    required this.paper,
    required this.mark,
    required this.scale,
  });

  final Rect? Function(int page) paper;
  final Rect? Function(String uid, int page) mark;

  @override
  final double scale;

  @override
  Rect? paperOnStage(int page) => paper(page);

  @override
  Rect? markOnStage(String uid, int page) => mark(uid, page);
}
