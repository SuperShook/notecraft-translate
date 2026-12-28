import 'package:flutter_ocr/ocr/rec_charset.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('rec 类别表：空格是字典末尾追加的独立类', () {
    test('v4 实测组合：6623 个字符 + blank + 空格 = 6625 类 -> 空格在 6624', () {
      expect(recSpaceClassIndex(6625, 6623), 6624);
    });

    test('类别数只比字典多一个 blank：没有空格类，返回 -1（不猜）', () {
      expect(recSpaceClassIndex(6624, 6623), -1);
    });

    test('类别数与约定对不上：返回 -1（换模型/换字典时不误判）', () {
      expect(recSpaceClassIndex(1000, 6623), -1);
      expect(recSpaceClassIndex(6626, 6623), -1);
      expect(recSpaceClassIndex(0, 0), -1);
    });

    test('空格下标永远等于 dictLength+1，且落在类别表内', () {
      for (final n in [1, 10, 6623]) {
        final idx = recSpaceClassIndex(n + 2, n);
        expect(idx, n + 1);
        expect(idx < n + 2, isTrue);
      }
    });
  });
}
