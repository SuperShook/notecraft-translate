import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/notes_store.dart';

/// W2 · 笔记存档（`lib/reader/notes/notes_store.dart`）的验收。
///
/// 这份存档要兑现的承诺只有三条，每条都对应下面一组测试：
/// 1. **写得进去、读得回来且不走样** —— 类型不能被 JSON 抹平（int 不许变 double）。
/// 2. **读坏不崩、也不覆盖** —— 坏原文备份到 `<key>.broken`，其它书与清单不受牵连。
/// 3. **一本书一格，不串味** —— 尤其是「清洗后可能撞键」的书标识，必须真的各读各的。
/// 全部用 [MemoryNotesKv]，不碰 SharedPreferences 的平台通道。

/// 一棵像样的笔记树：刻意塞进嵌套 list、中文 + emoji、引号、int / double / bool / null。
/// 「存下来了」这句话只有在类型没被抹平的前提下才算兑现，所以样本必须带齐这些。
Map<String, Object?> sampleTree({String title = '第一篇'}) => <String, Object?>{
      'v': 1,
      'title': title,
      'notes': <Object?>[
        <String, Object?>{
          'id': 'n1',
          'label': '摘录：$title',
          'body': '正文里有中文、emoji 🖊 和引号 "x"',
          'page': 12,
          'score': 1.5,
          'pinned': true,
          'anchor': null,
          'runs': <Object?>[
            <String, Object?>{'s': 0, 'e': 3, 'text': '第一段'},
            <String, Object?>{'s': 3, 'e': 9, 'text': '第二段'},
          ],
        },
      ],
    };

/// 片段部分只允许 [A-Za-z0-9_-]（前缀里的点不算）。这条是硬要求：
/// SharedPreferences 的键带 `.` 会和嵌套结构串味，归档的 annotation_store 踩过。
final RegExp allowedSegment = RegExp(r'^[A-Za-z0-9_-]+$');

/// 读就抛异常的假后端：钉住「后端错误不许被伪装成空库」这一条。
/// 如果 load 把异常吞成 null，界面就以为这本书没存过，随后那次保存会把用户原有笔记覆盖掉。
class _ThrowingReadKv implements NotesKv {
  @override
  Future<String?> read(String key) async => throw StateError('后端读不到：$key');

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> remove(String key) async {}
}

