import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../../engines/book_locator.dart';

/// 「字格」：一个字符在当前排版下占的那块地方。
///
/// 水平 = caret(i) → caret(i+1) 的宽度（**含字距**，不是字形墨迹的宽）；
/// 垂直 = 整行的**行箱**（不是字形高）。这两条来自 DECISIONS-ink-v1.md §C3 ②：
/// 用户圈一个字时，圈的是「这个字的位置」，不是这个字的笔画轮廓；
/// 用字形高做归一化会让上下留白随字体变化，字距同理。
///
/// [index] 是它在**这一次区间内**的序号（0 基），不是全书字符偏移 ——
/// 落笔时的锚把区间钉住了，重排后只要区间还解析得出来，序号就仍然对得上。
@immutable
class CharCell {
  const CharCell({
    required this.index,
    required this.page,
    required this.rect,
    required this.lineBox,
  });

  final int index;
  final int page;

  /// 这个字占的横条。
  final Rect rect;

  /// 这个字所在整行的行箱。v 归一化到它，所以 [rect] 必须落在 [lineBox] 的水平范围内。
  final Rect lineBox;

  @override
  String toString() => 'Cell($index p$page ${rect.left.toStringAsFixed(1)},'
      '${rect.top.toStringAsFixed(1)} ${rect.width.toStringAsFixed(1)}x${rect.height.toStringAsFixed(1)})';
}

/// 能给出「区间内每个字符占哪块地方」的书。
///
/// **为什么不把它加进 [LocatableBook]**：那个接口在 `app/lib/engines/` 下，
/// 归「阅读引擎」那条会话。跨会话改对方的接口文件是我们明令禁止的（START-HERE 的多窗口规矩）。
/// 所以这里用「能力接口」：书实现了它就用精确字格，没实现就退回整笔平移。
///
/// 落地这条接口时注意：网页侧取字格最直接的路子是逐个字符建 `Range` 再 `getClientRects()`，
/// 那是 N 次布局查询。整段选区的行框（一次查询）已经在 `rectsForCfi` 里有了，
/// 字格应当由行框 + 每行字符数 + caret 位置推出来，而不是每个字查一次。
abstract class CellBook {
  /// 区间 [start, end) 内每个字符的字格，按阅读顺序。
  /// 区间解析不出来时返回空列表 —— 调用方据此**不画**（§A4 宁可不画也不画错）。
  Future<List<CharCell>> cellRuns(BookLocator start, BookLocator end);
}

/// 取字格：书实现了 [CellBook] 才有。
///
/// 没实现就返回空 —— 这里**不做「按行框平均摊」的近似**：
/// 那是把「不知道」伪装成「知道」。字格不准的表现是笔迹慢慢飘开，
/// 而飘开是渐进的、用户说不清哪一刻开始不对的，比干脆不画坏得多。
/// 调用方的正确姿势是：拿不到字格就退回整笔刚体平移（今天的行为），并如实标注。
Future<List<CharCell>> cellsFor(
  LocatableBook book,
  BookLocator start,
  BookLocator end,
) async {
  if (book is! CellBook) return const <CharCell>[];
  try {
    return await (book as CellBook).cellRuns(start, end);
  } catch (_) {
    // 书自己越界时可能抛（实现不一定都做了钳制）。当成「取不到」，让它不画。
    return const <CharCell>[];
  }
}

/// 一行里有几行文字 —— 「走样检测」用（DECISIONS-ink-v1.md §C3 ② 的 lineCount）。
int lineCountOf(List<CharCell> cells) {
  final Set<double> tops = <double>{
    for (final CharCell c in cells) c.lineBox.top,
  };
  return tops.length;
}
