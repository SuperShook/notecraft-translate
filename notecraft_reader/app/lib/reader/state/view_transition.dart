// 双书进出的**状态转移**（纯函数，可单测）。
//
// ## 为什么单独成文件
//
// 宿主 `_HybridScreenState` 泵不起来（`initState` 就开 WebView2 / pdfrx，
// 测试环境没有那套原生件 —— 见 `test/shell_wiring_test.dart` 的说明）。
// 而「进/退双书之后视窗应该是什么样」正是我失败三次的地方：
// 每次都是「看屏幕觉得对，一进双书就崩」。
//
// 所以把状态转移抽成纯函数，用测试钉住 —— 这就是「推演的机器版本」。
//
// ## 与 `DualBookModeMemo` 的分工
//
// · `DualBookModeMemo` 记「进之前是什么档、什么比例」（跨调用的记忆）
// · 本文件算「给定当前状态 + 操作，新状态是什么」（单次转移）
//
// 两者都不碰 Flutter，都能单测。
library;

import '../hybrid/reader_view.dart' show ReaderViewMode;
import '../view/view_mode.dart' show readerViewSlotIndexOf;

/// 视窗的**可观察状态**（进/退双书要动的那几样）。
///
/// 只装「用户能看见的」和「渲染依赖的」：格数 / 每格的书 / 每格的档 /
/// 格内拆没拆 / 激活格。不装滚动偏移、页内锚点（那些有自己的测试）。
class ViewState {
  const ViewState({
    required this.dualBook,
    required this.mode,
    required this.paneModes,
    required this.paneInnerModes,
    required this.paneBooks,
    required this.activePane,
  });

  /// 单书起步。
  const ViewState.single({
    this.mode = ReaderViewMode.singleScroll,
    this.paneBooks = const <String?>[null, null],
  })  : dualBook = false,
        paneModes = const <ReaderViewMode>[
          ReaderViewMode.single,
          ReaderViewMode.single,
          ReaderViewMode.single,
          ReaderViewMode.single,
        ],
        paneInnerModes = const <ReaderViewMode?>[null, null],
        activePane = 0;

  /// 是不是双书（两格都装了书）。
  final bool dualBook;

  /// 全局排版档（单格时就是它；多格时是根 splitter 的方向）。
  final ReaderViewMode mode;

  /// 每格每栏的档（4 槽，下标见 [readerViewSlotIndexOf]）。
  final List<ReaderViewMode> paneModes;

  /// 每格的格内拆分（null = 没拆）。
  final List<ReaderViewMode?> paneInnerModes;

  /// 每格的书（key）。
  final List<String?> paneBooks;

  /// 激活格。
  final int activePane;

  /// 现在有几格。**唯一判据**（早先 `_paneCount` / `snapshotView` / `_syncTree`
  /// 各算一遍，三份写法不同 —— AGENTS §3 禁止）。
  int get paneCount => (dualBook || mode.isSplit) ? 2 : 1;

  /// 第 [pane] 格第 [col] 栏的档。
  ReaderViewMode modeAt(int pane, int col) {
    if (paneCount <= 1) return mode;
    final ReaderViewMode m = paneModes[readerViewSlotIndexOf(pane, col)];
    return m.isSplit ? ReaderViewMode.single : m;
  }

  /// 第 [pane] 格拆没拆。
  ReaderViewMode? innerAt(int pane) =>
      (pane >= 0 && pane < 2) ? paneInnerModes[pane] : null;

  ViewState copyWith({
    bool? dualBook,
    ReaderViewMode? mode,
    List<ReaderViewMode>? paneModes,
    List<ReaderViewMode?>? paneInnerModes,
    List<String?>? paneBooks,
    int? activePane,
  }) =>
      ViewState(
        dualBook: dualBook ?? this.dualBook,
        mode: mode ?? this.mode,
        paneModes: paneModes ?? this.paneModes,
        paneInnerModes: paneInnerModes ?? this.paneInnerModes,
        paneBooks: paneBooks ?? this.paneBooks,
        activePane: activePane ?? this.activePane,
      );

  @override
  String toString() => 'ViewState(dual=$dualBook, mode=${mode.name}, '
      'inner=$paneInnerModes, books=$paneBooks, active=$activePane)';
}

/// **进双书**的状态转移（照 BookxNote：`toggleSplit(true)` + 第二格装书）。
///
/// 规则（全部来自用户裁定）：
/// 1. 双书恒左右拆分（`mode = split`）
/// 2. 进来前是拆分档 ⟹ 把它落到**左格内部**（`paneInnerModes[0]`），保住用户那一层
/// 3. 第二格先装同一本书（`_paneBooks[1] ??= _book`），之后由用户换
ViewState enterDualBook(ViewState s, {String? secondBook}) {
  final String? first = s.paneBooks[0] ?? s.paneBooks[1];
  final List<ReaderViewMode?> inner = <ReaderViewMode?>[...s.paneInnerModes];
  // 进来前是拆分档 ⟹ 落到左格内部（用户 2026-11-17：「拆分视图会被挤掉，
  // 而 bookxnote 这里是独立的」）。
  if (s.mode.isSplit && inner[0] == null) inner[0] = s.mode;
  return s.copyWith(
    dualBook: true,
    mode: ReaderViewMode.split,
    paneInnerModes: inner,
    paneBooks: <String?>[first, secondBook ?? first],
  );
}

/// **退双书**的状态转移（照 BookxNote：`toggleSplit(false)`）。
///
/// 规则（全部来自用户裁定）：
/// 1. 保留**激活那一格**的样子（「哪个激活窗口之前什么样，退出来依旧是什么样子」）
/// 2. 保留格的格内拆分**提升成根拆分**（两个视图 ⟹ 整幅拆分）
/// 3. 提升后清空格内拆分（否则 2 格 × 2 栏 = 4 视图）
/// 4. 保留格的两栏档搬到 slot 0
ViewState exitDualBook(ViewState s, {required ReaderViewMode fallbackMode}) {
  final int keep = s.activePane.clamp(0, 1);
  final ReaderViewMode? keptInner = s.paneInnerModes[keep];
  // 保留格自己的档（不是「进双书之前那一档」—— 那是左格的状态）。
  final ReaderViewMode exitMode =
      keptInner ?? s.paneModes[readerViewSlotIndexOf(keep, 0)];
  final List<ReaderViewMode> modes = <ReaderViewMode>[...s.paneModes];
  for (int col = 0; col < 2; col++) {
    modes[readerViewSlotIndexOf(0, col)] =
        s.paneModes[readerViewSlotIndexOf(keep, col)];
  }
  return s.copyWith(
    dualBook: false,
    // **`exitMode` 原样用**：它是保留格自己的档。
    // 早先写成 `exitMode.isSplit ? fallbackMode : exitMode` —— 逻辑反了：
    // 保留格拆了（`isSplit`）时反而回退成单页，拆分就丢了。
    // `fallbackMode` 只在 `exitMode` 本身是拆分档但**没有格内拆分可提升**时用
    // （那种情况不该出现：拆分档必然伴随 `paneInnerModes` 非空）。
    mode: exitMode,
    paneModes: modes,
    // 提升后清空（保留格那一层已经变成根拆分了）。
    paneInnerModes: const <ReaderViewMode?>[null, null],
    paneBooks: <String?>[s.paneBooks[keep], null],
    activePane: 0,
  );
}