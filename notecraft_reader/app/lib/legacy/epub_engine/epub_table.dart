// Notecraft · EPUB 表格的纯计算：对齐判据、列宽分配、度量用的常量
//
// 为什么单独一个文件：这一层不碰 DOM、不碰画布，只做算术与判据。表格排版最
// 容易错的地方是「列宽总和超过内容宽」—— 它在屏幕上表现为右边少半列，而画布
// 的 ClipRRect 会把多出来的部分悄悄裁掉，看截图和看排版结果都发现不了。
// 算术单独放在这里，就能被单测直接钉住。

/// 单元格的横向对齐。
enum TableAlign { left, center, right }

/// 一个单元格的对齐判据，优先级：HTML `align` 属性 → CSS `text-align` → class 名。
///
/// 为什么最后还要看 class 名：本书的财务表整张表靠 `class="right"` 决定数字列
/// 对齐，而 class 驱动的版式样式**不进 CSS 白名单**（白名单只收语义，见
/// epub_css.dart），于是「数字列右对齐」这条只能由引擎按名字猜。这是刻意的
/// 宽容：猜错的代价是某一列的对齐方式和作者不同，猜不到的代价是整张 8 列财务表
/// 行列错位、根本读不下去。
///
/// 但「名字里含 right」这种最省事的写法会误伤 `copyright` / `playwright`，
/// 所以按 `-` `_` 空白切成词再**整词**比较：`align-right` / `text-center` 认，
/// `copyright` 不认。
TableAlign? tableAlignOf({
  String? alignAttr,
  String? cssAlign,
  Iterable<String> classes = const <String>[],
}) {
  final own = _alignOfName(alignAttr) ?? _alignOfName(cssAlign);
  if (own != null) return own;
  for (final c in classes) {
    final words = c.toLowerCase().split(RegExp(r'[-_\s]+'));
    if (words.contains('right')) return TableAlign.right;
    if (words.contains('center') || words.contains('centre')) return TableAlign.center;
  }
  return null;
}

TableAlign? _alignOfName(String? raw) {
  final v = raw?.trim().toLowerCase();
  if (v == null || v.isEmpty) return null;
  // justify 在格子里按左对齐处理：格宽只有两三列字，两端对齐会把词距拉散。
  return switch (v) {
    'right' => TableAlign.right,
    'center' || 'centre' => TableAlign.center,
    'left' || 'justify' => TableAlign.left,
    _ => null,
  };
}

