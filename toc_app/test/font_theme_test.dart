import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/main.dart';

/// 字体管理的回归测试。
///
/// 为什么要有它：Flutter 在 Windows 上默认用 `Segoe UI`，**没有中文字形**，
/// 中文只能逐字回退到系统字体，导致同一行里中英文的字重/字宽不一致——
/// 用户看到的现象是「有的字粗有的字细」。所以主题必须显式声明中英通用字体族。
///
/// 断言对象是 `buildTheme()` 的返回值，**不要**用 `Theme.of(context)`：
/// 后者会经过 MaterialApp 按平台 typography 的一次本地化合并（测试环境默认 Android），
/// 拿到的 `fontFamily` 与产品在 Windows 上实际渲染的不同。
void main() {
  group('主题字体管理', () {
    late ThemeData theme;

    setUp(() {
      theme = buildTheme();
    });

    test('全局字体族是显式指定的中英通用字体，不是 Segoe UI', () {
      expect(theme.textTheme.bodyMedium?.fontFamily, kUiFontFamily);
      expect(kUiFontFamily.toLowerCase(), contains('yahei'));
      expect(kUiFontFamily.toLowerCase(), isNot(contains('segoe')));
    });

    test('每档文字样式都带同一字体族与 fallback 链', () {
      for (final TextStyle? s in <TextStyle?>[
        theme.textTheme.displaySmall,
        theme.textTheme.headlineSmall,
        theme.textTheme.titleMedium,
        theme.textTheme.bodyMedium,
        theme.textTheme.bodySmall,
        theme.textTheme.labelLarge,
      ]) {
        expect(s?.fontFamily, kUiFontFamily);
        expect(s?.fontFamilyFallback, isNotNull);
        expect(s!.fontFamilyFallback!.first, kUiFontFallback.first);
      }
    });

    test('字重是显式三档，不是 Material 默认的混乱组合', () {
      expect(theme.textTheme.bodyMedium?.fontWeight, FontWeight.w400);
      expect(theme.textTheme.bodySmall?.fontWeight, FontWeight.w400);
      expect(theme.textTheme.labelLarge?.fontWeight, FontWeight.w500);
      expect(theme.textTheme.titleMedium?.fontWeight, FontWeight.w600);
      expect(theme.textTheme.headlineSmall?.fontWeight, FontWeight.w600);
    });

    test('正文字号不小于 13，避免中文在小字号下发虚', () {
      expect(theme.textTheme.bodySmall!.fontSize! >= 13, isTrue);
      expect(theme.textTheme.bodyMedium!.fontSize! >= 14, isTrue);
    });

    test('AppBar 标题也带字体族（Material 自带声明不覆盖会漏）', () {
      expect(theme.appBarTheme.titleTextStyle?.fontFamily, kUiFontFamily);
    });
  });
}