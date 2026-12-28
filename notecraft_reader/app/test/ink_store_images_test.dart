// B4a：InkCodec 的 images 旁挂通道 + InkStore 的 `imgs` 键。
//
// 只测持久化这一层（编码 / 落盘 / 读回 / 兼容）；绘制与插入工具属后续切片。
// 最关键的一条是「旧书照常打开」：老存档没有 imgs 键，必须原样读得动。
import 'dart:convert';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/ink/ink_store.dart';
import 'package:notecraft/reader/notes/notes_store.dart' show inkStorageKey;
import 'package:notecraft/reader/tools/ink_model.dart';

/// 内存键值后端（与 ink_store_test.dart 同一形状，本文件自带一份免得互依赖）。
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

FreehandStroke free(int pane, int? page) => FreehandStroke(
      tool: InkTool.pen,
      pane: pane,
      page: page,
      points: <Offset>[const Offset(0, 0), const Offset(10, 4)],
    );

ImageElement elem({
  int pane = 1,
  int page = 0,
  String bookKey = 'bk-A',
  Rect rect = const Rect.fromLTWH(12.34, 56.78, 100.5, 75.25),
  String relPath = 'images/a.png',
  Size px = const Size(800, 600),
}) =>
    ImageElement(
      pane: pane,
      page: page,
      bookKey: bookKey,
      rect: rect,
      relPath: relPath,
      px: px,
    );

/// 逐字段比较（ImageElement 有 ==，但值相等不告诉你哪个字段错了 —— 落盘回归要能定位）。
void expectSameImage(ImageElement a, ImageElement b, {String reason = ''}) {
  final String r = reason.isEmpty ? '' : '（$reason）';
  expect(a.pane, b.pane, reason: 'pane$r');
  expect(a.page, b.page, reason: 'page$r');
  expect(a.bookKey, b.bookKey, reason: 'bookKey$r');
  expect(a.relPath, b.relPath, reason: 'relPath$r');
  expect(a.px, b.px, reason: 'px$r');
  expect(a.rect.left, b.rect.left, reason: 'rect.l$r');
  expect(a.rect.top, b.rect.top, reason: 'rect.t$r');
  expect(a.rect.width, b.rect.width, reason: 'rect.w$r');
  expect(a.rect.height, b.rect.height, reason: 'rect.h$r');
}

