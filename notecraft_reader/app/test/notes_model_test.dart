// 笔记栏纯模型的单测。
//
// 为什么这里能直接跑：lib/reader/notes/notes_model.dart 只依赖 dart 核心库
// （文件里没有一行 flutter/widgets import）。所以这个测试不需要 widget、
// 不需要 WebView2/pdfrx —— 反过来说，谁往模型里塞了控件层 import，这个文件
// 会先编译失败，等于一道廉价守卫。
//
// 每条关键断言都写了「退回旧行为会怎样」（注释里的「反向验证」）。这些不是
// 猜的：回报里那份红/绿结果，是把 notes_model.dart 临时改坏跑出来的。

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/notes_model.dart';

/// 造一条笔记。默认是「目录节点 + 空正文」—— 这是全树里最常见的形状，
/// 让不关心 body 的用例不用每次都写 body: ''。
NotesNote note(
  String id, {
  String? parent,
  int order = 0,
  int seq = 0,
  NotesNoteKind kind = NotesNoteKind.toc,
  String label = '章节',
  String body = '',
}) =>
    NotesNote(
      id: id,
      kind: kind,
      label: label,
      parentId: parent,
      order: order,
      seq: seq,
      body: body,
    );

NotesTree treeOf(List<NotesNote> notes, {String? pin}) => NotesTree(
      notes: <String, NotesNote>{for (final NotesNote n in notes) n.id: n},
      pinnedId: pin,
    );

List<String> idsOf(Iterable<NotesNote> notes) =>
    <String>[for (final NotesNote n in notes) n.id];

/// 把一棵树摊成可比较的字符串行。用它比 toJson() 更狠：它绕过键顺序与省略规则，
/// 但**每个字段值**都进到比较里 —— 少一个 body 立刻看得出来。
List<String> dump(NotesTree t) => <String>[
      for (final NotesNote n in t.all)
        <String>[
          n.id,
          n.kind.name,
          n.label,
          n.parentId ?? '-',
          '${n.order}',
          '${n.target.page}',
          n.target.href,
          '${n.expanded}',
          n.body,
        ].join('|'),
    ]..sort();

