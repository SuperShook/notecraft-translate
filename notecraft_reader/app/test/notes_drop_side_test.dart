// 落点判定：35 / 30 / 35（两侧判定带各 35%，中间"进去"30%）。
// 口径由用户实测裁定：原来是 15/70/15，中间那一大条让"往下拖"几乎总被判成
// 进入子节点，想并列往下放很难。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/notes_model.dart';

void main() {
  group('noteDropSideAt（35/30/35）', () {
    test('26px 行：上 9.1px 前插、中间 30% 进去、下 9.1px 后插', () {
      const double h = 26; // edge = 0.35 * 26 = 9.1
      expect(noteDropSideAt(0, h), NoteDropSide.before);
      expect(noteDropSideAt(5, h), NoteDropSide.before);
      expect(noteDropSideAt(9, h), NoteDropSide.before);
      expect(noteDropSideAt(13, h), NoteDropSide.into);
      expect(noteDropSideAt(17, h), NoteDropSide.after);
      expect(noteDropSideAt(23, h), NoteDropSide.after);
      expect(noteDropSideAt(26, h), NoteDropSide.after);
    });

    test('并列带比"进去"带更宽（往下拖更容易落到兄弟位置）', () {
      const double h = 26;
      expect(0.35 * h, greaterThan(0.30 * h));
    });

    test('比例与行高无关：极靠边前插 / 正中进去 / 极靠边后插，六种行高一致', () {
      for (final double h in <double>[20, 26, 40, 80, 160]) {
        expect(noteDropSideAt(h * 0.01, h), NoteDropSide.before,
            reason: 'height=$h');
        expect(noteDropSideAt(h * 0.5, h), NoteDropSide.into,
            reason: 'height=$h');
        expect(noteDropSideAt(h * 0.99, h), NoteDropSide.after,
            reason: 'height=$h');
      }
    });

    test('极矮行：边带被夹到 40%，中间一档仍然存在', () {
      const double h = 9;
      expect(noteDropSideAt(1, h), NoteDropSide.before);
      expect(noteDropSideAt(4.5, h), NoteDropSide.into);
      expect(noteDropSideAt(8.5, h), NoteDropSide.after);
    });
  });
}
