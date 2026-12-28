// 质量档 -> dpi 的映射：这是「标题准不准」的唯一开关，必须钉死。
//
// 实测背景（465 页真书，快速模式只扫 20 页）：dpi 60 有 6/28 条书签标题带错字，
// dpi 100 是 0/28。默认档因此必须是 balanced，且两档的页码行为必须完全一致
// （档位只改渲染分辨率，不改找目录页/推偏移的逻辑）。
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('两档的 dpi 与默认值', () {
    expect(QuickScanQuality.fastest.dpi, 60);
    expect(QuickScanQuality.balanced.dpi, 100);

    const QuickBookmarkOptions defaults = QuickBookmarkOptions();
    expect(defaults.quality, QuickScanQuality.balanced, reason: '默认必须是标题准确那一档');
    expect(defaults.dpi, isNull, reason: '不显式给 dpi 时由档位决定');
    expect(defaults.scanDpi, 100);

    expect(
      const QuickBookmarkOptions(quality: QuickScanQuality.fastest).scanDpi,
      60,
    );
    expect(
      const QuickBookmarkOptions(quality: QuickScanQuality.balanced).scanDpi,
      100,
    );
  });

  test('显式 dpi 覆盖档位（TOC_APP_QUICK_DPI 的落点）', () {
    expect(
      const QuickBookmarkOptions(dpi: 150).scanDpi,
      150,
      reason: '环境变量只覆盖 dpi，不改档位语义',
    );
    expect(
      const QuickBookmarkOptions(
        quality: QuickScanQuality.fastest,
        dpi: 80,
      ).scanDpi,
      80,
    );
  });

  test('界面文案：默认档没有警告，最快档必须带「可能识别有误」', () {
    expect(QuickScanQuality.balanced.hint, isNull);
    expect(
      QuickScanQuality.fastest.hint,
      '速度优先，个别标题可能识别有误',
    );
    expect(QuickScanQuality.balanced.label, '标题更准（约 2 分钟）');
    expect(QuickScanQuality.fastest.label, '更快（约 1 分钟）');
    expect(QuickScanQuality.balanced.chinese, '标题更准');
    expect(QuickScanQuality.fastest.chinese, '更快');
    // 两档的文案不能撞车（下拉框靠 label 区分）
    expect(QuickScanQuality.values.map((QuickScanQuality q) => q.label).toSet().length, 2);
    expect(QuickScanQuality.values.map((QuickScanQuality q) => q.dpi).toSet().length, 2);
  });
}
