import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/hybrid/reader_view.dart';

void main() {
  group('横向连续档：枚举语义', () {
    test('是连续档，但主轴是横的', () {
      const ReaderViewMode m = ReaderViewMode.singleScrollHorizontal;
      expect(m.isScroll, isTrue);
      expect(m.isHorizontalScroll, isTrue);
      expect(m.columns, 1);
      expect(m.isSplit, isFalse);
      expect(m.flow, 'scrolled');
    });

    test('纵向连续档不是横向', () {
      expect(ReaderViewMode.singleScroll.isHorizontalScroll, isFalse);
      expect(ReaderViewMode.spreadScroll.isHorizontalScroll, isFalse);
    });

    test('双页/单页/拆分都不是横向连续', () {
      for (final ReaderViewMode m in <ReaderViewMode>[
        ReaderViewMode.single,
        ReaderViewMode.spread,
        ReaderViewMode.split,
        ReaderViewMode.splitHorizontal,
      ]) {
        expect(m.isHorizontalScroll, isFalse, reason: m.name);
      }
    });

    test('byName 能认这个档（存档/命令行要用）', () {
      expect(ReaderViewMode.byName('singleScrollHorizontal'),
          ReaderViewMode.singleScrollHorizontal);
    });

    test('标签与提示存在（菜单要显示）', () {
      expect(ReaderViewMode.singleScrollHorizontal.label, '横向连续');
      expect(ReaderViewMode.singleScrollHorizontal.hint, isNotEmpty);
    });
  });
}
