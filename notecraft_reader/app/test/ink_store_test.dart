// 墨迹落盘与载入单测：编解码往返、三条硬规则（不写死颜色 / 无压感 / 无页号不进分组）、
// 坏数据只丢一条、按页分组，以及 InkController.hydrate 的栈语义。
//
// 为什么不走 SharedPreferences：flutter test 里没有它的平台实现，直接用一行都跑不动。
// 所以本文件自己实现一个内存键值后端（不带任何 pubspec 依赖），落盘那条链整条照跑。
import 'dart:convert';
import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/ink_layer.dart';
import 'package:notecraft/reader/ink/ink_store.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 内存键值后端（测试专用）。
///
/// 除了当后端，它还兼职「看落盘现场」：[data] 能看到真实写下去的键与原文，
/// [writeCount] 能钉住「该写时写了、不该写时一个字都没写」。
class MemoryInkKv implements InkKv {
  final Map<String, String> data = <String, String>{};

  int writeCount = 0;

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
    writeCount++;
  }

  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }
}

FreehandStroke freehand(
  List<Offset> points, {
  int pane = 1,
  int? page,
  InkTool tool = InkTool.pen,
  Color? color,
  double? width,
  List<double>? pressures,
}) =>
    FreehandStroke(
      tool: tool,
      pane: pane,
      page: page,
      color: color,
      width: width,
      pressures: pressures,
      points: points,
    );

ShapeStroke rect(Offset a, Offset b, {int pane = 1, int? page}) =>
    ShapeStroke(tool: InkTool.rect, pane: pane, page: page, start: a, end: b);

/// 逐字段比较两条笔迹（点逐点、压力逐项）。
///
/// 为什么不直接用 ==：笔迹是值语义的数据，但模型层刻意没实现 ==（它按身份进
/// 撤销栈，值相等会让「同一位置画两条」变成一条），所以比较只能手写。
void expectSameStroke(Stroke actual, Stroke expected, {String reason = ''}) {
  final String r = reason.isEmpty ? '' : '（$reason）';
  expect(actual.runtimeType, expected.runtimeType, reason: r);
  expect(actual.tool, expected.tool, reason: r);
  expect(actual.pane, expected.pane, reason: r);
  expect(actual.page, expected.page, reason: r);
  expect(actual.color, expected.color, reason: r);
  expect(actual.width, expected.width, reason: r);
  expect(actual.pressures, expected.pressures, reason: r);
  expect(actual.points.length, expected.points.length, reason: r);
  for (int i = 0; i < expected.points.length; i++) {
    expect(actual.points[i].dx, expected.points[i].dx, reason: '第 $i 点 x$r');
    expect(actual.points[i].dy, expected.points[i].dy, reason: '第 $i 点 y$r');
  }
}

