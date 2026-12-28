import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/epub/epub_viewport.dart';

void main() {
  group('EpubViewport：偏移 ↔ 页内纸张 Y 的唯一换算', () {
    const EpubViewport vp = EpubViewport(
      rowOffset: 1200,
      zoom: 1.5,
      pad: 21,
      contentOriginY: 46,
    );

    test('offsetFor / anchorPaperYFor 互为逆运算', () {
      for (final double y in <double>[0, 1, 46, 200, 616.35, 1000]) {
        final double off = vp.offsetFor(y);
        expect(vp.anchorPaperYFor(off), closeTo(y, 1e-9),
            reason: 'anchorY=$y 往返应当一致');
      }
    });

    test('anchorY=0 落在页行首（含 pad 与上边距）', () {
      // rowOffset + pad + contentOriginY*zoom
      expect(vp.offsetFor(0), closeTo(1200 + 21 + 46 * 1.5, 1e-9));
    });

    test('zoom 变化时同一个纸张 Y 对应的偏移按比例变化（= 窗口缩窄场景）', () {
      const double y = 300;
      const EpubViewport narrow = EpubViewport(
          rowOffset: 600, zoom: 0.75, pad: 21, contentOriginY: 46);
      expect(narrow.offsetFor(y), closeTo(600 + 21 + 346 * 0.75, 1e-9));
      // 同一 Y 在两个缩放下都还原成同一个 Y —— 这正是"进退双书不跑页"的前提。
      expect(narrow.anchorPaperYFor(narrow.offsetFor(y)), closeTo(y, 1e-9));
      expect(vp.anchorPaperYFor(vp.offsetFor(y)), closeTo(y, 1e-9));
    });

    test('偏移小于页首时 anchorY 夹到 0（不返回负数）', () {
      expect(vp.anchorPaperYFor(0), 0);
      expect(vp.anchorPaperYFor(1200), 0);
    });

    test('zoom 非法时 isUsable=false 且不抛异常', () {
      const EpubViewport bad = EpubViewport(
          rowOffset: 0, zoom: 0, pad: 0, contentOriginY: 0);
      expect(bad.isUsable, isFalse);
      expect(bad.anchorPaperYFor(100), 0);
    });

    test('clampPaperY：负数归 0，超出页高夹到页高', () {
      expect(clampPaperY(-5, 800), 0);
      expect(clampPaperY(900, 800), 800);
      expect(clampPaperY(double.nan, 800), 0);
      expect(clampPaperY(123.4, 800), 123.4);
    });
  });
}
