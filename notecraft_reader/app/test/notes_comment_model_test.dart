// 二级编辑入口的模型层：标题 / 批注 / 旧 body 迁移。
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/notes_model.dart';

void main() {
  test('标题：非空时保留，空时不写入 JSON', () {
    const NotesNote a = NotesNote(
        id: 'n1', kind: NotesNoteKind.user, label: '摘录首行', title: '我的标题');
    expect(a.toJson()['t'], '我的标题');
    const NotesNote b =
        NotesNote(id: 'n1', kind: NotesNoteKind.user, label: '摘录首行');
    expect(b.toJson().containsKey('t'), isFalse);
  });

  test('旧存档：body 迁移成第一条批注', () {
    const NotesNote old =
        NotesNote(id: 'n1', kind: NotesNoteKind.user, label: 'L', body: '我的想法');
    final NotesNote back = NotesNote.fromJson(old.toJson())!;
    expect(back.comments.length, 1);
    expect(back.comments.first.text, '我的想法');
    expect(back.comments.first.atMs, 0);
  });

  test('新存档：批注按列表往返，时间戳保留', () {
    const NotesNote n = NotesNote(
      id: 'n2',
      kind: NotesNoteKind.user,
      label: 'L',
      title: 'T',
      comments: <NoteComment>[
        NoteComment(id: 'c1', text: '第一条', atMs: 1700000000000),
        NoteComment(id: 'c2', text: '第二条'),
      ],
    );
    final NotesNote back = NotesNote.fromJson(n.toJson())!;
    expect(back.title, 'T');
    expect(back.comments.map((NoteComment c) => c.text).toList(),
        <String>['第一条', '第二条']);
    expect(back.comments.first.atMs, 1700000000000);
  });

  test('copyWith 只改标题，不丢批注', () {
    const NotesNote n = NotesNote(
      id: 'n3',
      kind: NotesNoteKind.user,
      label: 'L',
      comments: <NoteComment>[NoteComment(id: 'c1', text: 'x')],
    );
    final NotesNote m = n.copyWith(title: '新标题');
    expect(m.title, '新标题');
    expect(m.comments.length, 1);
  });
}