void main() {
  group('编解码', () {
    test('往返等价：自由折线（压力 / 颜色 / 线宽 / 页号）与两点形状', () {
      final FreehandStroke free = freehand(
        <Offset>[
          const Offset(1.25, 2.5),
          const Offset(-3.5, 4.75),
          const Offset(6, 7),
        ],
        tool: InkTool.highlighter,
        pane: 2,
        page: 7,
        color: const Color(0x80FFD54F),
        width: 3.5,
        pressures: <double>[0.2, 0.5, 1],
      );
      final ShapeStroke shape =
          rect(const Offset(10, 20), const Offset(30, 40), page: 7);

      // 走一遍真正的落盘文本（jsonEncode / jsonDecode），别只比对内存里的 map。
      final String wire =
          jsonEncode(InkCodec.encodePages(<Stroke>[free, shape]));
      final List<Stroke> back = InkCodec.decodePages(jsonDecode(wire));

      expect(back.length, 2);
      expectSameStroke(back[0], free, reason: '自由折线');
      expectSameStroke(back[1], shape, reason: '两点形状');
      expect(back[0], isA<FreehandStroke>());
      expect(back[1], isA<ShapeStroke>());

      // 键名是存档契约的一部分（别的版本 / 别的语言要读得懂）。
      final Map<String, Object?> freeJson = InkCodec.encodeStroke(free);
      expect(freeJson['t'], 'highlighter');
      expect(freeJson['k'], InkCodec.kindFree);
      expect(freeJson['pn'], 2);
      expect(freeJson['pg'], 7);
      expect(freeJson['w'], 3.5);
      expect(InkCodec.encodeStroke(shape)['k'], InkCodec.kindShape);
    });

    test('跟随主题的笔迹不写死颜色：JSON 里没有 c，解码回来仍是 null', () {
      final FreehandStroke s = freehand(
        <Offset>[const Offset(1, 1), const Offset(2, 2)],
        page: 0,
      );
      final Map<String, Object?> json = InkCodec.encodeStroke(s);

      expect(json.containsKey('c'), isFalse, reason: 'null 颜色不许写 c');
      // 整个落盘文本里也不许出现 c 这个键（写死颜色 = 切主题不变色）。
      expect(jsonEncode(json).contains('"c"'), isFalse);

      final List<Stroke> back =
          InkCodec.decodePages(jsonDecode(jsonEncode(InkCodec.encodePages(<Stroke>[s]))));
      expect(back.single.color, isNull);
      expectSameStroke(back.single, s);
    });

    test('无压感：点只有 [x, y]，解码后 pressures 仍是 null（不能变成全 1）', () {
      final FreehandStroke s = freehand(
        <Offset>[const Offset(1, 2), const Offset(3, 4)],
        page: 0,
      );
      final Map<String, Object?> json = InkCodec.encodeStroke(s);
      final List<Object?> pts = json['pts']! as List<Object?>;
      for (final Object? p in pts) {
        expect((p! as List<Object?>).length, 2, reason: '没有压感就不许写第三个数');
      }

      final Stroke back =
          InkCodec.decodePages(jsonDecode(jsonEncode(InkCodec.encodePages(<Stroke>[s])))).single;
      expect(back.pressures, isNull,
          reason: 'null 与「全 1.0」必须分开：绘制要能走同一条老路');

      // 压力与点数不等 → 一项都不写，解码回来也是 null（半个列表只能靠猜）。
      final FreehandStroke uneven = freehand(
        <Offset>[const Offset(1, 1), const Offset(2, 2), const Offset(3, 3)],
        page: 0,
        pressures: <double>[0.5],
      );
      final List<Object?> unevenPts =
          InkCodec.encodeStroke(uneven)['pts']! as List<Object?>;
      for (final Object? p in unevenPts) {
        expect((p! as List<Object?>).length, 2, reason: '长度不等就一个压力都不写');
      }
      final Stroke unevenBack = InkCodec
          .decodePages(jsonDecode(jsonEncode(InkCodec.encodePages(<Stroke>[uneven]))))
          .single;
      expect(unevenBack.pressures, isNull);
      expect(unevenBack.points.length, 3, reason: '点本身要保住');
    });

    test('坏数据只丢那一条，同页其它笔迹还在', () {
      final FreehandStroke good = freehand(
        <Offset>[const Offset(1, 1), const Offset(2, 2)],
        page: 0,
      );
      final List<Object?> bad = <Object?>[
        <String, Object?>{
          't': 'scribble', // 未知工具名
          'k': 'free',
          'pn': 1,
          'pts': <Object?>[
            <num>[1, 2],
            <num>[3, 4],
          ],
        },
        <String, Object?>{
          't': 'pen',
          'k': 'free',
          'pn': 1,
          'pts': <Object?>[
            <num>[1, 2], // 只有一个点
          ],
        },
        <String, Object?>{'t': 'pen', 'k': 'blob', 'pn': 1, 'pts': <Object?>[]},
        <String, Object?>{
          't': 'pen', // 标成 shape，可 pen 不是两点形状
          'k': 'shape',
          'pn': 1,
          'pts': <Object?>[
            <num>[1, 2],
            <num>[3, 4],
          ],
        },
        <String, Object?>{
          't': 'pen',
          'k': 'free',
          'pn': 0, // 窗格号 1 基
          'pts': <Object?>[
            <num>[1, 2],
            <num>[3, 4],
          ],
        },
        <String, Object?>{'t': 'pen', 'k': 'free', 'pn': 1, 'pts': 'nope'},
        'not a stroke',
      ];
      for (int i = 0; i < bad.length; i++) {
        expect(InkCodec.decodeStroke(bad[i]), isNull, reason: '第 $i 条坏数据应被跳过');
      }

      final Map<String, Object?> json = <String, Object?>{
        'v': 1,
        'pages': <String, Object?>{
          '0': <Object?>[InkCodec.encodeStroke(good), ...bad],
        },
      };
      final List<Stroke> back = InkCodec.decodePages(jsonDecode(jsonEncode(json)));
      expect(back.length, 1, reason: '坏数据只丢自己，不废整页');
      expectSameStroke(back.single, good);
    });

    test('按页分组：键是 "0"/"1"/"2"，没有页号的笔迹不进任何一页', () {
      final List<Stroke> strokes = <Stroke>[
        freehand(<Offset>[const Offset(1, 1), const Offset(2, 2)], page: 0),
        freehand(<Offset>[const Offset(3, 3), const Offset(4, 4)], page: 1),
        rect(const Offset(5, 5), const Offset(6, 6), page: 2),
        // 连续流 / PDF 那条路的墨：没有页号，pane 已经说清它在哪。
        freehand(<Offset>[const Offset(7, 7), const Offset(8, 8)],
            pane: 9, page: null),
      ];
      final Map<String, Object?> json = InkCodec.encodePages(strokes);
      expect(json['v'], InkCodec.version);
      final Map<String, Object?> pages = json['pages']! as Map<String, Object?>;
      expect(pages.keys.toList(), <String>['0', '1', '2']);
      expect((pages['0']! as List<Object?>).length, 1);
      expect((pages['1']! as List<Object?>).length, 1);
      expect((pages['2']! as List<Object?>).length, 1);

      final List<Stroke> back = InkCodec.decodePages(jsonDecode(jsonEncode(json)));
      expect(back.length, 3, reason: '没有页号的那条不该被塞进某一页');
      expect(back.every((Stroke s) => s.page != null), isTrue);
      expect(back.any((Stroke s) => s.pane == 9), isFalse);
    });
  });

  group('InkHistory 基线（hydrate 的底座）', () {
    test('resetTo：整批替换，两套栈都清空', () {
      final InkHistory h = InkHistory();
      h.push(freehand(<Offset>[Offset.zero, const Offset(1, 1)]));
      h.push(freehand(<Offset>[Offset.zero, const Offset(2, 2)]));
      h.undo();
      expect(h.canUndo, isTrue);
      expect(h.canRedo, isTrue);

      final Stroke a = freehand(<Offset>[const Offset(5, 5), const Offset(6, 6)]);
      final Stroke b = rect(const Offset(7, 7), const Offset(8, 8));
      h.resetTo(<Stroke>[a, b]);

      expect(h.strokeCount, 2);
      expect(h.strokes[0], same(a));
      expect(h.strokes[1], same(b));
      expect(h.canUndo, isFalse, reason: '载入不该是一条可撤销的历史');
      expect(h.canRedo, isFalse);

      // 基线之后画的一笔照旧可撤可重做。
      final Stroke c = freehand(<Offset>[const Offset(9, 9), const Offset(10, 10)]);
      h.push(c);
      expect(h.canUndo, isTrue);
      h.undo();
      expect(h.strokeCount, 2, reason: '撤销只能撤掉基线之后的那一步');
      expect(h.canRedo, isTrue);
      h.redo();
      expect(h.strokeCount, 3);
    });

    test('resetTo 之后 clear() 也能清干净（基线不是不可动的）', () {
      final InkHistory h = InkHistory();
      final Stroke a = freehand(<Offset>[const Offset(5, 5), const Offset(6, 6)]);
      final Stroke b = rect(const Offset(7, 7), const Offset(8, 8));
      h.resetTo(<Stroke>[a, b]);
      final InkStep? step = h.erase(h.strokes);
      expect(step, isNotNull, reason: '整批擦除必须真的擦掉基线');
      expect(h.strokeCount, 0);
      h.undo();
      expect(step, isNotNull);
      h.restoreErased(step!);
      expect(h.strokeCount, 2, reason: '撤销一次擦除要把两条原样还回来');
      expect(h.strokes[0], same(a));
      expect(h.strokes[1], same(b));
      expect(h.canUndo, isFalse, reason: '还回来的仍是基线，不该变成可撤销的历史');
    });
  });

  group('InkController.hydrate', () {
    test('整批替换内容，两套栈清空（载入不可撤销）', () {
      final InkController c = InkController();
      c.commit(freehand(<Offset>[Offset.zero, const Offset(1, 1)]));
      c.commit(rect(const Offset(2, 2), const Offset(3, 3)));
      c.undo();
      expect(c.canUndo, isTrue);
      expect(c.canRedo, isTrue);

      int notified = 0;
      c.addListener(() => notified++);

      final List<Stroke> loaded = <Stroke>[
        freehand(<Offset>[const Offset(1, 1), const Offset(2, 2)], page: 0),
        freehand(<Offset>[const Offset(3, 3), const Offset(4, 4)], page: 0),
        rect(const Offset(5, 5), const Offset(6, 6), page: 1),
      ];
      c.hydrate(loaded);

      expect(notified, 1, reason: '载入要通知一次，绘制层才知道重画');
      expect(c.strokeCount, 3);
      expect(c.strokes.length, 3);
      for (int i = 0; i < loaded.length; i++) {
        expectSameStroke(c.strokes[i], loaded[i], reason: '第 $i 条');
      }
      expect(c.canUndo, isFalse, reason: '打开一本书不该能撤销回「载入」');
      expect(c.canRedo, isFalse);
    });

    test('载入之后画的一笔照旧可撤可重做，clear() 也还能撤回来', () {
      final InkController c = InkController();
      final Stroke a = freehand(<Offset>[const Offset(1, 1), const Offset(2, 2)], page: 0);
      final Stroke b = rect(const Offset(3, 3), const Offset(4, 4), page: 0);
      c.hydrate(<Stroke>[a, b]);

      c.commit(freehand(<Offset>[const Offset(5, 5), const Offset(6, 6)], page: 0));
      expect(c.strokeCount, 3);
      expect(c.canUndo, isTrue, reason: '载入后画的一笔是普通编辑');

      c.undo();
      expect(c.strokeCount, 2);
      expect(c.canRedo, isTrue);
      c.redo();
      expect(c.strokeCount, 3);

      // clear() 是一次可撤销的编辑：清空之后撤销要把载入的墨也还回来。
      c.clear();
      expect(c.strokeCount, 0);
      c.undo();
      expect(c.strokeCount, 3);
      expect(c.strokes.first, same(a));
      expect(c.canUndo, isTrue,
          reason: '撤销一次擦除把当时的结构原样还原：基线回基线，那一笔回撤销栈');

      // 再撤一步只撤掉那一笔 —— 基线（载入的墨）不动，也不可撤。
      c.undo();
      expect(c.strokeCount, 2);
      expect(c.strokes.first, same(a));
      expect(c.canUndo, isFalse, reason: '还回来的基线不是可撤销的历史');

      // reset() 才是「忘掉这本书」，不可撤。
      c.reset();
      expect(c.strokeCount, 0);
      expect(c.canUndo, isFalse);
      expect(c.canRedo, isFalse);
    });

    test('hydrate 空表 = 清空（打开一本没有墨的书）', () {
      final InkController c = InkController();
      c.commit(freehand(<Offset>[Offset.zero, const Offset(1, 1)]));
      c.hydrate(const <Stroke>[]);
      expect(c.strokeCount, 0);
      expect(c.canUndo, isFalse);
      expect(c.canRedo, isFalse);
    });
  });

  group('InkStore 落盘', () {
    test('save → load 往返等价，且按书隔离（一本书一个键）', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      final List<Stroke> strokes = <Stroke>[
        freehand(
          <Offset>[const Offset(1, 2), const Offset(3, 4), const Offset(5, 6)],
          pane: 2,
          page: 0,
          tool: InkTool.highlighter,
          color: const Color(0xFF2196F3),
          width: 2.5,
          pressures: <double>[0.1, 0.6, 1],
        ),
        rect(const Offset(10, 10), const Offset(20, 20), page: 0),
        freehand(<Offset>[const Offset(7, 7), const Offset(8, 8)], page: 3),
      ];

      await store.save('fogg', strokes);
      expect(kv.writeCount, 1);
      expect(kv.data.keys.toList(), <String>['notecraft.ink.v1.fogg'],
          reason: '键规则来自 notes_store.inkStorageKey');

      final List<Stroke> back = await store.load('fogg');
      expect(back.length, 3);
      expectSameStroke(back[0], strokes[0], reason: '带压力的自由折线');
      expectSameStroke(back[1], strokes[1], reason: '两点形状');
      expectSameStroke(back[2], strokes[2], reason: '第 3 页那条');

      expect(await store.load('another-book'), isEmpty,
          reason: '不同的书不许串味');

      await store.clear('fogg');
      expect(kv.data, isEmpty);
      expect(await store.load('fogg'), isEmpty);
    });

    test('读坏：原文备份到 .broken 键，返回空表（绝不静默覆盖）', () async {
      final MemoryInkKv kv = MemoryInkKv();
      kv.data['notecraft.ink.v1.fogg'] = '{not json';
      final InkStore store = InkStore(kv);

      expect(await store.load('fogg'), isEmpty);
      expect(kv.data['notecraft.ink.v1.fogg.broken'], '{not json',
          reason: '坏档要留证据，否则这个 bug 永远查不出来');
      expect(kv.data['notecraft.ink.v1.fogg'], '{not json',
          reason: 'load 本身不该改动主键');
    });

    test('save 空集 = 写一份空存档（清空后重开不许回魂）', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      await store.save('fogg', <Stroke>[
        freehand(<Offset>[Offset.zero, const Offset(1, 1)], page: 0),
      ]);
      await store.save('fogg', const <Stroke>[]);
      expect(await store.load('fogg'), isEmpty);
      expect(kv.data.containsKey('notecraft.ink.v1.fogg'), isTrue,
          reason: '空存档要留下来，别让上一次的墨盖回来');
    });
  });
}
