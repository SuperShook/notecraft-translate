// B4c 验收 5：插入图片的**集成向冒烟**（存储 → 读回 → 排版 → 画布），一条链跑通。
//
// 位图用运行时生成的 PNG（不依赖仓库资产）；存储走真机形态（PageInkStore +
// MemoryKv）；绘制走 PagedInkPainter 的插图通道 —— 解码是异步的，第一帧画占位
// 框、解码完成后换真图，两帧都要过。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/capture_hit.dart' show pngPixelSize;
import 'package:notecraft/reader/ink/image_painter.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';
import 'package:notecraft/reader/ink/ink_store.dart';
import 'package:notecraft/reader/ink/page_ink_store.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

/// 生成一张 [w]x[h] 的纯色 PNG 字节（测试自带，免碰仓库资产）。
Future<Uint8List> makePng(int w, int h) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  c.drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..color = const Color(0xFF3366CC));
  final ui.Picture pic = rec.endRecording();
  final ui.Image img = pic.toImageSync(w, h);
  pic.dispose();
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bd!.buffer.asUint8List();
}

class MemoryKvProbe implements InkKv {
  final Map<String, String> data = <String, String>{};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }
}

RecordedInvocation? findCall(TestRecordingCanvas canvas, String name) {
  for (final RecordedInvocation inv in canvas.invocations) {
    if (inv.invocation.memberName.toString().contains(name)) return inv;
  }
  return null;
}

int countCalls(TestRecordingCanvas canvas, String name) => canvas.invocations
    .where((i) => i.invocation.memberName.toString().contains(name))
    .length;

PagedInkPainter imagePainter({
  required List<ImageElement> images,
  Uint8List? Function(String)? bytesOf,
}) =>
    PagedInkPainter(
      strokes: const <Stroke>[],
      page: 0,
      pane: 1,
      bookKey: 'smoke-book',
      scale: 2,
      inkColor: const Color(0xFF111111),
      highlightColor: const Color(0xFFFFD54F),
      accent: const Color(0xFFD97706),
      draft: null,
      draftTick: 0,
      revision: 0,
      useCache: false,
      images: images,
      imageBytesOf: bytesOf,
    );

void main() {
  tearDown(() => pagedInsertedImageCacheClear());

  test('冒烟：PNG → saveImages → loadImages → planForImage → 画进画布不抛',
      () async {
    final Directory tmp = Directory.systemTemp.createTempSync('b4c-smoke');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final Uint8List png = await makePng(120, 60);
    final ({int width, int height})? px = pngPixelSize(png);
    expect(px, isNotNull);

    // ① 分页后端整表落盘（真机形态）
    final MemoryKvProbe kv = MemoryKvProbe();
    final InkStore store = InkStore(kv, pages: PageInkStore(tmp));
    final ImageElement el = ImageElement.fromFile(
      pane: 1,
      page: 0,
      bookKey: 'smoke-book',
      imgPx: Size(px!.width.toDouble(), px.height.toDouble()),
      pagePt: const Size(300, 400),
      offset: const Offset(20, 30),
      relPath: 'images/smoke.png',
    );
    await store.saveImages('smoke-book', <ImageElement>[el]);

    // ② 读回逐字段一致
    final List<ImageElement> back = await store.loadImages('smoke-book');
    expect(back, <ImageElement>[el]);

    // ③ 排版：plan 落在页内
    final ImagePaintPlan? plan =
        planForImage(back.single, pageSize: const Size(300, 400));
    expect(plan, isNotNull);
    expect(plan!.dst, back.single.rect);

    // ④ 第一帧：还没解码 ⟹ 占位框（drawPath 虚线），**不抛**。
    final TestRecordingCanvas frame1 = TestRecordingCanvas();
    imagePainter(images: back, bytesOf: (String _) => png)
        .paint(frame1, const Size(600, 800));
    expect(countCalls(frame1, 'drawImageRect'), 0);
    expect(countCalls(frame1, 'drawPath') > 0, isTrue,
        reason: '未解码先画缺图占位框');

    // ⑤ 等异步解码落地（Future + codec 两级），再画第二帧 ⟹ drawImageRect。
    // 解码在平台线程上，并行跑全量测试时一次 pumpEventQueue 不保证到位 ⟹
    // 这里反复「等一点 + 重画一帧」直到真图出现（上限 2s，仍失败才算真回归）。
    TestRecordingCanvas frame2 = TestRecordingCanvas();
    RecordedInvocation? draw;
    for (int i = 0; i < 100 && draw == null; i++) {
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      frame2 = TestRecordingCanvas();
      expect(
        () => imagePainter(images: back, bytesOf: (String _) => png)
            .paint(frame2, const Size(600, 800)),
        returnsNormally,
      );
      draw = findCall(frame2, 'drawImageRect');
    }
    expect(draw, isNotNull, reason: '解码完成后画真图');
    final List<dynamic> args = draw!.invocation.positionalArguments;
    expect(args[1], plan.src);
    expect(args[2], plan.dst);
    final ui.Image bmp = args[0] as ui.Image;
    expect(bmp.width, px.width);
    expect(bmp.height, px.height);
  });

  test('字节取不到（文件丢了）⟹ 永远画占位框、不抛、不崩', () async {
    final ImageElement el = ImageElement(
      pane: 1,
      page: 0,
      bookKey: 'smoke-book',
      rect: const Rect.fromLTWH(5, 5, 40, 30),
      relPath: 'images/gone.png',
      px: const Size(200, 150),
    );
    final TestRecordingCanvas c = TestRecordingCanvas();
    expect(
      () => imagePainter(images: <ImageElement>[el], bytesOf: (String _) => null)
          .paint(c, const Size(400, 400)),
      returnsNormally,
    );
    expect(countCalls(c, 'drawImageRect'), 0);
    expect(countCalls(c, 'drawPath') > 0, isTrue);
    await pumpEventQueue();
  });

  test('别的书/别的页的插图不画到这张纸上；同书同页换窗格的照画', () async {
    ImageElement e(
            {String book = 'smoke-book', int page = 0, int pane = 1}) =>
        ImageElement(
            pane: pane,
            page: page,
            bookKey: book,
            rect: const Rect.fromLTWH(5, 5, 40, 30),
            relPath: 'images/a.png',
            px: const Size(200, 150));
    // 身份只有 (书, 页)：pane 是显示期槽位，不入判据（用户 2026-11-06 报的
    // 「同一本书挪到右格图就消失」正是拿槽位序号当身份过滤造成的）。
    // 前两条被 book/page 挡掉；pane=2 那条**该画**（bytesOf 没字节 ⟹ 占位框）。
    // 一次 paint 里用 bytesOf 的问询次数钉「只画了一条」：被画的每条插图
    // kick 一次解码问一次字节；跨书/跨页那两条根本走不到问询。
    int asked = 0;
    final TestRecordingCanvas c = TestRecordingCanvas();
    imagePainter(
      images: <ImageElement>[
        e(book: 'other-book'),
        e(page: 3),
        e(pane: 2),
      ],
      bytesOf: (String _) {
        asked++;
        return null;
      },
    ).paint(c, const Size(400, 400));
    // kick 是异步的（画占位在前、问字节在后）：等事件队列跑完再数。
    await pumpEventQueue();
    expect(asked, 1, reason: '只有跨书/跨页被挡；换窗格不挡');
    expect(countCalls(c, 'drawPath'), 4,
        reason: '一条占位框 = 虚线 4 段');
  });
}
