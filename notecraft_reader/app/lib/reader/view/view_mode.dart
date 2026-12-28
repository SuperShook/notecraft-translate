// 视图档与「每格页号表」的全部纯规则。
//
// 为什么单独成文件：宿主一进 initState 就去开 WebView2 / pdfrx，widget 测试
// 泵不起来，所以「翻左格右格不动」「换视图不灰屏」这类判据只能在纯函数这一层
// 钉住（见 test/paged_split_panes_test.dart、shell_wiring_test.dart）。
//
// `ReaderViewMode`（四种阅读视图）不在这里 —— 它早就在
// `reader/hybrid/reader_view.dart`，本文件只收「适配方式」与页号表规则。
library;

/// 三种适配方式（对齐 BookxNote）。
///
/// 缩放 = 适配倍率 × 用户乘数，所以换模式只换「纸面怎么塞进窗口」，
/// 不动用户自己拧到的那一档。
enum ReaderFitMode {
  fitWidth('适合宽度'),
  fitPage('适合页面'),
  actual('实际大小');

  const ReaderFitMode(this.label);

  final String label;

  /// 自动化截图用：`NC_FIT=fitPage` 之类的名字。
  static ReaderFitMode? byName(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final ReaderFitMode m in ReaderFitMode.values) {
      if (m.name == name) return m;
    }
    return null;
  }
}

/// 当前页落在第几格。拆分档跟指针走，其余恒为第 0 格。
///
/// 这是「非拆分时用哪一格」的**唯一**判据 —— 舞台、页码标签、翻页、目录、滚动条
/// 全部经它，写第二遍就会有一处不同步。
int pagedPaneIndexOf({required bool split, required int activePane}) =>
    split ? activePane.clamp(0, 1) : 0;

/// 分页舞台恒有两格（拆分档左右）。这张表的长度是**结构**，不是内容：
/// 任何一个写页号的函数都不许改变它 —— 舞台与滚动条按格号取页号，
/// 长度一旦缩到 1，`_epubPages[1]` 就是 RangeError（release 下兜成灰屏）。
const int kPagedPaneSlots = 2;

/// 把第 [pane] 格挪到 [page]，其余格**原样不动**。返回新表（不改入参）。
///
/// **格数恒定**：返回表长度 == 入参表长度（空表给 [kPagedPaneSlots] 的安全
/// 默认）。越界页号夹进 [0, pageCount)。
List<int> pagedWithPanePage(
  List<int> pages, {
  required int pane,
  required int page,
  required int pageCount,
}) {
  final int value = pageCount <= 0 ? 0 : page.clamp(0, pageCount - 1);
  // 空表（理论上不会有）给长度 kPagedPaneSlots 的默认，**不给长度 1**
  // —— 长度 1 的表正是那次灰屏的直接成因。
  final List<int> next = pages.isEmpty
      ? List<int>.filled(kPagedPaneSlots, 0)
      : List<int>.of(pages);
  next[pane.clamp(0, next.length - 1)] = value;
  assert(next.length == (pages.isEmpty ? kPagedPaneSlots : pages.length),
      'pagedWithPanePage 不许改变格数');
  return next;
}

/// 换视图 / 进出拆分时把两格收拢到同一页（[keep] = 用户正在读的那一页）。
///
/// 不收拢的话：进拆分时第二格会停在上一轮拆分留下的页码上；出拆分时第 0 格
/// 还停在旧位置，读者一按方向键就被拽回上一次拆分的位置。
///
/// [keep] 要按**页数**夹，不能按格数夹 —— 两格只有两个下标，按格数夹会得到
/// 「第 1 页」，也就是一进拆分就把读者拽回开头（这条被测试当场抓住过）。
List<int> pagedCollapsingPanes(
  List<int> pages, {
  required int keep,
  required int pageCount,
}) {
  final int at = pageCount <= 0 ? 0 : keep.clamp(0, pageCount - 1);
  // **格数恒定**：空表给 kPagedPaneSlots 的默认，绝不返回长度 0
  // —— 空表会让任何一次重建都 RangeError（换视图即灰屏）。
  final int slots = pages.isEmpty ? kPagedPaneSlots : pages.length;
  final List<int> next = List<int>.filled(slots, at);
  assert(next.length == (pages.isEmpty ? kPagedPaneSlots : pages.length),
      'pagedCollapsingPanes 不许改变格数');
  return next;
}

/// 把一整张新表换进 [target]，**格数不变**。
///
/// 为什么收成一个函数：调用处曾经写成
///   `target..clear()..addAll(f(List<int>.of(target)))`
/// 而级联的各段按书写顺序执行 —— `clear()` 先跑完，`addAll` 的实参才求值，
/// 于是 `f` 拿到的是**已经被清空的表**：返回长度 1（PagedWithPanePage 的旧
/// 空表分支）甚至长度 0，接下来 `_epubPages[1]` 就是 RangeError。
/// 收成一条「先算好、再整体替换」之后，这个顺序在**一个地方**被固定下来，
/// 也能被单元测试直接钉住（见 test/paged_split_panes_test.dart）。
///
/// [next] 的格数必须与 [target] 相同 —— 不满足时保持原表不动（宁可这一帧
/// 不换页，也不要一张长度不对的表把整块舞台打成灰屏）。
void pagedReplacePanes(List<int> target, List<int> next) {
  if (next.length != target.length) {
    assert(false, 'pagedReplacePanes: 格数必须一致（${target.length} vs ${next.length}）');
    return;
  }
  target
    ..clear()
    ..addAll(next);
}

/// 阅读位置状态表的槽位数：格(2) × 栏(2)。
///
/// 为什么是 4 不是 2：格内再拆两栏后，「一个滚动视图」有 4 个，每个都要
/// 自己的页号/倍率（RULES 2.1：一个滚动视图 = 一份阅读状态）。表长恒定，
/// 任何写页号的函数都不许改它 —— 与 [kPagedPaneSlots] 同一条纪律。
const int kReaderViewSlots = 4;

/// 「格 × 栏」→ 状态表下标。pane=格（0/1），col=格内的栏（0/1）。
///
/// 槽位布局：0=(左格,栏0) 1=(左格,栏1) 2=(右格,栏0) 3=(右格,栏1)。
/// 未开格内拆分时栏恒为 0，于是槽 0/2 的语义与旧的两格表完全一致 ——
/// 扩表对现状是**零行为变化**。
int readerViewSlotIndexOf(int pane, int col) =>
    pane.clamp(0, 1) * 2 + col.clamp(0, 1);

/// 一格阅读位置的摘要：页号 · 倍率 · 跳页令牌。任何一项变了，摘要必变。
String readerPaneStamp({
  required int page,
  required double zoom,
  required int jumpToken,
}) => '$page|$zoom|$jumpToken';