void main() {
  // ── 父指针 → children 派生 ────────────────────────────────────────────────
  group('父指针 → children 派生', () {
    test('乱序插入的兄弟也按 order 升序排出', () {
      final NotesTree t = treeOf(<NotesNote>[
        note('b:fogg', kind: NotesNoteKind.book, order: 1000),
        note('c', parent: 'b:fogg', order: 3000),
        note('a', parent: 'b:fogg', order: 1000),
        note('b', parent: 'b:fogg', order: 2000),
      ]);
      // 反向验证：把 _sorted 换成「Map 插入顺序直出」，这里会是 c,a,b → 红。
      expect(idsOf(t.childrenOf('b:fogg')), <String>['a', 'b', 'c']);
    });

    test('同 order 用 seq 兜底（创建序），不再按 id 字符串', () {
      // 用户裁定：兜底从 id 改为创建序 seq —— 目录 id 是结构摘要、与时间无关，
      // id 兜底会让 order 相同的两组目录「随机」相对排列。
      final NotesTree t = treeOf(<NotesNote>[
        note('b:fogg', kind: NotesNoteKind.book),
        note('zz', parent: 'b:fogg', order: 2000, seq: 1),
        note('aa', parent: 'b:fogg', order: 2000, seq: 2),
      ]);
      expect(idsOf(t.childrenOf('b:fogg')), <String>['zz', 'aa']);
    });

    test('孤儿（parentId 指向不存在的节点）读盘后落到根，并出现在 roots 里', () {
      final NotesTree t = NotesTree.fromJson(<String, Object?>{
        'notes': <Object?>[
          note('b:fogg', kind: NotesNoteKind.book, order: 1000).toJson(),
          note('u:1', parent: 'b:fogg/没这一章#9', body: '正文还在吗').toJson(),
        ],
      });
      // 「标出」= parentId 变 null，于是它出现在 roots 里，用户看得见、删得掉；
      // 不然它会挂在一个不存在的父下，既画不出来也删不掉（幽灵节点）。
      expect(t['u:1'], isNotNull);
      expect(t['u:1']!.parentId, isNull);
      expect(idsOf(t.roots).toSet(), <String>{'b:fogg', 'u:1'});
      // 反向验证：把 fromJson 里那段重建去掉 → 这条既不在 roots 里、parentId 也
      // 还指着幽灵 → 上面两行变红。
      // 同时证明重建路径没把 body 漏掉（漏了 = 读一次盘正文全没，还不报错）：
      expect(t['u:1']!.body, '正文还在吗');
    });
  });

  // ── 序列化 ───────────────────────────────────────────────────────────────
  group('JSON 往返（含 body）', () {
    test('往返等价：body 非空与空两种都保住，pin 也在', () {
      final NotesTree src = treeOf(<NotesNote>[
        note('b:fogg', kind: NotesNoteKind.book, label: '福格行为模型', order: 1000),
        note('b:fogg/u1',
            parent: 'b:fogg',
            kind: NotesNoteKind.user,
            order: 1000,
            label: '摘录',
            body: '第一行\n第二行'),
        note('b:fogg/u2',
            parent: 'b:fogg', kind: NotesNoteKind.user, order: 2000, label: '只有摘录'),
      ], pin: 'b:fogg/u2');
      // 走真正的字符串往返（不是 toJson → fromJson 直接传 Map），
      // 因为落盘经过的是 SharedPreferences 里以字符串形式存的 json。
      final NotesTree back = NotesTree.fromJson(
          jsonDecode(jsonEncode(src.toJson())) as Object);
      expect(back.length, src.length);
      expect(dump(back), dump(src));
      expect(back.pinnedId, 'b:fogg/u2');
      expect(back['b:fogg/u1']!.body, '第一行\n第二行');
      expect(back['b:fogg/u2']!.body, '');
      // 反向验证：fromJson 不读 'b'（或 toJson 不写 'b'）→ dump 不等 → 红。
    });

    test("空正文不写 'b' 键；非空写，键名就是 'b'", () {
      expect(note('x').toJson().containsKey('b'), isFalse);
      expect(note('x', body: '有正文').toJson()['b'], '有正文');
      // 反向验证：toJson 无条件写 'b' → 第一行红（体积白涨）；
      // 换个键名（比如 'body'）→ 第二行红（W2 落盘会读不到）。
    });

    test("缺 'b' / 'b' 类型不对 → 读成 ''，且不抛", () {
      final NotesNote bare = NotesNote.fromJson(<String, Object?>{
        'id': 'a',
        'kind': 'toc',
        'label': 'L',
      })!;
      expect(bare.body, '');
      final NotesNote weird = NotesNote.fromJson(<String, Object?>{
        'id': 'a',
        'kind': 'toc',
        'label': 'L',
        'b': 42,
      })!;
      expect(weird.body, '');
      expect(
        () => NotesNote.fromJson(<String, Object?>{
          'id': 'a',
          'kind': 'toc',
          'label': 'L',
          'b': <String>['x'],
        }),
        returnsNormally,
      );
      // 反向验证：把 「b is String ? b : ''」 写成 「b as String」 → 上面 42 那条
      // 直接抛 TypeError → 红；写成必填 → bare 那条红。
    });
  });

  // ── 坏节点容错 ───────────────────────────────────────────────────────────
  group('坏节点容错', () {
    test('坏节点只丢自己，其余保住', () {
      final NotesTree t = NotesTree.fromJson(<String, Object?>{
        'notes': <Object?>[
          note('b:fogg', kind: NotesNoteKind.book).toJson(),
          <String, Object?>{'id': 'bad1', 'kind': 'zombie', 'label': '未知种类'},
          <String, Object?>{'kind': 'toc', 'label': '没有 id'},
          <String, Object?>{'id': 'bad3', 'kind': 'toc', 'label': 7},
          note('u:ok', parent: 'b:fogg', kind: NotesNoteKind.user, body: '活得下来')
              .toJson(),
        ],
      });
      expect(t.length, 2);
      expect(idsOf(t.all).toSet(), <String>{'b:fogg', 'u:ok'});
      expect(t['u:ok']!.body, '活得下来');
      // 反向验证：fromJson 一旦「有一条坏的就整棵返回 empty」（或者让异常冒出来），
      // length 会变 0 → 红。一条坏数据不该毁掉用户全部笔记。
    });
  });

  // ── 目录 id 由结构路径生成 ───────────────────────────────────────────────
  group('目录 id 由结构路径生成', () {
    test('同一份目录导入两次，id 集合完全相同（pin 不丢的根基）', () {
      List<String> importToc(String rootId) {
        const List<String> titles = <String>['第 1 章 / 引言', '第 2 章', '第 2 章'];
        final List<String> out = <String>[];
        for (int i = 0; i < titles.length; i++) {
          final String id = tocIdFor(rootId, titles[i], index: i);
          out.add(id);
          out.add(tocIdFor(id, '第 ${i + 1} 节', index: 0));
        }
        return out;
      }

      final List<String> first = importToc('b:fogg');
      final List<String> second = importToc('b:fogg');
      expect(second, first);
      expect(first.toSet().length, first.length,
          reason: '同一父下重名也要各占一个 id');
      // 反向验证：tocIdFor 若掺进任何非确定性来源（时间戳 / 全局自增计数 / 随机），
      // 两次导入的 id 就对不上 → 红；那意味着重新导入目录后，用户挂在上面的
      // 笔记与 pin 全部变成孤儿。
    });

    test('id 段是 8 位十六进制摘要，标题里的空格与斜杠不进 key', () {
      final String id = tocIdFor('b:fogg', '第 1 章 / 引言', index: 3);
      expect(id.startsWith('b:fogg/'), isTrue);
      final String seg = id.substring('b:fogg/'.length);
      final String digest = seg.substring(0, seg.indexOf('#'));
      expect(RegExp(r'^[0-9a-f]{8}$').hasMatch(digest), isTrue, reason: seg);
      expect(seg.endsWith('#3'), isTrue);
      // 反向验证：把 stableLabelKey 换成原样拼标题 → seg 里会跑出空格和斜杠，
      // 而斜杠正是祖先探测（resolvePin）的分隔符，pin 降级会解析到错误节点。
      expect(seg.contains(' '), isFalse);
      expect(seg.split('#').first.contains('/'), isFalse);
    });

    test('同一父下重名章节靠 index 区分', () {
      expect(
        tocIdFor('b:fogg', '第 2 章', index: 1),
        isNot(tocIdFor('b:fogg', '第 2 章', index: 2)),
      );
      expect(
        tocIdFor('b:fogg', '第 2 章', index: 1),
        tocIdFor('b:fogg', '第 2 章', index: 1),
      );
    });
  });

  // ── 删子树 / pin 降级 ───────────────────────────────────────────────────
  group('删子树与 pin 降级', () {
    NotesTree base() => treeOf(<NotesNote>[
          note('b:fogg', kind: NotesNoteKind.book, label: '书', order: 1000),
          note('b:fogg/aaa#0', parent: 'b:fogg', order: 1000),
          note('b:fogg/aaa#0/u1',
              parent: 'b:fogg/aaa#0',
              kind: NotesNoteKind.user,
              order: 1000,
              body: '孙'),
          note('b:fogg/aaa#0/u2',
              parent: 'b:fogg/aaa#0', kind: NotesNoteKind.user, order: 2000),
          note('b:fogg/bbb#1', parent: 'b:fogg', order: 2000),
        ]);

    test('removeSubtree 连带子孙', () {
      final NotesTree t = base().removeSubtree('b:fogg/aaa#0');
      expect(idsOf(t.all).toSet(), <String>{'b:fogg', 'b:fogg/bbb#1'});
      expect(t['b:fogg/aaa#0/u1'], isNull);
      // 反向验证：只删传进来那一个 id（不展开子树）→ 两个孙节点留着 → 红。
    });

    test('pin 的目标被删 → 降级到最近存活祖先', () {
      final NotesTree t =
          base().pin('b:fogg/aaa#0/u1').removeSubtree('b:fogg/aaa#0');
      expect(t.pinnedId, 'b:fogg');
      // 反向验证：removeSubtree 里不清/不降级 pin → pinnedId 还是那条死 id → 红。
      // 后果是「新笔记落到一个不存在的父下」，写进 json 就是一个指向幽灵的 pin。
    });

    test('pin 的目标被删且树里没有书根 → pin 变 null', () {
      final NotesTree t = treeOf(<NotesNote>[
        note('t:1'),
        note('t:1/u', parent: 't:1', kind: NotesNoteKind.user),
      ])
          .pin('t:1/u')
          .removeSubtree('t:1');
      expect(t.isEmpty, isTrue);
      expect(t.pinnedId, isNull);
    });

    test('pin 活着就不动；同一条再 pin = 取消；换书清 pin', () {
      final NotesTree t = base().pin('b:fogg/bbb#1');
      expect(t.pinnedId, 'b:fogg/bbb#1');
      expect(t.pin('b:fogg/bbb#1').pinnedId, isNull);
      expect(notesRepinOnBookSwitch(t).pinnedId, isNull);
      // 换书必须清 pin：pin 是「这本书里的位置」，跨书残留会指向另一棵树的节点。
    });
  });

  // ── body 字段本身 ────────────────────────────────────────────────────────
  group('body 字段', () {
    test('copyWith 能改 body、能清空、不传时不动它（旧调用点向后兼容）', () {
      final NotesNote n = note('u:1',
          parent: 'b:fogg', kind: NotesNoteKind.user, label: '摘录', body: '旧正文');
      expect(n.copyWith(body: '新正文').body, '新正文');
      expect(n.copyWith(clearBody: true).body, '');
      expect(n.copyWith(label: '新标题').body, '旧正文');
      expect(n.copyWith(order: 500, expanded: false).body, '旧正文');
      expect(n.copyWith(label: '新标题').parentId, 'b:fogg');
      expect(note('u:2').body, '');
      // 反向验证：copyWith 里没有 clearBody → 第二行红（用户永远擦不掉正文）；
      // 把 body 改成「不传就成 ''」→ 第三、四行红（任何改标题都会顺手清正文）。
    });
  });

  // ── header / outline 文本 ────────────────────────────────────────────────
  group('header / outline 文本', () {
    test('notesHeaderText：有 pin 时点名，没有 pin 时不提', () {
      final NotesTree t = treeOf(<NotesNote>[
        note('b:fogg', kind: NotesNoteKind.book, label: '福格行为模型', order: 1000),
        note('b:fogg/u1',
            parent: 'b:fogg', kind: NotesNoteKind.user, order: 1000, label: '一条摘录'),
      ], pin: 'b:fogg/u1');
      // 口径改了：只留数字（"笔记数"三个字占地方，用户裁定）。
      expect(notesHeaderText(noteCount: 1, tocCount: 0, tree: t),
          '(1) · 钉在「一条摘录」');
      expect(notesHeaderText(noteCount: 2, tocCount: 3, tree: NotesTree.empty),
          '(2) · 目录 3');
    });

    test('notesOutline：一行一棵树，缩进随层数变深', () {
      final NotesTree t = treeOf(<NotesNote>[
        note('b:fogg', kind: NotesNoteKind.book, order: 1000),
        note('b:fogg/u1', parent: 'b:fogg', kind: NotesNoteKind.user, order: 1000),
      ]);
      final List<String> lines = notesOutline(t).split('\n');
      expect(lines[0], 'b:fogg [book]');
      expect(lines[1], '  b:fogg/u1');
    });
  });
}