void main() {
  test('写 → 读：嵌套 list / 中文 / int 与 double 类型都逐字段相等', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);
    final Map<String, Object?> tree = sampleTree();

    await store.save('fogg', tree);
    final Map<String, Object?>? loaded = await store.load('fogg');

    expect(loaded, isNotNull);
    // 整树深比较：少一个字段、多一层变形都会红。
    expect(loaded, equals(tree));

    final Map<String, Object?> note =
        (loaded!['notes']! as List<Object?>).first! as Map<String, Object?>;
    expect(loaded['v'], isA<int>());
    expect(note['page'], isA<int>());
    expect(note['page'], 12);
    expect(note['score'], isA<double>());
    expect(note['score'], 1.5);
    expect(note['pinned'], isA<bool>());
    expect(note['anchor'], isNull);
    expect(note['body'], contains('中文'));
    expect(note['body'], contains('🖊'));
    final List<Object?> runs = note['runs']! as List<Object?>;
    expect(runs.length, 2);
    expect(runs[1], equals(<String, Object?>{'s': 3, 'e': 9, 'text': '第二段'}));
  });

  test('一本书的 JSON 读坏：只影响那一本，旧原文不被覆盖，其它书与清单照旧', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);
    await store.save('good1', sampleTree(title: '好书一'));
    await store.save('good2', sampleTree(title: '好书二'));
    final List<Map<String, Object?>> books = <Map<String, Object?>>[
      <String, Object?>{'book': 'good1', 'count': 1},
      <String, Object?>{'book': 'bad', 'count': 1},
    ];
    await store.writeIndex(books);

    const String broken = '{"v":1,"notes":[{"id":"n1","label":"写到一半';
    await kv.write(notesStorageKey('bad'), broken);

    expect(await store.load('bad'), isNull, reason: '读坏的那本必须返回 null');
    expect(await store.load('good1'), equals(sampleTree(title: '好书一')));
    expect(await store.load('good2'), equals(sampleTree(title: '好书二')));
    expect(await store.readIndex(), equals(books), reason: '清单不该被一本书的事故牵连');
    // 「不覆盖」的正面证据：原键上仍然是那段坏原文，读的人自己没把证据擦掉。
    expect(await kv.read(notesStorageKey('bad')), broken);
  });

  test('.broken 与损坏原文逐字节相同（备份不是「差不多」，是原封不动）', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);
    // 故意带中文、emoji、NUL：只要中间做过一次 decode/encode 往返，字节就会变。
    const String broken = '不是 JSON 的中文内容 {{[ ,,"「摘录」" 😀 \u0000 tail';
    await kv.write(notesStorageKey('weird'), broken);

    expect(await store.load('weird'), isNull);

    final String? backup = await kv.read('${notesStorageKey('weird')}$brokenStorageKeySuffix');
    expect(backup, isNotNull);
    expect(utf8.encode(backup!), equals(utf8.encode(broken)));
    expect(backup, broken);
  });

  test('JSON 合法但根节点不是对象（数组 / 数字）也算读坏', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);
    await kv.write(notesStorageKey('listRoot'), '[1,2,3]');
    await kv.write(notesStorageKey('numRoot'), '42');

    expect(await store.load('listRoot'), isNull);
    expect(await store.load('numRoot'), isNull);
    // 形状不对同样要备份，否则用户点开一次书，那段数据就没人记得它存在过。
    expect(
      await kv.read('${notesStorageKey('listRoot')}$brokenStorageKeySuffix'),
      '[1,2,3]',
    );
  });

  test('key 清洗：落盘键只有 [A-Za-z0-9_-]，且 a.b 与 a_b 真的不撞', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);
    final Map<String, Object?> dotTree = sampleTree(title: '点号那本');
    final Map<String, Object?> underTree = sampleTree(title: '下划线那本');
    const String dirty = 'local:我的 书.mp4:12345';

    await store.save('a.b', dotTree);
    await store.save('a_b', underTree);
    await store.save(dirty, sampleTree(title: '脏键那本'));

    // ① 落盘现场：片段部分不许出现 . / : 空格 中文。
    for (final String key in kv.snapshot().keys) {
      final String segment = key.substring(notesStoragePrefix.length);
      expect(allowedSegment.hasMatch(segment), isTrue, reason: '键片段不合规：$key');
      expect(segment.contains('.'), isFalse, reason: '键里带点会串味：$key');
      expect(segment.contains('/'), isFalse);
      expect(segment.contains(':'), isFalse);
      expect(segment.contains(' '), isFalse);
      expect(RegExp(r'[\u4e00-\u9fff]').hasMatch(segment), isFalse);
    }

    // ② 真的撞了才红：'a.b' 与 'a_b' 若被压成同一个键，这里会是两棵树 + 长度 2。
    expect(kv.snapshot().length, 3, reason: '三本书必须有三个格子');
    expect(notesStorageKey('a.b') == notesStorageKey('a_b'), isFalse);
    expect(await store.load('a.b'), equals(dotTree));
    expect(await store.load('a_b'), equals(underTree));
    // ③ 脏书标识能原路读回（单向清洗也必须是稳定的）。
    expect(await store.load(dirty), equals(sampleTree(title: '脏键那本')));
  });

  test('空 bookKey / 超长 bookKey：不崩，且行为确定（各有各的格子）', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);

    expect(await store.load(''), isNull, reason: '空键没存过时也该是 null');
    await store.save('', sampleTree(title: '空键'));
    expect(await store.load(''), equals(sampleTree(title: '空键')));
    expect(notesStorageKey(''), '${notesStoragePrefix}_');

    final String long = 'x' * 5000;
    await store.save(long, sampleTree(title: '长键'));
    expect(await store.load(long), equals(sampleTree(title: '长键')));
    expect(notesStorageKey(long).length, notesStoragePrefix.length + long.length);
    expect(await store.load('y' * 5000), isNull, reason: '长键之间不许串味');

    // 空键的占位符 '_' 不能和任何真实书标识撞（'_' 自己会被转义成 '_005f'）。
    expect(notesStorageKey('') == notesStorageKey('_'), isFalse);
    expect(await store.load('_'), isNull);
  });

  test('没存过 → null；存了一棵空树 → 空 map（两者语义不同）', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);

    expect(await store.load('never'), isNull);

    await store.save('emptyTree', <String, Object?>{});
    final Map<String, Object?>? loaded = await store.load('emptyTree');
    expect(loaded, isNotNull);
    expect(loaded, isEmpty);

    await store.clear('emptyTree');
    expect(await store.load('emptyTree'), isNull, reason: 'clear 之后回到「没存过」');
  });

  test('save 先校验能编码：编码失败一个字都不写，旧存档原封不动', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);
    await store.save('fogg', sampleTree(title: '旧版本'));
    final int before = kv.writeCount;

    // DateTime 没有 JSON 形式。
    await expectLater(
      store.save('fogg', <String, Object?>{'at': DateTime.utc(2026, 10, 21)}),
      throwsArgumentError,
    );

    // 循环引用同样编不出来（JsonCyclicError）。
    final Map<String, Object?> cyclic = <String, Object?>{};
    cyclic['self'] = cyclic;
    await expectLater(
      store.save('loop', cyclic),
      throwsArgumentError,
    );

    expect(kv.writeCount, before, reason: '编码失败时不该发生任何写入');
    expect(await store.load('fogg'), equals(sampleTree(title: '旧版本')));
    expect(await kv.read(notesStorageKey('loop')), isNull, reason: '坏数据一个字节都不许落盘');
  });

  test('后端读失败不会被伪装成「没存过」', () async {
    final NotesStore store = NotesStore(_ThrowingReadKv());
    await expectLater(store.load('fogg'), throwsStateError);
    await expectLater(store.readIndex(), throwsStateError);
  });

  test('跨书清单：写 → 读往返；读坏 → 备份 + 空；书标识撞不上清单', () async {
    final MemoryNotesKv kv = MemoryNotesKv();
    final NotesStore store = NotesStore(kv);

    expect(await store.readIndex(), isEmpty, reason: '从没写过 → 空清单');

    final List<Map<String, Object?>> books = <Map<String, Object?>>[
      <String, Object?>{'book': 'fogg', 'count': 2, 'title': '思考，快与慢'},
      <String, Object?>{'book': 'local:书.epub:900', 'count': 0},
    ];
    await store.writeIndex(books);
    expect(await store.readIndex(), equals(books));

    // 真有一本书的书标识清洗成 'index'：不许和清单共用一格。
    final Map<String, Object?> indexBook = sampleTree(title: '叫 index 的书');
    await store.save('index', indexBook);
    expect(await store.load('index'), equals(indexBook));
    expect(await store.readIndex(), equals(books), reason: '写那本书不许覆盖清单');

    // 清单本身读坏：备份 + 空，且不牵连任何一本书。
    await kv.write(notesIndexStorageKey, '{"v":1,"books":[');
    expect(await store.readIndex(), isEmpty);
    expect(
      await kv.read('$notesIndexStorageKey$brokenStorageKeySuffix'),
      '{"v":1,"books":[',
    );
    expect(await store.load('index'), equals(indexBook));
  });

  test('inkStorageKey 与笔记键同规则但不同前缀（W4/W5 共用的那半）', () async {
    expect(inkStorageKey('fogg'), '${inkStoragePrefix}fogg');
    expect(inkStorageKey('a.b') == inkStorageKey('a_b'), isFalse);
    expect(inkStorageKey('fogg') == notesStorageKey('fogg'), isFalse);
    expect(allowedSegment.hasMatch(safeStorageKey('local:书.epub:1')), isTrue);
  });
}
