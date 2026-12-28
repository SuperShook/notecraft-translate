// W5 宿主接线的纯逻辑测试：书身份 / 笔记落盘往返 / 搜索适配器 / 防抖写盘。
//
// 这四条各自对应一个**会丢数据**的现场：
//   1. 书身份算错 → 两本不同的书共用一份存档（打开第二本就把第一本的笔记覆盖）；
//   2. 落盘往返丢字段 → 关窗口重开，正文没了（body 漏写/漏读都是这个症状）；
//   3. 适配器的 page 口径错 → 搜到笔记点一下，跳到第 -1 页或者完全没反应；
//   4. 没有防抖 → 敲 20 个字写 20 次盘，输入卡顿；防抖过头（每次都重置）→ 永远不写。
//
// 不真 sleep：防抖那条装了一个手动触发的假定时器（见 [_FakeTimers]），
// 否则这条测试要等 400ms 真实时间，全量跑起来又慢又偶发。

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/book_search.dart';
import 'package:notecraft/reader/notes/notes_model.dart';
import 'package:notecraft/reader/notes/notes_store.dart';
import 'package:notecraft/reader/notes/notes_wiring.dart';

/// 手动触发的假定时器。
///
/// 只实现 [WiringTimer] 要求的 cancel：真实定时器那一半（到点自己跑）由
/// [fireAll] 代替，于是测试能精确控制「窗口到点」这一刻，不必等墙上的钟。
class _FakeTimers {
  final List<_FakeTimer> _all = <_FakeTimer>[];

  WiringTimer call(Duration delay, void Function() onFire) {
    final _FakeTimer t = _FakeTimer(delay, onFire);
    _all.add(t);
    return t;
  }

  /// 还活着（没被取消、也没跑过）的定时器条数 —— 「合并成 1 个」就是断言它。
  int get live =>
      _all.where((_FakeTimer t) => !t.cancelled && !t.fired).length;

  /// 让所有活着的定时器到点，然后把它们排出来的异步写跑完。
  Future<void> fireAll() async {
    for (final _FakeTimer t in _all) {
      if (t.cancelled || t.fired) continue;
      t.fired = true;
      t.onFire();
    }
    // 写盘回调是 async 的，让事件队列空转一轮把它们跑完（不是 sleep）。
    await pumpEventQueue();
  }
}

class _FakeTimer implements WiringTimer {
  _FakeTimer(this.delay, this.onFire);

  final Duration delay;
  final void Function() onFire;
  bool cancelled = false;
  bool fired = false;

  @override
  void cancel() => cancelled = true;
}

/// 造一本「局部文件」的书标识（宿主那边由 notesBookKeyOf(DemoBook) 转手）。
String localKey(String fileName, int bytes) => notesBookKeyFor(
      key: '@local',
      isLocal: true,
      fileName: fileName,
      localByteLength: bytes,
    );

String builtinKey(String key) => notesBookKeyFor(
      key: key,
      isLocal: false,
      fileName: '',
      localByteLength: null,
    );

