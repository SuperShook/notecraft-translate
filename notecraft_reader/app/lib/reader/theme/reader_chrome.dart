// 阅读器外壳的色板与主题（深浅两套）。
//
// 为什么单独成文件：这是**纯数据 + 纯派生**，不碰任何状态。宿主 25k 行里
// 混着它，改一个颜色要在一堆渲染逻辑里翻；而且 `Chrome` 是「一处定义、处处
// 一致」的那一处（纸墨、弹出层、选区高亮全从它派生），值得单独看得见。
//
// 纸与墨**不在这里定义** —— 它们来自 `legacy/epub_engine/paper_tone.dart` 的
// `kReadingPaper*` / `kReadingInk*`，与排版层同一组常量。纸色只允许有一个出处。
library;

import 'package:flutter/material.dart';

import '../../demo/tokens.dart' show NoteTokens, NFonts;
import '../../engines/paper_tone.dart'
    show kReadingPaperDark, kReadingPaperLight, kReadingInkDark, kReadingInkLight;
import '../hybrid/reader_bridge.dart' show ReaderStyle;
import '../paged/paged_text_selection.dart' show kPagedSelectionPreviewColor;
/// 深浅两套色。纸与墨取自 paper_tone.dart 的常量 —— 与 PDF 侧是**同一对**，
/// 所以两种格式的深色纸不可能对不上。
class Chrome {
  const Chrome(this.dark);

  final bool dark;

  /// 阅读区舞台的底色（纸**之外**那一片：页间缝、纸上下留白）。
  ///
  /// 深色下必须跟着暗，否则翻页时那一条缝会闪出浅色 —— 用户报的「暗色模式下
  /// 翻单页、双页会闪过一条条白色横条」。取 [canvas] 而不是 [panel]：舞台是
  /// 「桌面」，纸浮在它上面，与面板不是同一层。
  Color get paperBackdrop => canvas;

