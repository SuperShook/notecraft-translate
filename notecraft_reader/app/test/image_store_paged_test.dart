// B4c 第 1 步：分页后端（PageInkStore）下的插图落盘。
//
// 补的洞：prod 构造是 InkStore(PrefsInkKv(), pages: PageInkStore(...))，
// save() 里 p != null 会提前 return，B4a 的顶层 imgs 键在真机配置下**永远写不出去**。
// 现在的规矩：分页模式插图走独立键 <墨迹键>.images，非分页模式走顶层 imgs。
// 本文件钉的就是这两条路各自通、且互不串。
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/ink/ink_store.dart';
import 'package:notecraft/reader/ink/page_ink_store.dart';
import 'package:notecraft/reader/notes/notes_store.dart' show inkStorageKey;
import 'package:notecraft/reader/tools/ink_model.dart';

/// 内存键值后端（与 ink_store_images_test 同一形状，本文件自带一份免得互依赖）。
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

FreehandStroke free(int page) => FreehandStroke(
      tool: InkTool.pen,
      pane: 1,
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

/// 分页后端（prod 的形态）：MemoryKv + 临时目录的 PageInkStore。
InkStore pagedStore(MemoryInkKv kv, Directory dir) =>
    InkStore(kv, pages: PageInkStore(dir));

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('b4c-images'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('分页后端：.images 独立键', () {
    test('save() 带插图 ⟹ 键 <墨迹键>.images，且顶层 imgs 那条 JSON 键不写', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = pagedStore(kv, tmp);
      await store.save('b1', <Stroke>[free(0)],
          images: <ImageElement>[elem(page: 0), elem(page: 3, relPath: 'images/b.jpg')]);

      final String imagesKey = inkStorageKey('b1') + inkImagesStorageKeySuffix;
      expect(kv.data.containsKey(imagesKey), isTrue,
          reason: '分页模式插图必须落在独立键上');
      // 墨迹走页文件，所以墨迹 JSON 键本身不该存在（B4a 的洞就是这么来的）。
      expect(kv.data.containsKey(inkStorageKey('b1')), isFalse);
      // 后缀是新增的，不许撞上 broken/backup 那两个。
      expect(inkImagesStorageKeySuffix, isNot('.broken'));
      expect(inkImagesStorageKeySuffix, isNot('.bak'));
    });

    test('往返：两条插图逐字段回来，量化 0.01pt 原样', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = pagedStore(kv, tmp);
      final List<ImageElement> src = <ImageElement>[
        elem(page: 0),
        elem(
            page: 7,
            pane: 2,
            bookKey: 'bk-B',
            rect: const Rect.fromLTWH(-3.21, 0.99, 200.99, 1.01),
            relPath: 'captures/cap-20261106-021530.png',
            px: const Size(1024, 768)),
      ];
      await store.save('b2', <Stroke>[free(0)], images: src);
      final List<ImageElement> back = await store.loadImages('b2');
      expect(back.length, src.length);
      for (int i = 0; i < src.length; i++) {
        expectSameImage(back[i], src[i], reason: '第 $i 条');
      }
      // 笔迹同一次保存里也得活着（页文件那条路不许被插图改动带坏）。
      expect(await store.load('b2'), hasLength(1));
    });

    test('saveImages / loadImages 直接对走同一条键', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = pagedStore(kv, tmp);
      await store.saveImages('b3', <ImageElement>[elem(page: 1)]);
      expect(
          kv.data.containsKey(inkStorageKey('b3') + inkImagesStorageKeySuffix),
          isTrue);
      expect(await store.loadImages('b3'), hasLength(1));
    });

    test('空表也写（"[]"）：删掉最后一张图后重开不许复活', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = pagedStore(kv, tmp);
      await store.save('b4', <Stroke>[free(0)],
          images: <ImageElement>[elem()]);
      expect(await store.loadImages('b4'), hasLength(1));
      await store.save('b4', <Stroke>[free(0)], images: const <ImageElement>[]);
      final String imagesKey = inkStorageKey('b4') + inkImagesStorageKeySuffix;
      expect(kv.data.containsKey(imagesKey), isTrue,
          reason: '空表要留下明确记录，不许靠删键（删键 = 「没存过」）');
      expect(jsonDecode(kv.data[imagesKey]!), isEmpty);
      expect(await store.loadImages('b4'), isEmpty);
    });

    test('旧书没有 .images 键 ⟹ 空表、不抛、不写盘', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = pagedStore(kv, tmp);
      await store.save('old', <Stroke>[free(0)]); // 只有墨，没图
      final int writes = kv.writeCount;
      expect(await store.loadImages('old'), isEmpty);
      expect(kv.writeCount, writes, reason: 'loadImages 只读不写');
    });

    test('.images 被写坏 ⟹ 空表、不抛、不写备份', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = pagedStore(kv, tmp);
      kv.data[inkStorageKey('bad') + inkImagesStorageKeySuffix] = '[{"v":1,"rp';
      final int writes = kv.writeCount;
      expect(await store.loadImages('bad'), isEmpty);
      expect(kv.data.keys.any((String k) => k.endsWith('.broken')), isFalse,
          reason: '备份是墨迹键的职责，插图键坏了不该动墨迹的备份');
      expect(kv.writeCount, writes);
    });
  });

  group('非分页后端：顶层 imgs（B4a 那条路不许被改动带坏）', () {
    test('saveImages ⟹ 写进墨迹 JSON 的顶层 imgs，绝不产生 .images 键', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv); // pages == null
      await store.save('j1', <Stroke>[free(2)]);
      await store.saveImages('j1', <ImageElement>[elem(page: 2), elem(page: 5)]);
      expect(
          kv.data.containsKey(inkStorageKey('j1') + inkImagesStorageKeySuffix),
          isFalse,
          reason: 'JSON 后端不许开第二条键（两路各写一半 = 重开丢图）');
      final Map<String, Object?> j =
          jsonDecode(kv.data[inkStorageKey('j1')]!) as Map<String, Object?>;
      expect(j['imgs'], isA<List<Object?>>());
      expect((j['imgs']! as List).length, 2);
      expect(j.containsKey('pages'), isTrue, reason: '改 imgs 不许把笔迹弄丢');
      expect(await store.load('j1'), hasLength(1));
      expect(await store.loadImages('j1'), hasLength(2));
    });

    test('存档还不存在时补一份最小存档；空表则什么都不写', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      await store.saveImages('j2', <ImageElement>[elem()]);
      expect(kv.data.containsKey(inkStorageKey('j2')), isTrue);
      final MemoryInkKv kv2 = MemoryInkKv();
      await InkStore(kv2).saveImages('j3', const <ImageElement>[]);
      expect(kv2.data, isEmpty, reason: '没图又没存档：不该凭空造一个键');
    });

    test('saveImages 空表 ⟹ 去掉 imgs，笔迹保留', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      await store.save('j4', <Stroke>[free(0)],
          images: <ImageElement>[elem()]);
      await store.saveImages('j4', const <ImageElement>[]);
      final Map<String, Object?> j =
          jsonDecode(kv.data[inkStorageKey('j4')]!) as Map<String, Object?>;
      expect(j.containsKey('imgs'), isFalse);
      expect(await store.load('j4'), hasLength(1));
      expect(await store.loadImages('j4'), isEmpty);
    });

    test('墨迹 JSON 读坏 ⟹ saveImages 一个字不碰（备份是 load 的职责）', () async {
      final MemoryInkKv kv = MemoryInkKv();
      kv.data[inkStorageKey('j5')] = '{"v":2,"pages":';
      final InkStore store = InkStore(kv);
      final String before = kv.data[inkStorageKey('j5')]!;
      await store.saveImages('j5', <ImageElement>[elem()]);
      expect(kv.data[inkStorageKey('j5')], before,
          reason: '覆盖坏档 = 毁掉唯一的排查线索');
      expect(kv.data.keys.any((String k) => k.endsWith('.broken')), isFalse);
    });

    test('往返 + 老存档（无 imgs）⟹ 空表', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore store = InkStore(kv);
      await store.save('j6', <Stroke>[free(1)],
          images: <ImageElement>[elem(page: 1)]);
      expectSameImage((await store.loadImages('j6')).single, elem(page: 1));
      kv.data[inkStorageKey('j7')] =
          jsonEncode(<String, Object?>{'v': 2, 'pages': <String, Object?>{}});
      expect(await store.loadImages('j7'), isEmpty);
    });
  });

  group('两路互不串', () {
    test('分页写下的 .images，非分页那份读不到；反之亦然', () async {
      final MemoryInkKv shared = MemoryInkKv();
      final InkStore paged = pagedStore(shared, tmp);
      final InkStore json = InkStore(shared);
      await paged.save('s1', <Stroke>[free(0)],
          images: <ImageElement>[elem(page: 0)]);
      // 非分页那份读同一个 kv：它的 loadImages 读顶层 imgs ⟹ 分页写的 .images 看不见。
      expect(await json.loadImages('s1'), isEmpty,
          reason: '两路各有各的键，判据就是 pages 是不是空');
      await json.save('s2', <Stroke>[free(0)],
          images: <ImageElement>[elem(page: 0)]);
      // 分页那份读 .images 独立键：JSON 写的顶层 imgs 对它不存在（书从没进过分页）。
      expect(await paged.loadImages('s2'), isEmpty);
    });

    test('同一本书换后端读：各自读各自的，都不抛', () async {
      final MemoryInkKv kv = MemoryInkKv();
      final InkStore paged = pagedStore(kv, tmp);
      await paged.saveImages('m', <ImageElement>[elem()]);
      final List<ImageElement> viaJson = await InkStore(kv).loadImages('m');
      expect(viaJson, isEmpty);
      final List<ImageElement> viaPaged = await paged.loadImages('m');
      expect(viaPaged, hasLength(1));
    });
  });
}