/// 列宽分配。
///
/// 输入是每列的**自然宽度**（该列最长单元格在单元格字号下不换行时的宽度，
/// 已含左右内边距）、内容宽 [total]、最小列宽 [minW]、最大列宽 [maxW]；
/// 输出与 [natural] 等长的列宽表，**保证 Σ ≤ total，且每列 ≥ min(minW, total/n)**。
///
/// 三条规则，各为一件真实的事：
/// 1. 先 clamp 到 [minW, maxW] —— 短列（"%"、"NA"）不该只有半个字宽，长列
///    不该独占整页（否则财务表里那一列长注释会把 8 列挤成 1 列）。
/// 2. 有余量就按「剩余可增长空间」的占比分配 —— 按自然宽度占比分会把余量再
///    堆给长列，短列永远是短列，看起来像没分过。
/// 3. 超宽就只压「高出最小值的那部分」—— 最小值是硬地板：把每列都等比缩小，
///    窄列会先被压到比一个字还窄，那一列的字就开始纵向叠起来。
///
/// 为什么最小值也要能退：10 列 × 2.5em 在窄页上本来就装不下，硬守最小值总和
/// 就会超宽，超出的部分正是被画布裁掉的那半列。守不住时改成平分 —— 每列都窄，
/// 但每一列都还在纸上。
List<double> allocateTableColumnWidths({
  required List<double> natural,
  required double total,
  required double minW,
  required double maxW,
  // 每列各自的硬地板（null = 全体用 minW）。
  //
  // 用来装下「该列最长不可断词」：英文表里 Non-performing 装不下就会被从
  // 中间撕开（用户截图 2026-11-08）。调用方只在「各列地板总和 <= total」时
  // 才传它 —— 装不下时整体退回统一 minW，宁可挤也不横向溢出纸张。
  List<double>? colMin,
}) {
  final n = natural.length;
  if (n == 0 || total <= 0) return const <double>[];
  if (colMin != null && colMin.length != n) colMin = null;
  var lo = minW;
  if (!lo.isFinite || lo * n > total) lo = total / n;
  if (lo < 0) lo = 0;
  final cap = maxW.isFinite && maxW > lo ? maxW : lo;
  // 逐列地板（含总和校验：真装不下就整排退让，绝不让总宽超出去）
  final List<double> loOf = <double>[
    for (var i = 0; i < n; i++)
      (colMin != null && colMin[i] > lo && colMin[i] <= cap) ? colMin[i] : lo,
  ];
  if (loOf.fold<double>(0, (double a, double b) => a + b) > total) {
    for (var i = 0; i < n; i++) {
      loOf[i] = lo;
    }
  }

  // 逐列 clamp 到 [loOf[i], cap]：地板是「装得下最长词」，不是统一 2.5em。
  final base = <double>[
    for (var i = 0; i < n; i++)
      (natural[i].isFinite ? natural[i] : cap).clamp(loOf[i], cap).toDouble(),
  ];
  final sum = base.fold<double>(0, (a, b) => a + b);
  if (sum <= 0) return List<double>.filled(n, total / n);

  if (sum < total) {
    final room = <double>[for (var i = 0; i < n; i++) cap - base[i]];
    final roomSum = room.fold<double>(0, (a, b) => a + b);
    final extra = total - sum;
    // 余量比全部增长空间还多：全体到顶（表格因此比正文区窄，居中排）。
    if (roomSum <= extra) return List<double>.filled(n, cap);
    final k = extra / roomSum;
    return <double>[for (var i = 0; i < n; i++) base[i] + room[i] * k];
  }
  if (sum > total) {
    // 超宽：只压「高出各自地板的那部分」—— 地板是硬要求（装下最长词），
    // 压到地板以下单词就会被撕开。
    final slack = <double>[for (var i = 0; i < n; i++) base[i] - loOf[i]];
    final slackSum = slack.fold<double>(0, (a, b) => a + b);
    final double loSum = loOf.fold<double>(0, (double a, double b) => a + b);
    final avail = total - loSum;
    if (slackSum <= 0 || avail <= 0) return List<double>.of(loOf);
    final k = avail / slackSum;
    return <double>[for (var i = 0; i < n; i++) loOf[i] + slack[i] * k];
  }
  return List<double>.of(base);
}

/// 单元格字号。
///
/// 依据：最小列宽是 [kTableCellMinEm] 个 em，一列至少要装下「最小列宽 + 左右
/// 内边距」，所以列数越多，字号必须越小。这是唯一诚实的做法 —— 另一条路是把
/// 列宽压到装不下字，再靠省略号截断，那等于毁掉内容。
///
/// 上限是正文字号（表格文字不该比正文大）；下限 [kTableCellMinScale]。10 列、
/// 内容宽 336pt 时算出来约 0.58，正好落在下限之上 —— 也就是说 10 列以内靠
/// **字号**配合，列宽本身仍由 [allocateTableColumnWidths] 决定，不存在
/// 「把字号缩到能塞下就当解决了列宽」。
double tableCellFontSize({
  required int columns,
  required double bodySize,
  required double contentW,
  required double pad,
}) {
  if (columns <= 0 || bodySize <= 0 || contentW <= 0) return bodySize;
  final fit = (contentW / columns - 2 * pad) / (kTableCellMinEm * bodySize);
  if (!fit.isFinite) return bodySize;
  return bodySize * fit.clamp(kTableCellMinScale, 1.0).toDouble();
}

/// 单元格上下/左右内边距 = 正文字号 × 这个比例（17.5pt 正文下约 4.0pt）。
///
/// 为什么不给单元格用「行内 padding 百分比」：那要等列宽定了才有意义，而列宽
/// 又是按「最小列宽 + 内边距」算出来的，两者互相依赖。固定成正文的一个比例，
/// 换字号时内边距跟着缩放，表格不会因为读者调大字号而挤成一团。
const double kTableCellPadRatio = 0.23;

/// 一列的最小宽度（单位 em，按单元格字号算）。2.5 个字：金融表里的 "NA"、
/// "12"、"%" 这类短值要能站住，同时不至于把窄列排成纵向的一串单字。
const double kTableCellMinEm = 2.5;

/// 一列的最大宽度 = 内容宽 × 这个比例。没有它，一列长文字（整句表头或长注释）
/// 会吃掉全部内容宽，其余 7 列被压到最小值 —— 表格该是「列宽大致均衡」，
/// 不是「一列独大、七列塞字」。
const double kTableCellMaxFraction = 0.40;