void main() {
  group('notesBookKeyFor · 书身份', () {
    test('两个不同的局部文件（文件名不同）不许共用一份存档', () {
      final String a = localKey('域论.pdf', 1000);
      final String b = localKey('范畴论.pdf', 1000);
      expect(a, isNot(equals(b)));
      // 落到真正的存储键上也必须不同 —— 只比中间那个串不够，清洗那一步
      // 才是「两本书会不会撞格子」的最终判据。
      expect(notesStorageKey(a), isNot(equals(notesStorageKey(b))));
    });

    test('同一文件名但字节数不同，仍是同一本书（OCR/改内容不丢笔记）', () {
      // 用户裁定：局部文件按文件名认书，字节数不参与键 ——
      // 否则 OCR / 改内容之后认不出这本书，旧笔记全部变孤儿。
      final String a = localKey('书.epub', 1000);
      final String b = localKey('书.epub', 2048);
      expect(a, equals(b));
      expect(notesStorageKey(a), equals(notesStorageKey(b)));
    });

    test('同一个文件的两次调用算出同一个键（存档要能接着上次）', () {
      expect(localKey('书.epub', 1000), equals(localKey('书.epub', 1000)));
      expect(
        notesStorageKey(localKey('书.epub', 1000)),
        equals(notesStorageKey(localKey('书.epub', 1000))),
      );
    });

    test('内置书仍然是原来的 key（老存档不能因为这次改动读不到）', () {
      expect(builtinKey('fogg'), 'fogg');
      expect(notesStorageKey(builtinKey('fogg')), notesStorageKey('fogg'));
      expect(builtinKey('countries'), 'countries');
    });

    test('文件名带斜杠 / 冒号 / 中文 / 括号，也要拿到合法的非空存储键', () {
      final String key = localKey(r'C:/我的 书/(第1版).pdf', 1234);
      final String storage = notesStorageKey(key);
      expect(storage, isNotEmpty);
      expect(storage.startsWith(notesStoragePrefix), isTrue);
      // 清洗之后只允许 [A-Za-z0-9_-]：带点号会和 SharedPreferences 的嵌套结构串味，
      // 带斜杠 / 冒号则会让键长得像路径。
      final String segment = storage.substring(notesStoragePrefix.length);
      expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(segment), isTrue,
          reason: '存储键片段不合法：$segment');
      // 墨迹那条用的是同一个清洗函数，顺手一起钉住。
      expect(inkStorageKey(key), isNot(equals(notesStorageKey(key))));
      expect(inkStorageKey(key), contains(inkStoragePrefix));
    });

    test('局部文件与内置书不可能撞键', () {
      expect(
        notesStorageKey(localKey('fogg', 0)),
        isNot(equals(notesStorageKey(builtinKey('fogg')))),
      );
    });
  });

  group('笔记树落盘往返 · 正文必须一起回来', () {
    test('树 + 正文存进去、读回来，逐字段相等', () async {
      final MemoryNotesKv kv = MemoryNotesKv();
      final NotesStore store = NotesStore(kv);

      final NotesNote root = notesBookRoot(bookKey: 'fogg', title: '福格行为模型');
      final NotesNote user = NotesNote(
        id: userIdFor(root.id, 0, '习惯是环境的产物'),
        kind: NotesNoteKind.user,
        label: noteLabelOf('习惯是环境的产物'),
        parentId: root.id,
        order: root.order + 1000,
        target: const NoteTarget(page: 3),
        body: '第一行正文\n第二行正文 · 带空格 ',
      );
      final NotesTree tree = NotesTree(notes: <String, NotesNote>{})
          .put(root)
          .put(user)
          .pin(root.id);

      await store.save('fogg', tree.toJson());
      final Map<String, Object?>? raw = await store.load('fogg');
      expect(raw, isNotNull, reason: '存过之后必须能读回来（null 等于丢档）');

      final NotesTree back = NotesTree.fromJson(raw);
      expect(back.length, tree.length);
      expect(back.pinnedId, tree.pinnedId);

      for (final NotesNote want in tree.all) {
        final NotesNote? got = back[want.id];
        expect(got, isNotNull, reason: '丢了节点 ${want.id}');
        expect(got!.id, want.id);
        expect(got.kind, want.kind);
        expect(got.label, want.label);
        expect(got.parentId, want.parentId);
        expect(got.order, want.order);
        expect(got.expanded, want.expanded);
        expect(got.target.page, want.target.page);
        expect(got.target.href, want.target.href);
        // 这一条是本任务的重点：正文必须原样回来（含换行与行尾空格）。
        expect(got.body, want.body, reason: '正文没原样回来：${want.id}');
      }

      // 正文非空时存档里要真的写下 'b' 键；空正文则一个字节都不许长。
      final String saved = kv.snapshot()[notesStorageKey('fogg')]!;
      expect(saved, contains('"b"'));
      expect(root.body, isEmpty);
      expect(saved.contains('"b":""'), isFalse);
    });

    test('换一本书的存档互相看不见（键按书隔离这件事要真落到盘上）', () async {
      final MemoryNotesKv kv = MemoryNotesKv();
      final NotesStore store = NotesStore(kv);

      // 注意存的是**整棵树**（NotesTree.toJson 的 {"notes": [...]}），
      // 不是单条笔记的 NotesNote.toJson —— 后者读回来会被当成坏档丢光。
      final NotesNote rootA = notesBookRoot(bookKey: 'fogg', title: 'A');
      await store.save(
        'fogg',
        NotesTree(notes: <String, NotesNote>{rootA.id: rootA}).toJson(),
      );
      final NotesTree onlyA = NotesTree.fromJson(await store.load('fogg'));
      expect(onlyA.length, 1);
      // 另一本书从来没存过 → null（不是空树）。两者不同：空树 = 用户把它删光了。
      expect(await store.load('countries'), isNull);
    });
  });

  group('NotesNoteRecord · 搜索适配器', () {
    test('target 为空 → page 为 null', () {
      const NotesNote n = NotesNote(
        id: 'n1',
        kind: NotesNoteKind.book,
        label: '书',
      );
      expect(const NotesNoteRecord(n).page, isNull);
    });

    test('target.page = 3 → 3', () {
      const NotesNote n = NotesNote(
        id: 'n2',
        kind: NotesNoteKind.user,
        label: '摘录',
        target: NoteTarget(page: 3),
      );
      expect(const NotesNoteRecord(n).page, 3);
    });

    test('只有 href（EPUB 锚点）→ page 为 null，不能返回 -1', () {
      const NotesNote n = NotesNote(
        id: 'n3',
        kind: NotesNoteKind.toc,
        label: '第一章',
        target: NoteTarget(href: 'ch1.xhtml'),
      );
      expect(const NotesNoteRecord(n).page, isNull);
    });

    test('四个 getter 原样转发（搜索按 label / body 匹配）', () {
      const NotesNote n = NotesNote(
        id: 'n4',
        kind: NotesNoteKind.user,
        label: '标题',
        body: '正文里有个关键词',
        target: NoteTarget(page: 5),
      );
      const NotesNoteRecord r = NotesNoteRecord(n);
      expect(r.id, 'n4');
      expect(r.label, '标题');
      expect(r.body, '正文里有个关键词');
      // 顺手钉住搜索真能用它：body 命中要能查出来。
      final List<NoteHit> hits = filterNotes(<NoteRecord>[r], '关键词');
      expect(hits.length, 1);
      expect(hits.first.inBody, isTrue);
    });
  });

  group('DebouncedWriter · 防抖写盘', () {
    test('连续 5 次触发只合并成 1 个定时器、写 1 次', () async {
      final _FakeTimers timers = _FakeTimers();
      int writes = 0;
      final DebouncedWriter w = DebouncedWriter(
        delay: notesSaveDebounce,
        write: () async {
          writes++;
        },
        timers: timers.call,
      );

      for (int i = 0; i < 5; i++) {
        w.schedule();
      }
      expect(writes, 0, reason: 'schedule 不许立刻写盘');
      expect(timers.live, 1, reason: '5 次触发必须合并成 1 个待触发的定时器');
      expect(w.isPending, isTrue);

      await timers.fireAll();
      expect(writes, 1);
      expect(w.writeCount, 1);
      expect(w.isPending, isFalse);
    });

    test('窗口到点之后再触发，是第二次写（不能把后续改动吞掉）', () async {
      final _FakeTimers timers = _FakeTimers();
      int writes = 0;
      final DebouncedWriter w = DebouncedWriter(
        delay: notesSaveDebounce,
        write: () async {
          writes++;
        },
        timers: timers.call,
      );

      w.schedule();
      await timers.fireAll();
      w.schedule();
      await timers.fireAll();
      expect(writes, 2);
    });

    test('flush 立刻写（换书 / 关窗口前的那一步），且不用等窗口', () async {
      final _FakeTimers timers = _FakeTimers();
      int writes = 0;
      final DebouncedWriter w = DebouncedWriter(
        delay: notesSaveDebounce,
        write: () async {
          writes++;
        },
        timers: timers.call,
      );

      w.schedule();
      expect(writes, 0);
      await w.flush();
      expect(writes, 1, reason: 'flush 必须当场写完');
      expect(timers.live, 0, reason: 'flush 之后不能再留一个到点会重复写的定时器');

      await timers.fireAll();
      expect(writes, 1, reason: '被 flush 抵掉的定时器不许再写一遍');
    });

    test('没有待写时 flush 什么都不做（不许白写盘）', () async {
      final _FakeTimers timers = _FakeTimers();
      int writes = 0;
      final DebouncedWriter w = DebouncedWriter(
        delay: notesSaveDebounce,
        write: () async {
          writes++;
        },
        timers: timers.call,
      );

      await w.flush();
      expect(writes, 0);
      expect(w.writeCount, 0);
    });

    test('写失败不往外抛（异常不许飘到 UI 线程之外），后续照样能写', () async {
      final _FakeTimers timers = _FakeTimers();
      int attempts = 0;
      final DebouncedWriter w = DebouncedWriter(
        delay: notesSaveDebounce,
        write: () async {
          attempts++;
          if (attempts == 1) throw StateError('prefs 挂了');
        },
        timers: timers.call,
      );

      w.schedule();
      await w.flush(); // 不许抛
      expect(attempts, 1);

      w.schedule();
      await w.flush();
      expect(attempts, 2, reason: '一次失败不能把这条链写死');
    });
  });
}
