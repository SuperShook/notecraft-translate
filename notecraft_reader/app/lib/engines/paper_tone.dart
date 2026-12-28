// Notecraft · 纸与墨：深浅两套阅读底色，以及两种「深色化」算法
//
// 这一份是 **PDF 与 EPUB 在深色下看起来完全一样** 的唯一依据：两种格式的阅读
// 表面都按 [kReadingPaperDark] / [kReadingInkDark] 出纸和字，没有第二套色值，
// 也就不存在「PDF 那边调了、EPUB 忘了调」的可能。
//
// 深色纸刻意不是纯黑：纯黑把纸的质感全抹掉，白字压在上面边缘会发毛，看久了
// 比白底还累。用 #241F17 这种带一点暖调的深灰，和浅色的温白 #F5F0E8 是一对
// —— 而且它是**算出来**的（浅纸过一遍深色变换），所以 PDF 与 EPUB 共用同一个
// 数，不是「两边各调一套去对齐」。

import 'dart:ui' as ui;

/// 浅色主题的纸 —— 温白，不是纯白。
const ui.Color kReadingPaperLight = ui.Color(0xFFF5F0E8);

/// 浅色主题的墨。
const ui.Color kReadingInkLight = ui.Color(0xFF1C1917);

/// 深色主题的纸 —— 高级深灰，不是纯黑。
///
/// **这个值是算出来的，不是挑出来的**：[kReadingPaperLight] 喂进
/// [darkRasterMatrix] 得到的就是它。所以 PDF 那页位图翻过来之后，纸色与 EPUB
/// 排版用的纸色**逐位相同** —— 两种格式的深色不可能对不上，因为它们是同一个数。
/// 纸边缘那点暖调（比中性灰略偏红黄）也是这么继承过来的，正是它让深色页看起来
/// 像「暖纸的夜版」而不是一块屏幕灰。
///
/// 改 [kReadingPaperLight] 就必须重新推这个值，`paper_tone_test.dart` 里有一条
/// 断言盯着这件事（它会在你忘记重推时直接失败）。
const ui.Color kReadingPaperDark = ui.Color(0xFF241F17);

/// 深色主题的墨。同样是算出来的：纯黑喂进 [darkRasterMatrix] 的结果。
///
/// 它落在中性浅灰上（不是 #E4E1DB 这种带暖调的灰）—— 因为 PDF 的字本来就是
/// 纯黑，没有色度可保；要是这里挑一个暖灰，PDF 的黑字与 EPUB 的字就又差一点。
const ui.Color kReadingInkDark = ui.Color(0xFFE1E1E1);

/// 深色主题下图片往纸色方向拉的比例。0 = 不压暗，1 = 完全塌成纸色。
const double kDarkImageDim = 0.30;

/// Rec.709 亮度，值域 0–255。
double _luma255(ui.Color c) {
  final v = c.toARGB32();
  return 0.2126 * ((v >> 16) & 0xFF) + 0.7152 * ((v >> 8) & 0xFF) + 0.0722 * (v & 0xFF);
}

double _red255(ui.Color c) => ((c.toARGB32() >> 16) & 0xFF).toDouble();
double _green255(ui.Color c) => ((c.toARGB32() >> 8) & 0xFF).toDouble();
double _blue255(ui.Color c) => (c.toARGB32() & 0xFF).toDouble();

/// 第 [channel] 个通道（0=R、1=G、2=B）的 0–255 值。
double _channel255(ui.Color c, int channel) => switch (channel) {
  0 => _red255(c),
  1 => _green255(c),
  _ => _blue255(c),
};