/// 单元格字号下限（相对正文字号）。再小就没人看得清了；真装不下时宁可让列宽
/// 分配退到平分，也不继续缩字。
const double kTableCellMinScale = 0.55;

/// 单元格行高倍数。正文的 1.72 行距放进格子会把 8 行表撑成一整页；1.45 在一行
/// 格里仍留得下汉字的上伸下伸，上下两行也不会贴住。
const double kTableCellLineHeight = 1.45;

/// 表格线的粗细（point）。0.6 是印刷里「细线」的量级：1pt 太抢眼（表格会盖过
/// 正文），0.5 以下在 150% 缩放下会掉像素变成虚线。
const double kTableRuleWidth = 0.6;

/// 真网格的列数上限。超过就退回「一行一段」。
///
/// 从 10 提到 16（用户 2026-11-08：Red Dream 第 355 页 Table 3.2 是 11 列，
/// 被降级成「100 mm · 2010 · 2011 …」那种一行一段，比挤着排更读不下去）。
///
/// 为什么敢提：列宽分配现在有**逐列地板**（装得下该列最长词，见
/// allocateTableColumnWidths 的 colMin），字号也有 kTableCellMinScale 兜底，
/// 所以 11–16 列排出来是「小字但成网格」，而不是「竖着的一串碎字」——
/// 后者正是当初把上限压到 10 的理由，现在那个理由被地板解决了。
///
/// 再往上（>16）仍降级：336pt 里 17 列每列不到 20pt，连 "NA" 都放不下。
const int kTableGridMaxColumns = 16;

/// Resolved CSS `border-spacing` for the engine's separate-spacing extension.
///
/// Only an explicit, valid, non-negative, non-zero declaration under the
/// separated-borders model activates spacing. `border-collapse: collapse`
/// ignores it. Percentages, negative values, unknown units and malformed lists
/// disable the whole declaration (fallback to historical zero spacing).
///
/// Length units: `px` -> pt at 0.75, `pt` -> pt, `em`/`rem` -> [fontSize].
/// The engine does not retain a computed table font-size in [TableData], so
/// callers pass the body/default font size for both `em` and `rem`; this is
/// documented as a boundary approximation, not CSS computed-value fidelity.
class TableBorderSpacing {
  const TableBorderSpacing({
    this.horizontal = 0,
    this.vertical = 0,
    this.explicit = false,
  });

  static const TableBorderSpacing zero = TableBorderSpacing();

  final double horizontal;
  final double vertical;

  /// True only for a valid explicit non-zero declaration under separate model.
  final bool explicit;

  bool get isActive => explicit && (horizontal > 0 || vertical > 0);
}

double? _tableSpacingToken(String token, double fontSize) {
  final RegExpMatch? m = RegExp(
    r'^(-?(?:\d+(?:\.\d+)?|\.\d+))(px|pt|em|rem)?$',
  ).firstMatch(token);
  if (m == null) return null;
  final double? n = double.tryParse(m.group(1)!);
  if (n == null || !n.isFinite || n < 0) return null;
  final String unit = m.group(2) ?? '';
  if (unit.isEmpty) return n == 0 ? 0 : null;
  switch (unit) {
    case 'px':
      return n * 0.75;
    case 'pt':
      return n;
    case 'em':
    case 'rem':
      if (fontSize <= 0 || !fontSize.isFinite) return null;
      return n * fontSize;
    default:
      return null;
  }
}

/// Parse [raw] `border-spacing` (one value = horizontal+vertical; two values =
/// horizontal then vertical). Returns [TableBorderSpacing.zero] unless the
/// declaration is valid and [borderCollapse] is not `collapse`.
TableBorderSpacing resolveTableBorderSpacing({
  required String? raw,
  required String? borderCollapse,
  required double fontSize,
}) {
  if (raw == null) return TableBorderSpacing.zero;
  if ((borderCollapse ?? '').trim().toLowerCase() == 'collapse') {
    return TableBorderSpacing.zero;
  }
  final List<String> parts = raw.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.length > 2 || parts[0].isEmpty) {
    return TableBorderSpacing.zero;
  }
  final double? h = _tableSpacingToken(parts[0], fontSize);
  final double? v = parts.length == 1
      ? h
      : _tableSpacingToken(parts[1], fontSize);
  if (h == null || v == null || h <= 0 && v <= 0) {
    return TableBorderSpacing.zero;
  }
  return TableBorderSpacing(horizontal: h, vertical: v, explicit: true);
}
