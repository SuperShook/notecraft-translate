// 双书进出的视图档记录 + 每格缩放规则。
//
// 为什么单独成文件：这几条都是纯规则，而宿主泵不起来（initState 就开
// WebView2 / pdfrx），「退出双书后自动变成左右拆分」「退出后被重新铺满」
// 这类判据只能在纯函数层钉住（见 test/dual_book_view_mode_test.dart）。
library;

import 'dart:math' as math;

import '../hybrid/reader_view.dart' show ReaderViewMode;
import '../view/view_mode.dart' show pagedPaneIndexOf;

/// 「进双书之前是什么档、什么比例」的唯一记录点，以及退出时该还原成什么。
///
/// 双书**恒左右拆分**（进来必然改档）；退出若不还原，单书就留在 split 档里 ——
/// 用户报的「退出双书后自动变成左右拆分」正是少这一步。记档与还原都只走这里，
/// 别在别处另记一份（同一语义只写一处判据）。
///
/// **比例与档是同一份记录**：退出时 _setMode 会把适配方式切回 fitPage、把用户
/// 乘数归 1（那是换档重排该做的事），于是 150% 被「重新铺满」—— 用户报的第二
/// 条 bug。档与比例必须一起记、一起取（[DualBookExit]），少记一个，另一个就
/// 等于没记。
class DualBookModeMemo {
  ReaderViewMode? _before;
  double? _scale;

  /// 进双书：记下**档 + 那一个显示比例**，返回要下发的档（恒左右拆分）。
  ///
  /// 只记一个数（[scale]）—— 用户在「缩放 ▸」里读到的那一个百分比。不再记
  /// 「适配方式 + 四槽乘数」两张表：那是**相对量**，退出时还要再乘一次适配倍率，
  /// 乘错一次就是用户报的「比例记得更差劲」。
  ReaderViewMode enter(ReaderViewMode current, {double? scale}) {
    _before = current;
    _scale = scale;
    return ReaderViewMode.split;
  }

  /// 退双书：返回要还原的档 / 适配方式 / 比例并清空记录。
  ///
  /// 没记到（启动即双书，或状态由外部塞进来）⟹ 回单页 + 空记录：既不留在
  /// 拆分档，也不凭猜去还原一个没人记过的档/比例。
  DualBookExit exit() {
    final ReaderViewMode back = _before ?? ReaderViewMode.single;
    final double? scale = _scale;
    _before = null;
    _scale = null;
    return DualBookExit(mode: back, scale: scale);
  }
}

/// 退出双书要还原的那一份记录：**档 + 一个显示比例**。
///
/// 为什么合成一个类型而不是几个 getter：分开写的时候「还原了档、忘了还原比例」
/// 是一个看起来完全正常的 diff，而用户看到的就是「退出双书后被重新铺满」。
class DualBookExit {
  const DualBookExit({required this.mode, this.scale});

  /// 进双书之前那一档视图。
  final ReaderViewMode mode;

  /// 进双书之前**屏幕上的显示比例**（1.0 = 100%，就是「缩放 ▸」里那个数）。
  ///
  /// 是**绝对量**（屏幕逻辑像素 / 纸张点），不是「适配倍率的乘数」：乘数还要再
  /// 乘一次适配倍率，而适配倍率随档位与格宽变 —— 于是退出时要么少还原一样，
  /// 要么多 refit 一次把写回的值再算一遍（后者就是用户报的「记得更差劲」）。
  /// null = 没记过（启动即双书）：这时不动，按 _setMode 的默认走。
  final double? scale;
}

/// 一格缩放乘数落在表的哪一项。与 [pagedPaneIndexOf] 是**同一条规则**（拆分
/// 跟指针走，否则恒为第 0 格）—— 复用而不另写，免得「翻页翻左边、缩放缩右
/// 边」这种两边下注的 bug。
int paneZoomIndexOf({required bool split, required int activePane}) =>
    pagedPaneIndexOf(split: split, activePane: activePane);

/// 把第 [pane] 格的乘数乘上 [f]，其余格**原样不动**。返回新表（不改入参）。
///
/// 夹的是**乘积**：只夹乘数会让纸面倍率冲出 4 倍上限。[limit] 由调用方按
/// 适配倍率算（4 / fit），那是舞台真正装得下的范围。
List<double> paneZoomScaled(
  List<double> zooms, {
  required int pane,
  required double f,
  required double limit,
}) {
  // 格数恒定：空表给 2 项默认，绝不返回长度 1 或 0（同 pagedWithPanePage）。
  final List<double> next =
      zooms.isEmpty ? <double>[1, 1] : List<double>.of(zooms);
  final int at = pane.clamp(0, next.length - 1);
  final double hi = limit.isFinite && limit > 0.25 ? limit : 4.0;
  next[at] = (next[at] * f).clamp(0.25, hi);
  return next;
}

/// 「显示比例 → 乘数」的**唯一一步**：乘数 = 目标比例 ÷ 适配倍率。
///
/// 双书退出还原比例只走这里（两种格式共用）：比例是绝对量、乘数是相对量，
/// 两者之间只有这一个换算。夹的是**乘积**（同 [paneZoomScaled]）：舞台装不下
/// 的上限是 4.0，下限 0.25。
double pagedZoomMulForScale(double scale, double fit) {
  if (!(fit > 0.01) || !(scale > 0)) return 1.0;
  return (scale / fit).clamp(0.25, 4.0 / math.max(0.01, fit));
}