import 'dart:io';

import 'package:flutter/material.dart';

import 'batch_page.dart';
import 'image_ocr_entry.dart';
import 'toc_page.dart';
import 'translate_page.dart';

void main() async {
  // flutter_onnxruntime 走 MethodChannel，必须先初始化 binding，
  // 否则 createSession 会抛 "Binding has not yet been initialized"。
  WidgetsFlutterBinding.ensureInitialized();
  // 无 GUI 的图片 OCR 入口（TOC_APP_AUTO=imageocr）：处理完直接退出。
  if (await maybeRunImageOcr()) return;
  runApp(const TocApp());
}

/// 应用外壳：只负责主题与首屏，界面在 toc_page.dart。
class TocApp extends StatelessWidget {
  const TocApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '目录书签',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: _home(),
    );
  }
}

/// 首屏。
///
/// TOC_APP_AUTO=batch 时直接进批量页：自动化取证要的是「窗口一开就开始跑，
/// 跑完自己退出」，而不是等人去点「批量处理…」。
Widget _home() {
  final String auto = (Platform.environment['TOC_APP_AUTO'] ?? '').trim();
  if (auto == 'batch') {
    return const BatchPage();
  }
  if (auto == 'translate') {
    return const TranslatePage();
  }
  return const TocPage();
}

/// 字体栈。
///
/// 为什么必须显式指定：Flutter 在 Windows 上默认用 `Segoe UI`，而**它没有中文字形**——
/// 中文只能逐字回退到系统字体（微软雅黑），于是同一行里英文/数字走 Segoe、中文走雅黑，
/// 字重与字宽都不一致，肉眼看就是「有的字粗有的字细」。
///
/// `Microsoft YaHei` 同时含拉丁与中日韩字形，Windows 自带，用它做首选即可整行统一。
/// 注：`Microsoft YaHei UI` 是同一个 TTC 里的另一个 face，Skia 会把它归一化到基础族名。
/// 后面的 fallback 只为跨平台兜底（macOS / Linux / Android），Windows 上不会用到。
const String kUiFontFamily = 'Microsoft YaHei';

const List<String> kUiFontFallback = <String>[
  'Microsoft YaHei UI', // 部分系统只暴露 UI 名
  'PingFang SC', // macOS
  'Noto Sans CJK SC', // Linux / Android
  'Source Han Sans SC',
  'sans-serif',
];

/// 等宽字体栈：Consolas 同样没有中文字形，日志里中文会退化成别的字体。
const String kMonoFontFamily = 'Consolas';

const List<String> kMonoFontFallback = <String>[
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'Noto Sans CJK SC',
  'monospace',
];

ThemeData buildTheme() {
  final ColorScheme scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF2F6BFF),
  );

  // 显式给每一档字重，避免 Material 默认 textTheme 里 w400/w500 混用造成
  // 「标题和正文粗细跳变」。层级只靠字号与颜色区分，字重固定成三档。
  final TextTheme text = const TextTheme(
    displaySmall: TextStyle(fontSize: 30, fontWeight: FontWeight.w600, height: 1.25),
    headlineMedium: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, height: 1.3),
    headlineSmall: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, height: 1.3),
    titleLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, height: 1.35),
    titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.35),
    titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.35),
    bodyLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w400, height: 1.5),
    bodyMedium: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, height: 1.5),
    bodySmall: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, height: 1.45),
    labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, height: 1.3),
    labelMedium: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, height: 1.3),
    labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, height: 1.3),
  ).apply(
    fontFamily: kUiFontFamily,
    fontFamilyFallback: kUiFontFallback,
    bodyColor: const Color(0xFF1B1F27),
    displayColor: const Color(0xFF1B1F27),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFFF5F6FA),
    fontFamily: kUiFontFamily,
    fontFamilyFallback: kUiFontFallback,
    textTheme: text,
    // 下面几处是 Material 组件自己带的字体声明，不覆盖会漏。
    primaryTextTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF1B1F27),
      elevation: 0,
      titleTextStyle: text.titleLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        textStyle: text.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        textStyle: text.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      ),
    ),
    dropdownMenuTheme: const DropdownMenuThemeData(
      textStyle: TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
    ),
    dividerTheme: const DividerThemeData(space: 1, thickness: 1),
  );
}
