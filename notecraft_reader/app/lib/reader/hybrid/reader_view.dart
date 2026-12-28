/// 阅读器的六种排版视图。
///
/// 这是**阅读器的通用语言**，PDF 与 EPUB 都用同一套名字：
/// 用户在 PDF 里选「双页」，在 EPUB 里也选「双页」，两边的按钮位置与图标一致。
/// 两种格式各自把它翻译成自己引擎的说法（EPUB 是 foliate 的 flow + columns，
/// PDF 是我们自己的拼页），但界面上的名字不变。
///
/// 这个文件是**纯数据**：不 import Flutter，也不认识任何控件。所以
/// 「水平拆分到底该用 Row 还是 Column」不在这里回答——调用方看
/// [isHorizontalSplit] 自己挑方向。这里只保证语义自洽，并且能被单元测试直接钉住。
///
/// 有两件事**故意不是**枚举值：
///
/// 1. 「双页时封面单独占一屏」是叠在任意视图上的开关，不是第七种视图；
/// 2. 它也不是 [spread] 的变体——用户可以在单页、双页、连续、拆分里打开它。
///
/// 拼页规则全部集中在 [pagesInSpread] / [pagesInSlot] / [slotOfPage] /
/// [slotCount] 里，谁要拼页就调它们，别在别处重算。
enum ReaderViewMode {
  /// 一次一页。
  single('单页', '一次一页'),

  /// 一条长条往下滚，只有一栏。
  singleScroll('单页连续', '一条长条往下滚'),

  /// 一次两页并排。
  spread('双页', '一次两页并排'),

  /// 一条长条往下滚，两栏并排。
  spreadScroll('双页连续', '一次两页，成对往下翻'),

  /// 一条长条**往右**滚，只有一栏（用户 2026-11-15）。
  ///
  /// 与 [singleScroll] 只差主轴方向。PDF 侧由 pdfrx `layoutPages` 把页横着摆
  /// + `scrollHorizontallyByMouseWheel` 把滚轮接横轴；EPUB 侧的分页舞台只有纵轴
  /// （见 docs/EVAL-horizontal-continuous.md），所以菜单里只对 PDF 出现这一档。
  singleScrollHorizontal('横向连续', '一条长条往右滚'),

  /// 一本书分成左右两个独立界面，各自滚/翻，互不影响。
  split('拆分视图', '左右两个独立界面，各自阅读'),

  /// 一本书分成上下两个独立界面，各自滚/翻，各有自己的滚动条。
  ///
  /// 与 [split] 只差窗格方向：两个窗格仍然是两条独立阅读位置、两条独立滚动条。
  splitHorizontal('水平拆分视图', '上下两个独立界面，各自滚/翻，各有自己的滚动条');

  const ReaderViewMode(this.label, this.hint);

  final String label;
  final String hint;

  /// 拆分视图要两个窗格。左右拆分和上下拆分都是。
  bool get isSplit =>
      this == ReaderViewMode.split || this == ReaderViewMode.splitHorizontal;

  /// 上下两个窗格（而不是左右）。
  ///
  /// 调用方据此选主轴方向；这个文件不引入 Flutter，所以不返回 Axis。
  bool get isHorizontalSplit => this == ReaderViewMode.splitHorizontal;

  /// 连续滚动（不是一次一屏）。
  bool get isScroll =>
      this == ReaderViewMode.singleScroll ||
      this == ReaderViewMode.spreadScroll ||
      this == ReaderViewMode.singleScrollHorizontal;

  /// 连续滚动的**主轴**是横向（只有 PDF 支持）。
  bool get isHorizontalScroll => this == ReaderViewMode.singleScrollHorizontal;

  /// 一次显示几页/几栏。
  ///
  /// 这是**一屏最多几页**；「封面单独占一屏」打开时，封面那一屏只有一页，
  /// 具体那一屏放哪几页由 [pagesInSlot] 决定，别拿 columns 当页数算。
  int get columns =>
      (this == ReaderViewMode.spread || this == ReaderViewMode.spreadScroll) ? 2 : 1;

  /// 翻译成 foliate 的 flow 取值。
  String get flow => isScroll ? 'scrolled' : 'paginated';

  /// 除拆分视图外，窗口里只有一个窗格。
  int get paneCount => isSplit ? 2 : 1;

  static ReaderViewMode byName(String? name) => ReaderViewMode.values.firstWhere(
        (ReaderViewMode m) => m.name == name,
        orElse: () => ReaderViewMode.single,
      );
}

// ---------------------------------------------------------------------------
// 拼页规则（纯函数，无状态，可单测）
//
// 「一屏」在这里叫 slot（槽位），从 0 数；「页」是 0 基下标，从 0 数。
// 两套数都从 0 开始，所以 slot 不等于 page：封面单独成屏时 slot 0 只有 page 0，
// 于是后面的配对整体错开一页。
// ---------------------------------------------------------------------------

/// 第 [slot] 槽往右/往下**最多**放几页。
///
/// 封面单独成屏（[coverAlone] 为真）时，第 0 槽只有封面一页，其余槽仍然两页。
/// 这就是「故意偏移一页」的来源：
///
/// - coverAlone 关：0-1 / 2-3 / 4-5 …
/// - coverAlone 开：0 / 1-2 / 3-4 / 5-6 …（配对整体后移一页）
///
/// 返回的是**容量**，不是实际页数：最后一槽可能不满，见 [pagesInSlot]。
int pagesInSpread(int slot, bool coverAlone) {
  if (slot < 0) return 0;
  if (coverAlone && slot == 0) return 1;
  return 2;
}

/// 第 [slot] 槽实际显示哪些页（0 基下标，升序）。
///
/// 越界槽位、空书（[pageCount] <= 0）都返回空列表；最后一槽不满只返回存在的页，
/// 也就是说返回长度可能小于 [pagesInSpread]，但永远是 [0, pageCount) 的子集。
List<int> pagesInSlot(int slot, bool coverAlone, int pageCount) {
  if (slot < 0 || pageCount <= 0) return const <int>[];
  // coverAlone 时第 0 槽吃掉 page 0，之后每槽从奇数页起跳。
  final int first = coverAlone ? (slot == 0 ? 0 : 2 * slot - 1) : 2 * slot;
  final int capacity = pagesInSpread(slot, coverAlone);
  final List<int> pages = <int>[];
  for (int i = 0; i < capacity; i++) {
    final int page = first + i;
    if (page >= pageCount) break;
    pages.add(page);
  }
  return pages;
}

/// 第 [pageIndex] 页落在哪个槽位（[pagesInSlot] 的逆运算）。
///
/// 负下标返回 -1。同一槽内的两页返回同一个槽号。
int slotOfPage(int pageIndex, bool coverAlone) {
  if (pageIndex < 0) return -1;
  if (!coverAlone) return pageIndex ~/ 2;
  // page 0 独占 slot 0；page 1 落 slot 1，page 2 也落 slot 1，以此类推。
  return pageIndex == 0 ? 0 : (pageIndex + 1) ~/ 2;
}

/// [pageCount] 页的书一共占几个槽位。
///
/// 空书返回 0。它同时也是「下一个空槽」的下标：
/// [pagesInSlot] 用这个数当 slot 参数必然返回空列表。
int slotCount(int pageCount, bool coverAlone) {
  if (pageCount <= 0) return 0;
  if (!coverAlone) return (pageCount + 1) ~/ 2;
  // 封面独占一槽 + 剩下 pageCount - 1 页两页一槽。
  return 1 + pageCount ~/ 2;
}