void main() {
  group('InkCodec.encodeImages / decodeImages', () {
    test('空表 → 空表；round-trip 逐字段等价', () {
      expect(InkCodec.encodeImages(const <ImageElement>[]), isEmpty);
      expect(InkCodec.decodeImages(const <Object?>[]), isEmpty);

      final List<ImageElement> src = <ImageElement>[
        elem(),
        elem(
          pane: 2,
          page: 7,
          bookKey: 'bk-B',
          rect: const Rect.fromLTWH(-3.21, 0, 200.99, 1.01),
          relPath: 'sub/dir/pic 1.jpeg',
          px: const Size(1024, 768),
        ),
      ];
      final List<ImageElement> back =
          InkCodec.decodeImages(InkCodec.encodeImages(src));
      expect(back.length, src.length);
      for (int i = 0; i < src.length; i++) {
        expectSameImage(back[i], src[i], reason: '第 $i 条');
      }
    });

    test('map 形状 = encodeImageElement 原样，键名一个都不改', () {
      final ImageElement e = elem();
      final Map<String, Object?> direct = encodeImageElement(e);
      final List<Map<String, Object?>> via =
          InkCodec.encodeImages(<ImageElement>[e]);
      expect(via.length, 1);
      expect(via[0], direct);
      // 身份三键确实在 map 里（InkCodec 场景没有外部容器权威）。
      expect(direct.containsKey('pn'), isTrue);
      expect(direct.containsKey('pg'), isTrue);
      expect(direct.containsKey('bk'), isTrue);
      expect(direct['rp'], e.relPath);
      expect(direct['r'], <int>[1234, 5678, 10050, 7525]); // ×100 量化
      expect(direct['px'], <int>[800, 600]);
    });

    test('量化透传：InkCodec 这层不再二次缩放，0.01pt 原样回来', () {
      final ImageElement e =
          elem(rect: const Rect.fromLTWH(0.01, 0.99, 123.45, 0.01));
      final Map<String, Object?> m = InkCodec.encodeImages(<ImageElement>[e])[0];
      expect(m['r'], <int>[1, 99, 12345, 1]);
      expectSameImage(InkCodec.decodeImages(<Object?>[m])[0], e);
    });

    test('坏一条只跳一条（与 decodeStroke 同规矩）', () {
      final List<Object?> raw = <Object?>[
        encodeImageElement(elem(page: 0)),
        'not a map',
        <String, Object?>{'v': 99},
        <String, Object?>{...encodeImageElement(elem(page: 1)), 'pn': 0},
        <String, Object?>{...encodeImageElement(elem(page: 2)), 'pg': -1},
        <String, Object?>{...encodeImageElement(elem(page: 3)), 'bk': 42},
        <String, Object?>{...encodeImageElement(elem(page: 4)), 'rp': ''},
        encodeImageElement(elem(page: 5)),
      ];
      final List<ImageElement> out = InkCodec.decodeImages(raw);
      expect(out.length, 2, reason: '只有首尾两条合法');
      expect(out[0].page, 0);
      expect(out[1].page, 5);
    });

    test('imgs 为 null / 非表 ⟹ 空表，不抛', () {
      expect(InkCodec.decodeImages(null), isEmpty);
      expect(InkCodec.decodeImages(<String, Object?>{}), isEmpty);
      expect(InkCodec.decodeImages('x'), isEmpty);
      expect(InkCodec.decodeImages(3), isEmpty);
    });
  });

  group('encodePages 顶层 imgs', () {
    test('无插图 ⟹ 根本没有 imgs 键（老存档字节形状不变）', () {
      final Map<String, Object?> j = InkCodec.encodePages(<Stroke>[free(1, 0)]);
      expect(j.containsKey('imgs'), isFalse);
    });

    test('有插图 ⟹ imgs 数组，笔迹分组不受影响', () {
      final Map<String, Object?> j = InkCodec.encodePages(
        <Stroke>[free(1, 0), free(1, 2)],
        images: <ImageElement>[elem(), elem(page: 2)],
      );
      expect(j['imgs'], isA<List<Object?>>());
      expect((j['imgs']! as List).length, 2);
      expect((j['pages']! as Map).keys.toList()..sort(), <String>['0', '2']);
      final List<ImageElement> back = InkCodec.decodeImages(j['imgs']);
      expect(back.map((ImageElement e) => e.page).toList(), <int>[0, 2]);
    });
  });

  group('InkStore：save / loadImages 往返', () {
    test('存两页墨 + 两条插图，读回各自完好', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      final List<ImageElement> images =
          <ImageElement>[elem(page: 0), elem(page: 1)];
      await store.save('b1', <Stroke>[free(1, 0), free(1, 1)], images: images);

      expect(await store.load('b1'), hasLength(2));
      final List<ImageElement> iBack = await store.loadImages('b1');
      expect(iBack.length, images.length);
      for (int i = 0; i < images.length; i++) {
        expectSameImage(iBack[i], images[i], reason: '第 $i 条');
      }
    });

    test('不传 images（默认 const []）⟹ 写出的 JSON 里没有 imgs', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      await store.save('b2', <Stroke>[free(1, 3)]);
      expect(kv.data[inkStorageKey('b2')]!.contains('imgs'), isFalse);
      expect(await store.loadImages('b2'), isEmpty);
    });

    test('清空插图：再次 save 不传 images ⟹ 读回空表（不留旧影子）', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      await store.save('b3', <Stroke>[free(1, 0)],
          images: <ImageElement>[elem()]);
      expect(await store.loadImages('b3'), hasLength(1));
      await store.save('b3', <Stroke>[free(1, 0)]);
      expect(await store.loadImages('b3'), isEmpty);
    });

    test('没存过这本书 ⟹ 空表（不是 null、不抛）', () async {
      final InkStore store = InkStore(MemoryInkKv());
      expect(await store.loadImages('nope'), isEmpty);
    });
  });

  group('旧格式兼容（必须钉死：旧书照常打开）', () {
    /// 手工构造的最小**旧格式** v2 存档：有 pages、**没有 imgs**。
    String legacyJson() => jsonEncode(<String, Object?>{
          'v': 2,
          'pages': <String, Object?>{
            '0': <Object?>[InkCodec.encodeStroke(free(1, 0))],
            '2': <Object?>[InkCodec.encodeStroke(free(1, 2))],
          },
        });

    test('v2 旧存档（无 imgs）：笔迹完好 + images 空', () async {
      final MemoryInkKv kv = MemoryInkKv();
      kv.data[inkStorageKey('old')] = legacyJson();
      final InkStore store = InkStore(kv);
      final List<Stroke> strokes = await store.load('old');
      expect(strokes, hasLength(2));
      expect(strokes.map((Stroke s) => s.page).toList(), <int>[0, 2]);
      expect(strokes.every((Stroke s) => s.bookKey == 'old'), isTrue,
          reason: '读盘即认书这条老语义不许变');
      expect(await store.loadImages('old'), isEmpty);
      // 旧书**不因为读了一次就被改写**：loadImages 只读不写。
      expect(kv.writeCount, 0);
    });

    test('imgs 显式为 null / 空表 / 全是坏条目 / 是 map ⟹ 笔迹照常、插图空表', () async {
      for (final Object? imgsVal in <Object?>[
        null,
        <Object?>[],
        <Object?>['x', 1, <String, Object?>{}],
        <String, Object?>{'a': 1},
      ]) {
        final MemoryInkKv kv = MemoryInkKv();
        final Map<String, Object?> j =
            InkCodec.encodePages(<Stroke>[free(1, 0)]);
        j['imgs'] = imgsVal;
        kv.data[inkStorageKey('m')] = jsonEncode(j);
        final InkStore store = InkStore(kv);
        expect(await store.load('m'), hasLength(1),
            reason: 'imgs=$imgsVal 不许影响笔迹');
        expect(await store.loadImages('m'), isEmpty,
            reason: 'imgs=$imgsVal ⟹ 空表');
      }
    });

    test('半坏存档：好条目留下、坏条目跳过，整本照读', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final Map<String, Object?> j = InkCodec.encodePages(
        <Stroke>[free(1, 0)],
        images: <ImageElement>[elem()],
      );
      (j['imgs']! as List<Object?>).insert(0, <String, Object?>{'v': 1, 'rp': 7});
      kv.data[inkStorageKey('h')] = jsonEncode(j);
      final InkStore store = InkStore(kv);
      expect(await store.load('h'), hasLength(1));
      final List<ImageElement> back = await store.loadImages('h');
      expect(back, hasLength(1));
      expectSameImage(back[0], elem());
    });

    test('v1 旧存档（无 imgs）：插图读空表，不炸', () async {
      final MemoryInkKv kv = MemoryInkKv();
      kv.data[inkStorageKey('v1')] = jsonEncode(<String, Object?>{
        'v': 1,
        'pages': <String, Object?>{
          '1': <Object?>[InkCodec.encodeStroke(free(1, 1))],
        },
      });
      final InkStore store = InkStore(kv);
      expect(await store.load('v1'), hasLength(1));
      expect(await store.loadImages('v1'), isEmpty);
    });

    test('存档被写坏（截断 JSON）：loadImages 返回空表、不抛、不写备份', () async {
      final MemoryInkKv kv = MemoryInkKv();
      kv.data[inkStorageKey('bad')] = '{"v":2,"pages":';
      final InkStore store = InkStore(kv);
      expect(await store.loadImages('bad'), isEmpty);
      expect(kv.writeCount, 0, reason: '备份是 load 的职责，同一个键不许备份两次');
      // load() 才是负责备份的那一条通道。
      expect(await store.load('bad'), isEmpty);
      expect(kv.data.keys.where((String k) => k.endsWith('.broken')).length, 1);
    });
  });
}
