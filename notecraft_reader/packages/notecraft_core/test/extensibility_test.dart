/// 数据层 · 可扩展性地基的测试。
///
/// 这一组守的不是某个功能，而是三条「以后加类目 / 加 freespace 时不用推倒
/// 重来」的承诺：
///   1) 类目能在运行期按字符串 id 查回中文名，认不出的 id 不崩；
///   2) 库文件按 version 一步步迁移，缺环和「未来版本」都明确报错；
///   3) 类目还没定型的笔记有地方放，往返不丢 data 里的任意嵌套结构。
///
/// 第 3 条尤其容易退化：data 是 Map<String, dynamic>，一旦有人在中间某层
/// 做了 cast 或 toJson 时漏掉嵌套，测试不覆盖就会静默丢数据 —— 而这类丢失
/// 只会在用户重开软件之后才被发现。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

void main() {
  group('类目注册表', () {
    test('7 个摘录类型都能按 id 查回同一个中文名', () {
      const Map<MarkupKind, String> expected = <MarkupKind, String>{
        MarkupKind.highlight: '高亮摘录',
        MarkupKind.underline: '下划线圈注',
        MarkupKind.wavy: '波浪线圈注',
        MarkupKind.strike: '删除线',
        MarkupKind.boxComment: '方框批注',
        MarkupKind.imageExcerpt: '图片摘录',
        MarkupKind.ink: '手写墨迹',
      };

      // 用 enum 遍历而不是硬编码 7 次查表：以后往 enum 里加了值却忘了注册，
      // 这条会直接红，而不是等界面上出现一个空白名字。
      for (final MarkupKind k in MarkupKind.values) {
        final NoteKind? found = noteKinds.byId(k.name);
        expect(found, isNotNull, reason: '类目 ${k.name} 没注册');
        expect(found!.label, expected[k], reason: '${k.name} 的中文名与界面不一致');
      }
      expect(MarkupKind.values.length, expected.length);
    });

    test('6 个子块类型都能按 id 查回同一个中文名', () {
      const Map<MarkupBlockKind, String> expected = <MarkupBlockKind, String>{
        MarkupBlockKind.text: '正文',
        MarkupBlockKind.heading: '小标题',
        MarkupBlockKind.quote: '引用',
        MarkupBlockKind.listItem: '列表项',
        MarkupBlockKind.image: '图片',
        MarkupBlockKind.formula: '公式',
      };

      for (final MarkupBlockKind k in MarkupBlockKind.values) {
        final NoteKind? found = noteKinds.byId(k.name);
        expect(found, isNotNull, reason: '类目 ${k.name} 没注册');
        expect(found!.label, expected[k]);
      }
      expect(MarkupBlockKind.values.length, expected.length);
    });

    test('未注册的 id：byId 返回 null，fallbackKind 给占位且不抛', () {
      // 场景是「新版软件写了 flashcard，老版软件打开」：老版绝不能崩，
      // 只能把它显示成未知类目，同时把 id 原样留着。
      expect(noteKinds.byId('flashcard'), isNull);
      expect(noteKinds.contains('flashcard'), isFalse);

      final NoteKind placeholder = fallbackKind('flashcard');
      expect(placeholder.id, 'flashcard');
      expect(placeholder.label, contains('flashcard'));
      expect(placeholder.label, contains('未知'));
    });

    test('fallbackKind 对已注册的 id 原样返回注册的那一条', () {
      final NoteKind k = fallbackKind('ink');
      expect(k.id, 'ink');
      expect(k.label, '手写墨迹');
      expect(k, isNot(isA<UnknownNoteKind>()));
    });
  });

  group('迁移链', () {
    test('按版本升序一步步跑，版本号由 runner 统一盖戳', () {
      final List<String> ran = <String>[];
      final MigrationRunner runner = MigrationRunner(targetVersion: 5)
        ..add(1, (Map<String, dynamic> j) {
          ran.add('1');
          return j;
        })
        ..add(2, (Map<String, dynamic> j) {
          ran.add('2');
          return j;
        })
        ..add(3, (Map<String, dynamic> j) {
          ran.add('3');
          return j;
        })
        ..add(4, (Map<String, dynamic> j) {
          ran.add('4');
          return j;
        });

      // 故意让迁移函数**不**改 version：runner 必须自己推进，否则死循环。
      final Map<String, dynamic> out = runner.run(<String, dynamic>{'version': 1});
      expect(ran, <String>['1', '2', '3', '4']);
      expect(out['version'], 5);
      expect(runner.steps, <int>[1, 2, 3, 4]);
    });

    test('迁移不改调用方传进来的那份 JSON', () {
      final MigrationRunner runner = MigrationRunner(targetVersion: 2)
        ..add(1, (Map<String, dynamic> j) => <String, dynamic>{...j, 'added': true});
      final Map<String, dynamic> original = <String, dynamic>{'version': 1};

      final Map<String, dynamic> out = runner.run(original);
      expect(out['added'], isTrue);
      // 失败时要靠这份原始 JSON 去改名留证，所以它必须没被就地改过。
      expect(original.containsKey('added'), isFalse);
      expect(original['version'], 1);
    });

    test('缺一步迁移：报错点名缺的是哪一版，不猜着解析', () {
      final MigrationRunner runner = MigrationRunner(targetVersion: 5)
        ..add(1, (Map<String, dynamic> j) => j)
        ..add(3, (Map<String, dynamic> j) => j);

      expect(
        () => runner.run(<String, dynamic>{'version': 1}),
        throwsA(
          isA<LibraryFormatException>().having(
            (LibraryFormatException e) => e.message,
            'message',
            // 只注册了 1 与 3：v1→v2 能跑，跑到 v2 之后缺「到 v3」那一步。
            contains('缺 v3'),
          ),
        ),
      );
    });

    test('文件版本高于当前代码：明确报错，不按老格式硬解', () {
      expect(
        () => libraryMigrations.run(<String, dynamic>{'version': kLibraryFormatVersion + 1}),
        throwsA(
          isA<LibraryFormatException>().having(
            (LibraryFormatException e) => e.message,
            'message',
            contains('v${kLibraryFormatVersion + 1}'),
          ),
        ),
      );
    });

    test('伪造的 v3 老文件能正常迁移到当前版本', () {
      // 只留必填字段的 v3 文件：迁移链 3→4→5 都是补可选字段 / 补空列表，
      // 所以它能读成一个空库而不是报错。
      final Library lib = LibraryCodec.decode(<String, dynamic>{
        'version': 3,
        'books': <dynamic>[],
        'notebooks': <dynamic>[],
        'folders': <dynamic>[],
        'tags': <dynamic>[],
      });
      expect(lib.books, isEmpty);
      expect(lib.records, isEmpty);
    });

    test('没有 version 字段的库按 v1 处理，走完整条链', () {
      final Library lib = LibraryCodec.decode(<String, dynamic>{});
      expect(lib.books, isEmpty);
      expect(lib.records, isEmpty);
    });
  });

  group('通用记录', () {
    test('往返后 data 里的嵌套结构一点不丢', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final GenericNoteRecord rec = svc.addRecord(
        'flashcard',
        title: '什么是机会成本',
        body: '放弃的最高价值选项',
        data: <String, dynamic>{
          'front': '机会成本',
          'back': '放弃的最高价值选项',
          'tags': <String>['经济学', '基础'],
          'review': <String, dynamic>{
            'ease': 2.5,
            'due': '2026-01-01',
            'history': <int>[1, 2, 3],
          },
        },
      );

      final Map<String, dynamic> encoded = LibraryCodec.encode(lib);
      final Library back = LibraryCodec.decode(
        jsonDecode(jsonEncode(encoded)) as Map<String, dynamic>,
      );

      expect(back.records.length, 1);
      final GenericNoteRecord r = back.records.single;
      expect(r.id, rec.id);
      expect(r.kind, 'flashcard');
      expect(r.title, '什么是机会成本');
      expect(r.body, '放弃的最高价值选项');
      // 嵌套两层 + 列表：cast 只做一层浅转换，这里钉住「嵌套原样保留」。
      expect(r.data['tags'], <String>['经济学', '基础']);
      final Map<String, dynamic> review =
          (r.data['review'] as Map<dynamic, dynamic>).cast<String, dynamic>();
      expect(review['ease'], 2.5);
      expect(review['due'], '2026-01-01');
      expect(review['history'], <int>[1, 2, 3]);
    });

    test('addRecord / recordById / removeRecord，删除可重复调用', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final GenericNoteRecord rec = svc.addRecord('freespace');

      expect(svc.recordById(rec.id), same(rec));
      expect(lib.recordById(rec.id), same(rec));

      expect(svc.removeRecord(rec.id), isTrue);
      expect(svc.recordById(rec.id), isNull);
      // 界面上连点两下删除很容易发生，第二次必须只是返回 false。
      expect(svc.removeRecord(rec.id), isFalse);
    });

    test('addRecord 拷一份 data：改调用方手里的 map 不会改到库里', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final Map<String, dynamic> mine = <String, dynamic>{'k': 1};
      final GenericNoteRecord rec = svc.addRecord('flashcard', data: mine);

      mine['k'] = 2;
      expect(rec.data['k'], 1);
    });

    test('记录的 id 会喂进 id 生成器，重开不会撞 id', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      final GenericNoteRecord first = svc.addRecord('flashcard');

      // 模拟「存盘 → 重开软件」：同一份库重新包一个 service。
      final LibraryService reopened = LibraryService(lib);
      final GenericNoteRecord second = reopened.addRecord('flashcard');
      expect(second.id, isNot(first.id));
    });
  });

  group('版本号', () {
    test('有记录时 encode 的 version 是 6', () {
      final Library lib = Library();
      final LibraryService svc = LibraryService(lib);
      svc.addRecord('flashcard', title: 'x');

      final Map<String, dynamic> json = LibraryCodec.encode(lib);
      expect(json['version'], 6);
      expect(json['version'], LibraryCodec.formatVersion);
      expect((json['records'] as List<dynamic>).length, 1);
    });

    test('旧 version=4 文件读进来 records 是空列表，不是 null', () {
      final Library lib = LibraryCodec.decode(<String, dynamic>{
        'version': 4,
        'books': <dynamic>[],
        'notebooks': <dynamic>[],
        'folders': <dynamic>[],
        'tags': <dynamic>[],
      });
      expect(lib.records, isEmpty);
    });
  });
}
