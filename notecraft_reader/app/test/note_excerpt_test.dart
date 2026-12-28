import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/notes_model.dart';

NotesNote _note({String label = '原文首行', String excerpt = ''}) => NotesNote(
      id: 'n1',
      kind: NotesNoteKind.user,
      label: label,
      excerpt: excerpt,
    );

void main() {
  group('② 摘录可编辑（单独存储，不被投影覆盖）', () {
    test('没修整过 → 显示投影原文', () {
      expect(_note().displayText, '原文首行');
    });

    test('修整过 → 显示修整版', () {
      expect(_note(excerpt: '我改过的文字').displayText, '我改过的文字');
    });

    test('空白修整版不算数（不会显示成空）', () {
      expect(_note(excerpt: '   ').displayText, '原文首行');
    });

    test('JSON 往返保留 excerpt', () {
      final NotesNote n = _note(excerpt: '修整版');
      final NotesNote? back = NotesNote.fromJson(n.toJson());
      expect(back!.excerpt, '修整版');
      expect(back.displayText, '修整版');
    });

    test('老存档（没有 x 键）读成空串，显示退回 label', () {
      final NotesNote? back = NotesNote.fromJson(<String, Object?>{
        'id': 'n2',
        'kind': 'user',
        'label': '老笔记',
      });
      expect(back!.excerpt, '');
      expect(back.displayText, '老笔记');
    });

    test('copyWith 能改也能清空 excerpt', () {
      final NotesNote n = _note(excerpt: 'a');
      expect(n.copyWith(excerpt: 'b').excerpt, 'b');
      expect(n.copyWith(excerpt: '').excerpt, '');
    });

    test('label 变了（拖蓝点重新投影）不影响 excerpt', () {
      final NotesNote n = _note(label: '原句', excerpt: '修整');
      final NotesNote moved = n.copyWith(label: '新投影的句子');
      expect(moved.excerpt, '修整');
      expect(moved.displayText, '修整');
    });
  });
}
