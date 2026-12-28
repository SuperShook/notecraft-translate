import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/balloon_layout.dart';

void main() {
  group('边注栏支持的视图档（每格每栏一个层之后全部支持）', () {
    test('单书单栏', () {
      expect(annotationsSupported(dualBook: false, split: false), isTrue);
    });
    test('双书（两个 pane 各一个层）', () {
      expect(annotationsSupported(dualBook: true, split: false), isTrue);
    });
    test('拆分（同一 pane 两栏各一个层）', () {
      expect(annotationsSupported(dualBook: false, split: true), isTrue);
    });
    test('双书 + 拆分', () {
      expect(annotationsSupported(dualBook: true, split: true), isTrue);
    });
  });
}