/// 把「浅纸深字」的一整页光栅（PDF）映射成深色纸上的样子，**保留色相**。
///
/// 为什么不是 `1 - x`：那条式子把白→纯黑、黑→纯白，中间的灰还被整体压暗，
/// 而且把每个颜色送到它的补色上 —— 红色小标题会变青色、浅蓝表格底纹会变橙色，
/// 一整页看起来像底片，不像夜读。
///
/// 这里只翻**亮度**、原样搬运**色度**：
/// ```
/// out_c = in_c + (L_out - L_in) + k_c * (L_in - sI)
/// L_in  = 0.2126R + 0.7152G + 0.0722B          （Rec.709）
/// L_out = a + b * L_in                          （把纸/墨两点线性对上）
/// k_c   = (tint_t[c] - tint_s[c]) / (sP - sI)   （纸色回正，见下）
/// tint_x[c] = x 的 c 通道 - luma(x)
/// ```
/// 于是饱和红只是变成浅橙红（色相没动），浅蓝底纹变成深蓝底纹，纸上的灰阶
/// 照旧分得开。整条式子对输入是**线性**的，所以能直接写成 [ui.ColorFilter.matrix]
/// —— 不需要着色器，代价为零。
///
/// 第三项是**纸色回正**，缺了它纸色只在一种源底下对得上：前两项给每个通道加
/// 同一个常数 `(L_out - L_in)`，中性输入加常数还是中性 —— 纯白的源过完只会落到
/// #1F1F1F 这种中性灰，拿不到 [kReadingPaperDark] 的暖调。这一项把「源纸偏多少、
/// 目标纸偏多少」的**差**按亮度摊回去：源纸本来就没有色偏（纯白）时摊满整个
/// 目标色偏；源纸的色偏已经和目标纸一样（[kReadingPaperLight] 与
/// [kReadingPaperDark] 正是同一个色偏，深色只是整体压暗）时系数为 0，退化成原来
/// 的两项，两种源都**精确**落到 [targetPaper] 上。
///
/// [sourcePaper] / [sourceInk] 是光栅里「纸」和「字」本来是什么颜色，[targetPaper] /
/// [targetInk] 是想要的结果。注意 PDF 的两种渲染路径源纸不同：pdfrx 永远把页面
/// 画在纯白上（`pdf_viewer.dart` 写死 `backgroundColor: 0xffffffff`），而自绘光栅
/// 用的是 [kReadingPaperLight] —— 调用方必须把真实的那一个传进来，否则纸色会偏。
/// 墨色不受影响：黑的 `L_in == sI`，第三项恰好消失，所以 [kReadingInkDark] 保持中性。
List<double> darkRasterMatrix({
  ui.Color sourcePaper = kReadingPaperLight,
  ui.Color sourceInk = const ui.Color(0xFF000000),
  ui.Color targetPaper = kReadingPaperDark,
  ui.Color targetInk = kReadingInkDark,
}) {
  final sP = _luma255(sourcePaper);
  final sI = _luma255(sourceInk);
  final tP = _luma255(targetPaper);
  final tI = _luma255(targetInk);
  final span = (sI - sP).abs() < 1e-6 ? 1.0 : (sI - sP);
  final b = (tI - tP) / span;
  final a = tP - b * sP;

  // 纸色回正的三个通道系数。分母是纸墨**亮度差**（正值：纸比字亮），不是
  // [span]（负值）—— 第三项要满足「纸色本身恰好落回 targetPaper」，符号错开
  // 就会翻成反向的色偏（暖纸被推成冷灰）。
  final paperSpan = (sP - sI).abs() < 1e-6 ? 1.0 : (sP - sI);
  final k = <double>[
    for (var c = 0; c < 3; c++)
      ((_channel255(targetPaper, c) - tP) - (_channel255(sourcePaper, c) - sP)) / paperSpan,
  ];

  const w = <double>[0.2126, 0.7152, 0.0722];
  final m = <double>[];
  for (var c = 0; c < 3; c++) {
    for (var i = 0; i < 3; i++) {
      m.add((i == c ? 1.0 : 0.0) + (b - 1.0) * w[i] + k[c] * w[i]);
    }
    m.add(0); // alpha 不参与
    m.add(a - k[c] * sI); // 常数项
  }
  m.addAll(<double>[0, 0, 0, 1, 0]);
  return m;
}

/// 深色主题下图片（EPUB 的插图、行内图片字）的处理：**不反相，只压暗**。
///
/// 照片反相就成了底片；深色主题要的是「图印在深色纸上」，不是「一块发光的
/// 屏幕」。所以每个通道按 `out = (1-s)·in + s·纸色` 走一遍：亮部被拉下来，
/// 暗部略微继续往下走，色相原样保留。alpha 不动，透明插图的边缘不会出来一圈
/// 硬边。
List<double> darkImageMatrix({
  ui.Color paper = kReadingPaperDark,
  double strength = kDarkImageDim,
}) {
  final k = 1.0 - strength;
  return <double>[
    k, 0, 0, 0, _red255(paper) * strength,
    0, k, 0, 0, _green255(paper) * strength,
    0, 0, k, 0, _blue255(paper) * strength,
    0, 0, 0, 1, 0,
  ];
}

/// 这张纸算不算「深色纸」。用亮度判，不比较具体色值 —— 以后换色也不用改。
///
/// 注意判的是 [ui.Color.computeLuminance]（sRGB 相对亮度，0–1），不是上面的
/// [_luma255]；两者单调同向，阈值只需落在两套纸色之间，这里取 0.35。
bool paperIsDark(ui.Color paper) => paper.computeLuminance() < 0.35;
