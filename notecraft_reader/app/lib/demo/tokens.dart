// Notecraft · 设计令牌（暖纸色系 / Soft UI Evolution）
//
// 数值直接取自设计稿 design/home.html 与 design/screens3..10.html 里的 :root 变量，
// 也就是那 10 轮设计最终定下来的配色 —— v3 起从「紫色 + 纯白」整体改版成「暖纸 + 琥珀」，
// 之后 8 轮再没变过。这里是最终稿（v10），之前的紫色 token 已随第一版外壳一起归档到
// notecraft\_archive\v1-shell\ui.dart，不再被编译。
//
// 深色是我按同一套暖色调推导的（原稿只出了浅色），不是设计稿原文。
//
// 用法：
//   MaterialApp(theme: noteTheme(NoteTokens.light), darkTheme: noteTheme(NoteTokens.dark))
//   任意 widget 里用 context.tok.accent 取色。

import 'package:flutter/material.dart';

@immutable
class NoteTokens extends ThemeExtension<NoteTokens> {
  const NoteTokens({
    required this.bg,
    required this.chrome,
    required this.canvas,
    required this.panel,
    required this.panel2,
    required this.line,
    required this.line2,
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accent2,
    required this.accentSoft,
    required this.hover,
    required this.active,
    required this.paper,
    required this.paperText,
    required this.paperMuted,
    required this.paperFaint,
    required this.paperLine,
    required this.paperPanel,
    required this.ink,
    required this.hl,
    required this.violet,
    required this.violetSoft,
    required this.blue,
    required this.blueSoft,
    required this.teal,
    required this.tealSoft,
    required this.ok,
    required this.rose,
  });

  /// 页面底色 / 次级栏底色 / 阅读画布底 / 面板 / 面板次层
  final Color bg, chrome, canvas, panel, panel2;

  /// 分隔线 / 重分隔线
  final Color line, line2;

  /// 正文 / 次要文字 / 极弱提示
  final Color text, muted, faint;

  /// 主题色三件套（琥珀）
  final Color accent, accent2, accentSoft;

  /// 悬停 / 选中底色
  final Color hover, active;

  /// 纸张 / 墨色 / 高亮
  final Color paper, ink, hl;

  /// 纸上的颜色 —— 纸在两种主题下都是浅色的「白纸」，
  /// 所以纸上的文字不能借用 text/muted/faint（深色主题下它们是浅色，落在白纸上就看不见）。
  final Color paperText, paperMuted, paperFaint, paperLine, paperPanel;

  /// 标注色（第二套颜色系统：笔记颜色 ≠ 连接颜色）
  final Color violet, violetSoft, blue, blueSoft, teal, tealSoft, ok, rose;

  static const light = NoteTokens(
    bg: Color(0xFFFFFDF8),
    chrome: Color(0xFFF7F4EC),
    canvas: Color(0xFFEAE6DC),
    panel: Color(0xFFFBF9F3),
    panel2: Color(0xFFF2EFE6),
    line: Color(0xFFE7E2D6),
    line2: Color(0xFFD8D2C2),
    text: Color(0xFF0F172A),
    muted: Color(0xFF78716C),
    // 设计稿原本是 #A8A29E，但它在暖白底上只有 2.4:1 —— 那是「看不清」而不是
    // 「淡」。往深里走一档到 3.3:1，肉眼看几乎没差，但能读。
    faint: Color(0xFF928C85),
    accent: Color(0xFFD97706),
    accent2: Color(0xFF92400E),
    accentSoft: Color(0xFFFDF1DC),
    hover: Color(0xFFF0ECE1),
    active: Color(0xFFE8E3D6),
    paper: Color(0xFFFFFFFF),
    paperText: Color(0xFF1C1917),
    paperMuted: Color(0xFF78716C),
    paperFaint: Color(0xFFA8A29E),
    paperLine: Color(0xFFE7E2D6),
    paperPanel: Color(0xFFF2EFE6),
    ink: Color(0xFF1C1917),
    hl: Color(0xFFFDE68A),
    violet: Color(0xFF7C3AED),
    violetSoft: Color(0xFFF1EAFE),
    blue: Color(0xFF2563EB),
    blueSoft: Color(0xFFE7EFFD),
    teal: Color(0xFF0D9488),
    tealSoft: Color(0xFFE0F2F1),
    ok: Color(0xFF15803D),
    rose: Color(0xFFE11D48),
  );