  /// 阅读区舞台的底色（纸之外那一片）。
  ///
  /// 暗色下**不要死黑**：纯黑（#000）在屏幕上是一块吸光的洞，纸浮在上面像贴纸，
  /// 而且和深色纸（#241F17）之间没有层次。用户的要求是「高级灰黑色」—— 这里取
  /// 带一点暖调的深灰 #1A1714：比纸暗一档（纸浮得起来），又不至于黑到发死。
  Color get canvas =>
      dark ? const Color(0xFF1A1714) : const Color(0xFFF3EFE7);
  Color get panel => dark ? const Color(0xFF1E1A16) : const Color(0xFFFFFDF8);
  Color get panel2 => dark ? const Color(0xFF26211C) : const Color(0xFFF6F2EA);
  Color get ink => dark ? const Color(0xFFF5F0E8) : const Color(0xFF1C1917);
  Color get muted => dark ? const Color(0xFFA8A096) : const Color(0xFF78716C);
  Color get line => dark ? const Color(0xFF332C25) : const Color(0xFFE4DFD3);
  Color get accent => const Color(0xFFF59E0B);
  /// 第二强调色（用户点名 2026-11-02）：双书时**右窗格**那本书的树根
  /// 用蓝、左窗格用橙 —— 两格同时在读，两个标记要分得开。
  Color get accent2 =>
      dark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);

  /// 纸与墨**直接来自 [kReadingPaper*] / [kReadingInk*]** —— 与 [LayoutColors]
  /// 用的是同一组常量。这里不再抄一遍字面量：纸色只允许有一个出处，否则
  /// 「排版说 #241F17、外壳说 #26211C」这种事迟早发生。
  Color get paper => dark ? kReadingPaperDark : kReadingPaperLight;
  Color get paperInk => dark ? kReadingInkDark : kReadingInkLight;

  /// ── 弹出层（右键菜单 / 子菜单）用的一套色 ─────────────────────────────
  ///
  /// **为什么单独列一组**：这些不是「面板」色的简单复用 —— 弹出层浮在纸和
  /// 侧栏之上，需要比 panel 更亮一档（暗色）或更白一点（浅色），否则边界糊在
  /// 一起。以前直接拿 Material 默认色，于是暗色下弹出一张白纸黑字的菜单。
  Color get popupBg => dark ? const Color(0xFF2A241E) : const Color(0xFFFFFDF8);
  Color get popupFg => dark ? const Color(0xFFEDE7DD) : const Color(0xFF1C1917);
  Color get popupHint => dark ? const Color(0xFF8F877C) : const Color(0xFF6B655C);
  Color get popupHover => dark ? const Color(0xFF3A322A) : const Color(0xFFF1EBE1);
  Color get popupLine => dark ? const Color(0xFF3D352C) : const Color(0xFFE4DFD3);

  /// **弹出层的完整主题**。
  ///
  /// 所有浮在外面的东西（右键菜单、子菜单、SnackBar、Dialog）都套一个
  /// [Theme] 用这个 —— 一处定义、处处一致。
  ///
  /// 以后把阅读器嵌进软件本体时，只要让 [Chrome] 的构造参数来自系统主题，
  /// 这一整套（含菜单）就跟着系统走，不必逐个组件改色。这也是用户要的
  /// 「统一化，随系统主题而统一更改」。
  ThemeData get popupTheme => ThemeData(
        useMaterial3: true,
        brightness: dark ? Brightness.dark : Brightness.light,
        // **必须带上 NoteTokens**：凡是套了这层主题的子树都可能建 BookPageCanvas
        // 之类的画布组件，它们读 `Theme.of(this).extension<NoteTokens>()!`
        // （tokens.dart:309），缺了就是空断言崩。早先漏了这一条，整屏直接崩。
        extensions: <ThemeExtension<dynamic>>[NoteTokens.light],
        colorScheme: ColorScheme(
          brightness: dark ? Brightness.dark : Brightness.light,
          primary: accent,
          onPrimary: const Color(0xFF1C1917),
          secondary: accent,
          onSecondary: const Color(0xFF1C1917),
          error: const Color(0xFFDC2626),
          onError: const Color(0xFFFFFFFF),
          surface: popupBg,
          onSurface: popupFg,
          onSurfaceVariant: popupHint,
          outline: popupLine,
        ),
        canvasColor: popupBg,
        dividerColor: popupLine,
        highlightColor: popupHover,
        splashColor: popupHover.withValues(alpha: 0.5),
        // 字体族与字重**统一在这里定**（见 [NFonts]）：亮/暗两套主题用同一个
        // 字体、同一个基础字重，菜单里就不会出现粗细混排。
        textTheme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          fontFamily: NFonts.ui,
          fontFamilyFallback: NFonts.uiFallback,
        ).textTheme.apply(
              bodyColor: popupFg,
              displayColor: popupFg,
              fontFamily: NFonts.ui,
              fontFamilyFallback: NFonts.uiFallback,
            ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: popupBg,
          contentTextStyle: TextStyle(color: popupFg, fontSize: 13),
        ),
        // **PDF 选区高亮就是它读的那个字段。**
        //
        // pdfrx 画选区用的是 `Theme.of(context).textSelectionTheme.selectionColor`
        // （pdf_viewer.dart:1928），Flutter 标准主题项 —— 所以「把我们的高亮色
        // 接给它」不需要任何自定义接口，改这一行就够。
        textSelectionTheme: TextSelectionThemeData(
          selectionColor: kPagedSelectionPreviewColor,
          selectionHandleColor: accent,
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: popupBg,
          surfaceTintColor: Colors.transparent,
          textStyle: TextStyle(
            color: popupFg,
            fontSize: 13,
            fontWeight: NFonts.uiWeight,
            fontFamily: NFonts.ui,
            fontFamilyFallback: NFonts.uiFallback,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );

  /// 下发给书页的样式。
  ReaderStyle get web => <String, Object?>{
        'paper': _hex(paper),
        'ink': _hex(paperInk),
        'muted': _hex(dark ? const Color(0xFF8A8278) : const Color(0xFF57534E)),
        'link': _hex(dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309)),
        'bg': _hex(canvas),
      };
}

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';


class NotePalette {
  const NotePalette._();

  /// 高亮（第一个图标）的默认色。
  ///
  /// 用可变静态而不是 const：设置面板要在运行时改它。
  /// **必须与浮窗色块行的第一个黄一致**（`highlightColorPresets[0]`）。
  /// 之前这里写 0xFFFFF3B0、色块行用 0xFFFDE68A，按钮画出来和色块不是同一个黄，
  /// 用户一眼就看出来了。两处只允许这一个来源。
  static Color defaultHighlightColor = const Color(0xFFFDE68A);

  /// 下划线 / 波浪线的默认色（描线，不是底色）。
  static Color defaultUnderlineColor = const Color(0xFFD9A400);
}

