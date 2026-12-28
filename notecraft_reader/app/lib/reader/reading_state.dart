/// **阅读状态：一个模块，一套语义，两种格式共用。**
///
/// 背景（2026-11-12 的教训，写在这里防止再走回头路）：
/// 之前"页号 / 页内位置 / 缩放"散在四个文件、十几处判据里，每修一个现象就在
/// 旁边加一条新机制（pending 锚点、restoreToken、临时采百分比、退出写回……），
/// 结果同一语义有四五条并发路径互相覆盖，谁最后跑谁说了算。
///
/// 现在只保留三件事，且**与版面无关**：
///   · page：页码（0 基）；
///   · anchor：视口顶部落在文档的哪一点
///       - EPUB：纸张 Y（每页内 0..纸高）
///       - PDF：文档坐标 (x, y)
///   · zoom：**屏幕 px / 页面 pt**（绝对倍率）
///
/// 为什么 zoom 用绝对倍率而不是"适合窗口的百分比"：
///   用户 2026-11-12 明确："进退双书 = 一次左右窗口压缩/展开"，缩窗口时纸的
///   物理大小不变、内容按新宽度重排 —— 这正是绝对倍率的语义。相对百分比会让
///   同一个数在半幅格里算出另一种纸大小，看起来就是"比例被改了"。
library;

import 'dart:convert';
import 'dart:ui' show Offset;

/// 页内位置的种类。`none` = 只记页、不记页内偏移（落到页顶）。
enum ReadingAnchorKind { none, epubPaperY, pdfDoc }

/// 一本书的阅读状态（不可变值对象）。
class ReadingState {
  const ReadingState({
    required this.page,
    required this.zoom,
    this.anchorKind = ReadingAnchorKind.none,
    this.paperY,
    this.doc,
    this.fit = 'fitPage',
  });

  final int page;

  /// 绝对倍率：屏幕 px / 页面 pt。<= 0 视为无效（调用方回退默认）。
  final double zoom;

  final ReadingAnchorKind anchorKind;

  /// EPUB：页内纸张 Y。
  final double? paperY;

  /// PDF：视口左上角对应的文档坐标。
  final Offset? doc;

  /// 适配方式名（fitPage / fitWidth / actual），开书时恢复。
  final String fit;

  static const ReadingState empty =
      ReadingState(page: 0, zoom: 1.0);

  bool get isValid => page >= 0 && zoom > 0.01 && zoom.isFinite;

  /// 归一到合法范围；anchor 与 kind 不一致时以 kind 为准。
  ReadingState normalized() {
    final double z = (zoom.isFinite && zoom > 0.01) ? zoom.clamp(0.05, 8.0) : 1.0;
    double? py = paperY;
    Offset? d = doc;
    var kind = anchorKind;
    if (kind == ReadingAnchorKind.epubPaperY && (py == null || !py.isFinite)) {
      kind = ReadingAnchorKind.none;
      py = null;
    }
    if (kind == ReadingAnchorKind.pdfDoc && d == null) {
      kind = ReadingAnchorKind.none;
    }
    if (kind == ReadingAnchorKind.none) {
      py = null;
      d = null;
    }
    return ReadingState(
      page: page < 0 ? 0 : page,
      zoom: z,
      anchorKind: kind,
      paperY: py,
      doc: d,
      fit: fit,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'v': 2,
        'fit': fit,
        'page': page,
        'zoom': zoom,
        'anchorKind': anchorKind.name,
        'anchor': switch (anchorKind) {
          ReadingAnchorKind.pdfDoc => <double>[doc!.dx, doc!.dy],
          ReadingAnchorKind.epubPaperY => paperY,
          ReadingAnchorKind.none => null,
        },
      };

  String encode() => jsonEncode(toJson());

  /// 解析 v2；不认识就返回 null（调用方回退到"无记忆"）。
  static ReadingState? decode(String raw) {
    try {
      final Object? o = jsonDecode(raw);
      if (o is! Map) return null;
      if ((o['v'] as num?)?.toInt() != 2) return null;
      return fromJson(o);
    } catch (_) {
      return null;
    }
  }

  static ReadingState? fromJson(Map<Object?, Object?> o) {
    try {
      // **page 必须存在**：缺页的记录等于"没有记忆"，让调用方走默认整页起步，
      // 而不是被当成"第 0 页"（那会把别人刚读到的位置覆盖成页首）。
      if (o['page'] is! num) return null;
      final Object? a = o['anchor'];
      Offset? d;
      double? py;
      var kind = ReadingAnchorKind.none;
      final String kindName = (o['anchorKind'] as String?) ?? '';
      if (a is List && a.length == 2 && a[0] is num && a[1] is num) {
        d = Offset((a[0] as num).toDouble(), (a[1] as num).toDouble());
        kind = ReadingAnchorKind.pdfDoc;
      } else if (a is num) {
        py = a.toDouble();
        kind = ReadingAnchorKind.epubPaperY;
      } else if (kindName == ReadingAnchorKind.pdfDoc.name) {
        kind = ReadingAnchorKind.none;
      }
      final double z = (o['zoom'] as num?)?.toDouble() ?? 1.0;
      return ReadingState(
        page: (o['page'] as num?)?.toInt() ?? 0,
        zoom: z,
        anchorKind: kind,
        paperY: py,
        doc: d,
        fit: (o['fit'] as String?) ?? 'fitPage',
      ).normalized();
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() =>
      'ReadingState(page=$page, zoom=${zoom.toStringAsFixed(3)}, '
      'kind=${anchorKind.name}, paperY=$paperY, doc=$doc)';
}
