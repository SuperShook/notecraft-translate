// 左栏在真实默认窗口（1100×820）里必须**不用滚动就能看到全部控件**。
//
// 用户实测反馈：旧版把「2 · 策略」放在滚动区、把「3 · 执行」钉在底部，
// 1100×820 下滚动视口只够放面板 1，策略面板落在视口外，看起来像「被折叠」。
// 现在 2/3 合并成一栏 + 底部操作条，这个测试守住「一屏放得下」。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_ocr/toc/toc_add.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toc_app/toc_page.dart';

void main() {
  testWidgets('1100×820：左栏全部控件一屏可见（不需要滚动）', (
    WidgetTester tester,
  ) async {
    const Size window = Size(1100, 820);
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final Directory tmp = Directory.systemTemp.createTempSync('toc_fit');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final File pdf = File('${tmp.path}${Platform.pathSeparator}b.pdf')
      ..writeAsBytesSync(const <int>[37, 80, 68, 70]);

    await tester.pumpWidget(
      MaterialApp(
        home: TocPage(
          initialPdfPath: pdf.path,
          initialOutputPath: '${tmp.path}${Platform.pathSeparator}out.pdf',
          previewFn: (String p, TocAddOptions o) async =>
              throw StateError('不该走 preview'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const List<String> labels = <String>[
      '选择 PDF',
      '批量处理…',
      '更改…',
      '手动指定目录页…',
      'OCR 策略',
      '已有目录策略',
      '阅读顺序',
      '扫描质量：标题更准（dpi 100）',
      '选目录页并加书签',
      '仅 OCR',
      '线程：自动',
      '仅加书签',
      '录入目录',
      '目录页自己也加一条书签',
      '分析',
      '写入书签',
      '保存到原文件',
    ];
    final List<String> off = <String>[];
    for (final String label in labels) {
      final Finder f = find.text(label);
      if (f.evaluate().isEmpty) {
        off.add('$label（未构建 → 在视口外）');
        continue;
      }
      final Rect r = tester.getRect(f.first);
      if (r.top < 0 || r.bottom > window.height) {
        off.add(
          '$label（top=${r.top.toStringAsFixed(0)} bottom=${r.bottom.toStringAsFixed(0)}）',
        );
      }
    }
    expect(off, isEmpty, reason: '这些控件在 1100×820 下要滚动才看得到：${off.join('、')}');
  });
}