  static const dark = NoteTokens(
    bg: Color(0xFF1A1714),
    chrome: Color(0xFF211D19),
    canvas: Color(0xFF100E0C),
    panel: Color(0xFF1E1A16),
    panel2: Color(0xFF26211C),
    line: Color(0xFF332C25),
    line2: Color(0xFF463D33),
    text: Color(0xFFF5F0E8),
    muted: Color(0xFFA8A096),
    // 比浅色的 faint 提了一点，深色下要够 3:1 才看得清
    faint: Color(0xFF8A8278),
    accent: Color(0xFFF59E0B),
    accent2: Color(0xFFFBBF24),
    accentSoft: Color(0xFF3A2A12),
    hover: Color(0xFF2A2420),
    active: Color(0xFF332C26),
    paper: Color(0xFFF5F0E8),
    // 深色主题下「纸」仍然是浅色的，纸上的字必须用深色，不能跟着主题走浅
    paperText: Color(0xFF1C1917),
    paperMuted: Color(0xFF57534E),
    paperFaint: Color(0xFF78716C),
    paperLine: Color(0xFFD8D2C2),
    paperPanel: Color(0xFFE8E3D8),
    ink: Color(0xFF1C1917),
    hl: Color(0xFFFDE68A),
    violet: Color(0xFFA78BFA),
    violetSoft: Color(0xFF2E2450),
    blue: Color(0xFF60A5FA),
    blueSoft: Color(0xFF1E2A45),
    teal: Color(0xFF2DD4BF),
    tealSoft: Color(0xFF123B36),
    ok: Color(0xFF22C55E),
    rose: Color(0xFFFB7185),
  );

  @override
  NoteTokens copyWith({
    Color? bg,
    Color? chrome,
    Color? canvas,
    Color? panel,
    Color? panel2,
    Color? line,
    Color? line2,
    Color? text,
    Color? muted,
    Color? faint,
    Color? accent,
    Color? accent2,
    Color? accentSoft,
    Color? hover,
    Color? active,
    Color? paper,
    Color? paperText,
    Color? paperMuted,
    Color? paperFaint,
    Color? paperLine,
    Color? paperPanel,
    Color? ink,
    Color? hl,
    Color? violet,
    Color? violetSoft,
    Color? blue,
    Color? blueSoft,
    Color? teal,
    Color? tealSoft,
    Color? ok,
    Color? rose,
  }) {
    return NoteTokens(
      bg: bg ?? this.bg,
      chrome: chrome ?? this.chrome,
      canvas: canvas ?? this.canvas,
      panel: panel ?? this.panel,
      panel2: panel2 ?? this.panel2,
      line: line ?? this.line,
      line2: line2 ?? this.line2,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      faint: faint ?? this.faint,
      accent: accent ?? this.accent,
      accent2: accent2 ?? this.accent2,
      accentSoft: accentSoft ?? this.accentSoft,
      hover: hover ?? this.hover,
      active: active ?? this.active,
      paper: paper ?? this.paper,
      paperText: paperText ?? this.paperText,
      paperMuted: paperMuted ?? this.paperMuted,
      paperFaint: paperFaint ?? this.paperFaint,
      paperLine: paperLine ?? this.paperLine,
      paperPanel: paperPanel ?? this.paperPanel,
      ink: ink ?? this.ink,
      hl: hl ?? this.hl,
      violet: violet ?? this.violet,
      violetSoft: violetSoft ?? this.violetSoft,
      blue: blue ?? this.blue,
      blueSoft: blueSoft ?? this.blueSoft,
      teal: teal ?? this.teal,
      tealSoft: tealSoft ?? this.tealSoft,
      ok: ok ?? this.ok,
      rose: rose ?? this.rose,
    );
  }

  @override
  NoteTokens lerp(ThemeExtension<NoteTokens>? other, double t) {
    if (other is! NoteTokens) return this;
    return NoteTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      chrome: Color.lerp(chrome, other.chrome, t)!,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      panel2: Color.lerp(panel2, other.panel2, t)!,
      line: Color.lerp(line, other.line, t)!,
      line2: Color.lerp(line2, other.line2, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      faint: Color.lerp(faint, other.faint, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accent2: Color.lerp(accent2, other.accent2, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      hover: Color.lerp(hover, other.hover, t)!,
      active: Color.lerp(active, other.active, t)!,
      paper: Color.lerp(paper, other.paper, t)!,
      paperText: Color.lerp(paperText, other.paperText, t)!,
      paperMuted: Color.lerp(paperMuted, other.paperMuted, t)!,
      paperFaint: Color.lerp(paperFaint, other.paperFaint, t)!,
      paperLine: Color.lerp(paperLine, other.paperLine, t)!,
      paperPanel: Color.lerp(paperPanel, other.paperPanel, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      hl: Color.lerp(hl, other.hl, t)!,
      violet: Color.lerp(violet, other.violet, t)!,
      violetSoft: Color.lerp(violetSoft, other.violetSoft, t)!,
      blue: Color.lerp(blue, other.blue, t)!,
      blueSoft: Color.lerp(blueSoft, other.blueSoft, t)!,
      teal: Color.lerp(teal, other.teal, t)!,
      tealSoft: Color.lerp(tealSoft, other.tealSoft, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
      rose: Color.lerp(rose, other.rose, t)!,
    );
  }
}

/// 设计稿里的三级阴影。
class NShadow {
  const NShadow._();

  static const sh1 = <BoxShadow>[
    BoxShadow(color: Color(0x0D1C1917), blurRadius: 2, offset: Offset(0, 1)),
  ];

  static const sh2 = <BoxShadow>[
    BoxShadow(color: Color(0x121C1917), blurRadius: 6, offset: Offset(0, 2)),
    BoxShadow(color: Color(0x0F1C1917), blurRadius: 28, offset: Offset(0, 12)),
  ];

  static const sh3 = <BoxShadow>[
    BoxShadow(color: Color(0x331C1917), blurRadius: 40, offset: Offset(0, 10)),
  ];
}

/// 4/8dp 节奏（设计稿 §间距：4 8 16 24 32 48）。
class NSpace {
  const NSpace._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

/// 圆角：设计稿里出现过的档位。
class NRadius {
  const NRadius._();

  static const BorderRadius r5 = BorderRadius.all(Radius.circular(5));
  static const BorderRadius r6 = BorderRadius.all(Radius.circular(6));
  static const BorderRadius r7 = BorderRadius.all(Radius.circular(7));
  static const BorderRadius r8 = BorderRadius.all(Radius.circular(8));
  static const BorderRadius r9 = BorderRadius.all(Radius.circular(9));
  static const BorderRadius r12 = BorderRadius.all(Radius.circular(12));
}

/// 动效：设计稿 §动效 = 200–300ms。
class NMotion {
  const NMotion._();

  static const Duration fast = Duration(milliseconds: 120);
  static const Duration base = Duration(milliseconds: 180);
  static const Duration slow = Duration(milliseconds: 260);
}

extension NoteTokensX on BuildContext {
  NoteTokens get tok => Theme.of(this).extension<NoteTokens>()!;
}

// ─────────────────────────────────────────────────────────────
// 自适应断点
//
// 目标是一套代码跑三端（Windows 桌面 / iPad / Android 手机），
// 所以布局不按「窗口宽度猜设备」，而是按**可用空间**分三档：
//
//   compact   < 720     单列；左栏收进抽屉，底部换底部导航
//   medium    720–1100  两栏；左栏收成图标轨（rail），始终可见
//   expanded  ≥ 1100    三栏全展开（设计稿画的就是这一档）
//
// 页面一律从 `Layout.of(constraints)` 取判断，不要写死宽度。
// ─────────────────────────────────────────────────────────────
enum SizeClass { compact, medium, expanded }

@immutable
class Layout {
  const Layout._({
    required this.sizeClass,
    required this.w,
    required this.h,
    required this.pad,
    required this.colsHint,
  });

  /// 由 LayoutBuilder 的约束推出当前档位。
  factory Layout.of(BoxConstraints c) {
    final w = c.maxWidth;
    final sc = w < 720
        ? SizeClass.compact
        : (w < 1100 ? SizeClass.medium : SizeClass.expanded);
    // 页面左右内边距：小屏收窄，省出来的给内容
    final pad = switch (sc) {
      SizeClass.compact => 12.0,
      SizeClass.medium => 16.0,
      SizeClass.expanded => 22.0,
    };
    // 书架网格列数：按「每格至少 116 宽」推，再夹到合理区间
    final colsHint = ((w - pad * 2) / 116).floor().clamp(2, 8);
    return Layout._(
      sizeClass: sc,
      w: w,
      h: c.maxHeight,
      pad: pad,
      colsHint: colsHint,
    );
  }

  /// 抽屉里的左栏：抽屉宽度固定 264，不受外层窗口约束影响，
  /// 这里给一个「按展开档渲染」的实例，让抽屉里的 SideNav 显示全文字。
  const Layout.full()
      : sizeClass = SizeClass.expanded,
        w = 264,
        h = 800,
        pad = 22,
        colsHint = 2;

  final SizeClass sizeClass;
  final double w, h, pad;
  final int colsHint;

  bool get isCompact => sizeClass == SizeClass.compact;
  bool get isMedium => sizeClass == SizeClass.medium;
  bool get isExpanded => sizeClass == SizeClass.expanded;

  /// 手机竖屏：底部导航比左栏更合用
  bool get useBottomNav => isCompact;

  /// 平板/桌面：常驻左栏（medium 收成图标轨）
  bool get showSideNav => !isCompact;

  /// 顶部搜索框：小屏放不下整条，退化成图标按钮
  bool get showSearchField => !isCompact;

  /// 书架列表视图的列可见性：越窄砍掉越多次要列
  bool get listShowPrimaryCols => true;
  bool get listShowSecondaryCols => !isCompact;
  bool get listShowTertiaryCols => isExpanded;

  /// 书脊卡片的宽高比 —— 小屏瘦一点，一屏能多放几本
  double get bookAspect => isCompact ? 0.64 : 0.58;
}

/// 正文字体族名（与 `pubspec.yaml` 的 `fonts:` 登记一致）。
///
/// 单独抽出来是因为正文排版不走主题：`epub_layout.dart` 里是自己建
/// `TextPainter` 的，`ThemeData.fontFamilyFallback` 管不到它。两处必须写同一个
/// 名字，写错的表现就是中文变成豆腐块，很难一眼看出来。
const String kReadingFontFamily = 'NotoSansSC';

/// ── 界面字体（外壳）设置接口 ────────────────────────────────────────────────
///
/// 用户原话：「把字的样式和框架上的字体统一，并且留个字体设置接口出来方便
/// 以后和软件主体进行联动和设置」。
///
/// 消费方（三处，都以这里为准，不许各写各的字面量）：
///   · [Chrome.popupTheme] —— 右键菜单 / 子菜单 / SnackBar / Dialog；
///   · 宿主 MaterialApp 的 theme；
///   · 正文排版（走 [kReadingFontFamily]，见 epub_layout）。
///
/// 与软件主体联动时，只要在启动前给这些变量赋值（或换成读系统设置的实现），
/// 整套界面的字体就跟着变 —— 不必逐个组件改。
/// **三套字体，各自独立可设。**
///
/// 用户原话：「把这个阅读器框架的整个字体统一做好接口，然后阅读器里的文字
/// 再设置一个接口，这样软件字体可以统一设置，阅读字体也可以设置。至于那个
/// 笔记栏的文字我觉得也需要单独设置一个接口，因为这样会有视觉上的区别」。
///
/// 为什么必须分三套而不是一套：
///   · **框架**（顶栏、菜单、状态行、页码）—— 要跟宿主软件整体走；
///   · **阅读正文** —— 用户读长文时会单独调（换了字体，行宽断页都变，
///     但那是他愿意承担的代价）；
///   · **笔记栏** —— 它是「我写的东西」，和「书里印的字」在视觉上要能区分，
///     否则一眼看过去分不清哪句是原文、哪句是自己的批注。
///
/// 三套默认都等于同一族，观感不会一开始就花；要区分时改各自的字段即可。
class NFonts {
  const NFonts._();

  // ── ① 框架（外壳）字体 ────────────────────────────────────────────────
  /// 顶栏 / 菜单 / 工具条 / 状态行 / 页码。
  static String ui = kReadingFontFamily;
  static List<String> uiFallback = kFontFallback;
  static const FontWeight uiWeight = FontWeight.w400;

  // ── ② 阅读正文字体 ────────────────────────────────────────────────────
  /// 书页里的正文（排版层读它，见 epub_layout / EpubBookSource）。
  ///
  /// **改它必须重排**：行宽、断页、页数全都跟着变，所以不能像换配色那样
  /// 只 recolors（见 _prepareEpubTheme 的注释）。
  static String reading = kReadingFontFamily;
  static List<String> readingFallback = kFontFallback;

  // ── ③ 笔记栏字体 ──────────────────────────────────────────────────────
  /// 笔记树 / 笔记正文。**故意与阅读正文分开**：它是用户自己写的东西，
  /// 与书里印的字在视觉上要有区别。
  static String notes = kReadingFontFamily;
  static List<String> notesFallback = kFontFallback;
  static const FontWeight notesWeight = FontWeight.w400;

  /// 三套一起改（「跟随系统统一设置」时用这一条）。
  static void adoptAll({
    required String family,
    List<String>? fallback,
  }) {
    ui = family;
    reading = family;
    notes = family;
    if (fallback != null) {
      uiFallback = fallback;
      readingFallback = fallback;
      notesFallback = fallback;
    }
  }
}

/// 字体回落链（多语言）。
///
/// 自带字体**永远排第一**：三端系统里的中文字体各不相同（雅黑 / 苹方 / 思源），
/// 谁先命中谁就决定行宽与断页位置，页码和进度会随设备漂移；自带一份并优先使用，
/// 三个平台才排得出同一版。
///
/// 后面全是「系统里可能装了的」名字：Flutter 挨个去问系统要，装了就命中、
/// 没装就跳过，**一个字节都不进安装包**。所以这里尽管铺开 —— 支持一门语言
/// 的成本是「多写一行名字」，不是「多塞一个 17MB 的字体文件」。真正要克制的是
/// 上一条（自带字体），那条才是体积。
///
/// 覆盖面按「主流语言够用」取舍：中日韩（含繁体）+ 拉丁/西里尔/希腊 +
/// 阿拉伯 + 泰文 + 天城文（印地语）。藏文、蒙古文、彝文之类没列 —— 将来真需要，
/// 在这里加一行系统字体名即可，不用改别的代码。
const List<String> kFontFallback = <String>[
  kReadingFontFamily, // 自带：Noto Sans SC（简中 + 假名 + 中日共用标点）
  // — Windows —
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'Microsoft JhengHei UI',
  'Microsoft JhengHei', // 繁中
  'Yu Gothic UI',
  'Meiryo', // 日文
  'Malgun Gothic', // 韩文
  'Segoe UI', // 拉丁 / 西里尔 / 希腊
  'Leelawadee UI', // 泰文
  'Nirmala UI', // 天城文等印度文字
  'Segoe UI Historic',
  'Tahoma',
  // — macOS / iOS —
  'PingFang SC',
  'PingFang TC',
  'Hiragino Sans',
  'Apple SD Gothic Neo',
  'Kohinoor Devanagari',
  'Thonburi',
  'Geeza Pro', // 阿拉伯
  'Helvetica Neue',
  // — Android / Linux（Web 上也最常命中这一批）—
  'Noto Sans CJK SC',
  'Noto Sans CJK TC',
  'Noto Sans CJK JP',
  'Noto Sans CJK KR',
  'Noto Sans',
  'Droid Sans Fallback',
  'Roboto',
  'DejaVu Sans',
  'sans-serif',
];

/// 可变字体（VF）的字重。
///
/// **为什么必须显式给**：`assets/fonts/NotoSansSC-VF.ttf` 的可变轴 `wght` 是
/// `min=100 / default=100 / max=900` —— 也就是说这份字体的**默认实例是 Thin(100)**。
/// 而 Flutter 只按 `fontWeight` 挑字面、**不会去动可变轴**：不写 `fontVariations`
/// 的话，无论你写 `FontWeight.w400` 还是 `w700`，Skia 都拿默认实例出图，
/// 整个应用（界面 + 正文）都用最细的那一档渲染。
///
/// 修法就是「按想要的字重把轴值说出来」。这里集中放两个常量，
/// 因为正文排版（`epub_layout.dart`）和界面主题（下面的 `noteTheme`）是两条
/// 独立的链路，两边都要给。
const FontVariation kFontW400 = FontVariation('wght', 400);
const FontVariation kFontW700 = FontVariation('wght', 700);

/// 正文字重（不给粗体的那些）。
const List<FontVariation> kFontVariations = <FontVariation>[kFontW400];

/// 粗体字重。
const List<FontVariation> kFontVariationsBold = <FontVariation>[kFontW700];

/// 由令牌生成 MaterialApp 用的 ThemeData。
ThemeData noteTheme(NoteTokens t, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: t.bg,
    canvasColor: t.bg,
    extensions: <ThemeExtension<dynamic>>[t],
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: t.accent,
          brightness: brightness,
        ).copyWith(
          surface: t.bg,
          primary: t.accent,
          onPrimary: isDark ? const Color(0xFF1C1917) : Colors.white,
        ),
    // 界面字体也用自带的那一份，理由同 `kFontFallback` 的注释。
    // （原稿设计用的是 Inter，但 Inter 从来没打进包 —— 写在这里只会让字体族名
    // 指向一个不存在的字面。用户装了几百个字体也好、一个都没有也好，都应该
    // 先命中自带的那一份。）
    fontFamily: kReadingFontFamily,
    fontFamilyFallback: kFontFallback,
    dividerColor: t.line,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );

  // 可变字体的字重必须**在拿到完整的 textTheme 之后**再补。
  //
  // ThemeData 是在构造过程里把 fontFamily / fontFamilyFallback 注入到每一档
  // 样式上的，而注入进去的只有族名，没有可变轴；在构造参数里塞一个
  // `const TextTheme().apply(...)` 更没用 —— 那个 textTheme 的十五档全是 null，
  // apply 对 null 原样返回，等于什么都没做。所以先让 ThemeData 把字体链铺好，
  // 再逐档把 `wght` 轴写上去。
  return base.copyWith(textTheme: _variableWeight(base.textTheme));
}

/// 给整套 TextTheme 补上可变字体的字重轴（见 `kFontVariations` 的注释）。
///
/// 为什么整套都要补：具体控件里写 `TextStyle(fontSize: 13, color: x)` 时不会带
/// 字体族名，Flutter 会拿 `DefaultTextStyle`（来自主题的 bodyMedium）去 merge ——
/// 也就是说**大半个界面的字都是从这十五档里继承下来的**，漏一档那一档就是 Thin。
TextTheme _variableWeight(TextTheme t) {
  TextStyle? w(TextStyle? s) => s?.copyWith(fontVariations: kFontVariations);
  return TextTheme(
    displayLarge: w(t.displayLarge),
    displayMedium: w(t.displayMedium),
    displaySmall: w(t.displaySmall),
    headlineLarge: w(t.headlineLarge),
    headlineMedium: w(t.headlineMedium),
    headlineSmall: w(t.headlineSmall),
    titleLarge: w(t.titleLarge),
    titleMedium: w(t.titleMedium),
    titleSmall: w(t.titleSmall),
    bodyLarge: w(t.bodyLarge),
    bodyMedium: w(t.bodyMedium),
    bodySmall: w(t.bodySmall),
    labelLarge: w(t.labelLarge),
    labelMedium: w(t.labelMedium),
    labelSmall: w(t.labelSmall),
  );
}
