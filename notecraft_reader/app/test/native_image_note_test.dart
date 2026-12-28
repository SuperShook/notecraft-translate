import 'dart:io';
// 原生图片笔记（用户裁定 2026-11-07）回归测试。
//
// 盯的是四条硬语义里能被纯函数钉住的那几条：
//   1. 定位编解码（epub 路径 / pdf 页+四边）往返不丢，坏数据一律 null；
//   2. body 形状固定：imgref: 行 + rect: 行 + 人类文本，机器头部能完整剥掉再拼回；
//   3. 判据分家：imgref 不是 img:（不进蓝框链）、也不许被写几何；
//   4. 同一张图重复登记得到同一个 id / 找得到已有那条（不攒第二条）。
//
// 语义 3 的另一半（纸面选中保留）不在这里测：那条链一个字都没改，改了才该有测试。

import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/native_image_note.dart';
import 'package:notecraft/reader/notes/notes_model.dart';

void main() {
  const String kRoot = 'b:real-fogg';
  const String kBookKey = 'real-fogg';

  test('epub 定位编解码往返：路径原样带回来（含中文与逗号）', () {
    const String path = 'OPS/images/图 1,2.png';
    final NativeImageRef ref = const NativeImageRef.epub(path: path);
    expect(ref.encode(), 'imgref:epub,' + path);

    final NativeImageRef? back = parseNativeImageRef(ref.encode());
    expect(back, isNotNull);
    expect(back!.kind, NativeImageKind.epub);
    // 只切第一个逗号：路径里允许出现逗号（真书里就有）
    expect(back.path, path);
    expect(back.page, -1);
    expect(back.sameLocationAs(ref), isTrue);
  });

  test('pdf 定位编解码往返：页号与四条边逐项相等，容差内算同一张图', () {
    const NativeImageRef ref = NativeImageRef.pdf(
      page: 12,
      paperRect: Rect.fromLTRB(35.5, 120.25, 300.75, 420.5),
    );
    expect(ref.encode(), 'imgref:pdf,12,35.50,120.25,300.75,420.50');

    final NativeImageRef? back = parseNativeImageRef(ref.encode());
    expect(back, isNotNull);
    expect(back!.kind, NativeImageKind.pdf);
    expect(back.page, 12);
    expect(back.paperRect, const Rect.fromLTRB(35.5, 120.25, 300.75, 420.5));

    // pdfium 每次枚举报的 bbox 有 0.01pt 级浮点尾数：容差内必须认成同一张
    const NativeImageRef jitter = NativeImageRef.pdf(
      page: 12,
      paperRect: Rect.fromLTRB(35.51, 120.26, 300.74, 420.49),
    );
    expect(back.sameLocationAs(jitter), isTrue);

    // 差超过容差 = 另一张图
    const NativeImageRef other = NativeImageRef.pdf(
      page: 12,
      paperRect: Rect.fromLTRB(35.5, 120.25, 300.75, 430.5),
    );
    expect(back.sameLocationAs(other), isFalse);
  });

  test('坏数据一律 null：不认前缀、缺字段、非数字、零面积矩形、内联 data: 图', () {
    expect(parseNativeImageRef(''), isNull);
    expect(parseNativeImageRef('img:captures/a.png'), isNull);
    expect(parseNativeImageRef('随便一段正文'), isNull);
    expect(parseNativeImageRef('imgref:'), isNull);
    expect(parseNativeImageRef('imgref:epub'), isNull); // 没有逗号
    expect(parseNativeImageRef('imgref:kind,whatever'), isNull); // 未知 kind
    expect(parseNativeImageRef('imgref:pdf,1,2,3,4'), isNull); // 少一条边
    expect(parseNativeImageRef('imgref:pdf,1,a,3,4,5'), isNull); // 非数字
    expect(parseNativeImageRef('imgref:pdf,-1,0,0,10,10'), isNull); // 负页号
    expect(parseNativeImageRef('imgref:pdf,1,10,10,10,10'), isNull); // 零面积
    // data: 内联图的「路径」就是整张图的 base64 —— 登进 body 等于抄一份字节
    expect(parseNativeImageRef('imgref:epub,data:image/png;base64,AAAA'), isNull);
    expect(nativeImagePathRefable('data:image/png;base64,AAAA'), isFalse);
    expect(nativeImagePathRefable(''), isFalse);
    expect(nativeImagePathRefable('OPS/images/a.png'), isTrue);
  });

  test('body 形状固定：imgref: 行 + rect: 行 + 文本；机器头部剥掉再拼回不丢字', () {
    const NativeImageRef ref = NativeImageRef.epub(path: 'OPS/images/a.png');
    const Rect paper = Rect.fromLTWH(42, 47, 336, 210.5);
    final String body = nativeImageBody(ref: ref, paperRect: paper, text: '这是我的批注');

    final List<String> lines = body.split('\n');
    expect(lines[0], 'imgref:epub,OPS/images/a.png');
    expect(lines[1], 'rect:42.00,47.00,336.00,210.50');
    expect(lines[2], '这是我的批注');

    // 机器头部 = 前两行；编辑区看到的只有人类文本
    expect(nativeImageTechHead(body), <String>[lines[0], lines[1]]);
    expect(stripNativeImageTech(body), '这是我的批注');

    // 写回：头部原样排在最前
    expect(nativeImageBodyWithText(body, '改过的批注'),
        lines[0] + '\n' + lines[1] + '\n改过的批注');

    // 非 imgref body 一个字节都不动（截图笔记走它自己那条）
    expect(nativeImageTechHead('img:captures/a.png\nrect:1,2,3,4'), isEmpty);
    expect(stripNativeImageTech('img:captures/a.png\n正文'), 'img:captures/a.png\n正文');

    // 没有人类文本时也给一行空串（换行符收尾），编辑区不会吃掉 rect: 行
    final String bare = nativeImageBody(ref: ref, paperRect: paper);
    expect(bare.endsWith('\n'), isTrue);
    expect(stripNativeImageTech(bare), '');
  });

  test('纸面几何：PDF 信 imgref 行里的矩形，EPUB 从 rect: 行拿', () {
    const NativeImageRef pdf = NativeImageRef.pdf(
      page: 3,
      paperRect: Rect.fromLTRB(10, 20, 110, 220),
    );
    final String pdfBody = pdf.encode() + '\nrect:1.00,2.00,3.00,4.00\n';
    // 两条都有时信 imgref（它们同源，但 imgref 是定位本身）
    expect(nativeImagePaperRectOf(pdfBody),
        const Rect.fromLTRB(10, 20, 110, 220));

    const NativeImageRef epub = NativeImageRef.epub(path: 'OPS/images/a.png');
    final String epubBody = nativeImageBody(
        ref: epub, paperRect: const Rect.fromLTWH(42, 47, 300, 200));
    expect(nativeImagePaperRectOf(epubBody), const Rect.fromLTWH(42, 47, 300, 200));

    // 坏 rect: 行 → null（宁可当没这条，也不让一行坏文本带崩详情区）
    expect(parseRectLine('rect:1,2,3'), isNull);
    expect(parseRectLine('rect:1,2,x,4'), isNull);
    expect(parseRectLine('没有这一行'), isNull);
  });

  test('判据分家：imgref 不进蓝框链、不许被写几何，截图/插图两条都不受影响', () {
    const NativeImageRef ref = NativeImageRef.epub(path: 'OPS/images/a.png');
    final String imgrefBody = nativeImageBody(
        ref: ref, paperRect: const Rect.fromLTWH(42, 47, 300, 200));

    expect(isNativeImageBody(imgrefBody), isTrue);
    expect(nativeImageGeometryWriteAllowed(imgrefBody), isFalse);

    // img: 两种（截图 captures/ 、插图 images/）与纯文本：几何照旧可写
    expect(nativeImageGeometryWriteAllowed('img:captures/a.png\nrect:1,2,3,4'), isTrue);
    expect(nativeImageGeometryWriteAllowed('img:images/b.png\nrect:1,2,3,4'), isTrue);
    expect(nativeImageGeometryWriteAllowed('一段普通笔记'), isTrue);

    // 蓝框链只认 captures/ —— 这一句是宿主 _isShotRel 的本体
    expect(nativeImageIsCaptureRel('captures/a.png'), isTrue);
    expect(nativeImageIsCaptureRel('images/b.png'), isFalse);
    expect(nativeImageIsCaptureRel(null), isFalse);
    expect(nativeImageIsCaptureRel(''), isFalse);
  });

  test('建笔记：id 是定位摘要，同一张图两次得到同一条；标题不含几何数字', () {
    const NativeImageRef ref = NativeImageRef.pdf(
      page: 7,
      paperRect: Rect.fromLTRB(10, 20, 110, 220),
    );
    final NotesNote a = buildNativeImageNote(
      ref: ref,
      rootId: kRoot,
      parentId: kRoot,
      order: 0,
      page: 7,
      bookKey: kBookKey,
      paperRect: const Rect.fromLTWH(42, 47, 300, 200),
      label: nativeImageNoteLabel(ref),
    );
    final NotesNote b = buildNativeImageNote(
      ref: ref,
      rootId: kRoot,
      parentId: kRoot,
      order: 9, // 落点/序号不同，id 必须一样
      page: 7,
      bookKey: kBookKey,
      paperRect: const Rect.fromLTWH(42, 47, 300, 200),
      label: nativeImageNoteLabel(ref),
    );
    expect(a.id, b.id);
    expect(a.kind, NotesNoteKind.user);
    // 点它跳回那一页：与 img: 截图笔记同一套 target 语义
    expect(a.target.page, 7);
    expect(a.target.bookKey, kBookKey);
    expect(isNativeImageBody(a.body), isTrue);

    // 标题只写人话（第 8 页），不抄 rect 里的浮点
    expect(a.label, '书中图片 · 第 8 页');
    expect(a.label.contains('10'), isFalse);
    expect(nativeImageNoteLabel(const NativeImageRef.epub(path: 'OPS/x/c03f001.png')),
        '书中原图 c03f001.png');

    // 找已有：同书同图找得到，换书找不到，别的 body 一律跳过
    final List<NotesNote> notes = <NotesNote>[
      const NotesNote(id: 'x', kind: NotesNoteKind.user, label: '', body: '普通笔记'),
      a,
    ];
    expect(findNativeImageNote(notes, ref: ref, bookKey: kBookKey)?.id, a.id);
    expect(findNativeImageNote(notes, ref: ref, bookKey: 'another-book'), isNull);
    // 同一张图换个落点也必须认出来（否则「开窗两次按两次」会攒第二条）
    const NativeImageRef sameSpot = NativeImageRef.pdf(
      page: 7,
      paperRect: Rect.fromLTRB(10.01, 20.01, 110.01, 220.01),
    );
    expect(findNativeImageNote(notes, ref: sameSpot, bookKey: kBookKey)?.id, a.id);
  });

  test('纸面框：imgref 笔记进框链（可选中），但框标成不可动（不可拖缩）', () {
    // 用户裁定 2026-11-07 第 2 点：「书中图片是可以被选中框中的，就是没法进行
    // 拖拽缩放」。框链的入口判据（_captureBoxesFor）认 imgref，可动性由
    // CaptureBoxRef.movable 单独给 —— 两件事分开，截图层才不认识 body 语法。
    const NativeImageRef ref = NativeImageRef.pdf(
      page: 4,
      paperRect: Rect.fromLTRB(35, 100, 300, 300),
    );
    final String body = nativeImageBody(
        ref: ref, paperRect: const Rect.fromLTWH(35, 100, 265, 200));
    // 纸面几何读得出来 → 框才画得出来
    expect(nativeImagePaperRectOf(body), isNotNull);
    // 同一条 body 同时被「不可写几何」的闸门挡住
    expect(nativeImageGeometryWriteAllowed(body), isFalse);
    // 而 img: 截图笔记两件事都是反的（进框 + 可动）
    const String shot = 'img:captures/a.png\nrect:35.00,100.00,265.00,200.00';
    expect(nativeImageGeometryWriteAllowed(shot), isTrue);
    expect(parseRectLine(shot), const Rect.fromLTWH(35, 100, 265, 200));
  });

  test('源码守卫：框链收 imgref、截图层按 movable 禁抓手与平移', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    // 框链：imgref 分支在 captureFromBody 之前（它没有 img: 行）
    expect(host.contains('if (isNativeImageBody(n.body)) {'), isTrue);
    expect(host.contains('relPath: \'\','), isTrue,
        reason: 'imgref 框没有 img: 路径，relPath 给空串');
    expect(host.contains('movable: movable'), isTrue,
        reason: '_rectHitOf 要把可动性递给截图层');

    final String layer =
        File('lib/reader/paged/paged_capture_layer.dart').readAsStringSync();
    // 用户 2026-11-25：「你就不能出现抓手但是不能拖动吗？这很难吗？」
    // —— 判据从 `movable` 字段改成问宿主（`isFrozenBox`），因为那个字段有两条
    // 建框路径、实测有一条给的是 true。抓手**照画**（`_PendingPainter` 不判
    // frozen），只是命中被挡。
    // 用户 2026-11-25：「选中就他妈一个状态，你他妈的加判据都加不明白啊？」
    // —— 判据收敛成一条：当前选中的框是不是书内图（问宿主 `isFrozenBox`）。
    expect(layer.contains('final bool frozen = _frozenGlobal;'), isTrue,
        reason: 'frozen 判据只有一条（全局，PDF 一屏多纸）');
    expect(layer.contains('bool _isFrozenSrc(Object? src)'), isTrue,
        reason: '判据只有一处');
    expect(layer.contains('return widget.actions.isFrozenBox?.call(src) ?? false;'),
        isTrue, reason: '只问宿主，不看 movable 字段');
    // 冻结时**直接 return**（不进入任何拖动/缩放/起框分支），比逐个挡更彻底。
    expect(layer.contains('if (frozen) {'), isTrue,
        reason: '冻结时直接 return，只保留点开浮窗');
    expect(layer.contains('final Rect? hr = _handleHit(p);'), isTrue,
        reason: '非冻结才走到抓手命中');
    // 用户 2026-11-25：「不是框还跟着走，是那个选中态的框跟着走」
    // —— `_start` / `_update` 的冻结守卫必须在**最前面**（早先它在 grip 分支
    // 之后 ⟹ 角点/边点先命中 ⟹ 进缩放 ⟹ 选中态蓝框跟着手走）。
    expect(layer.contains('if (_frozenGlobal) return;'), isTrue,
        reason: '_start / _update 最前面挡冻结');
    expect(layer.contains('bool get _frozenGlobal =>'), isTrue,
        reason: '全局冻结（PDF 一屏多纸，每纸一层）');
    expect(layer.contains('if (frozen && pend.contains(p)) {'), isTrue,
        reason: '不可动的框内部按下不许起平移');

    final String box = File('lib/reader/capture_box.dart').readAsStringSync();
    expect(box.contains('final bool movable;'), isTrue);
  });

  test('源码守卫：三条写 rect 的入口都问同一个闸门，按钮只在宿主给通道时出现', () {
    final String host = File('lib/hybrid_main.dart').readAsStringSync();
    // 闸门本体只写一处（native_image_note.dart），宿主三处引用
    final int uses = 'nativeImageGeometryWriteAllowed('.allMatches(host).length;
    expect(uses, greaterThanOrEqualTo(3),
        reason: '蓝框拖动 / updateBoxRect / 插图几何同步 三条入口都要过同一道闸');
    expect(host.contains('findNativeImageNote('), isTrue,
        reason: '重复登记必须先问已有那条');
    expect(host.contains('_addNativeImageNote('), isTrue);
    // 蓝框链判据换成纯函数本体（同一语义只写一处）
    expect(host.contains('static bool _isShotRel(String? rel) => nativeImageIsCaptureRel(rel);'),
        isTrue);
    // 详情区与编辑区：imgref 走自己那份解析，不塞进 img: 那条
    expect(host.contains('isNativeImageBody(n.body)'), isTrue);
    expect(host.contains('nativeImageBodyWithText(n.body, text)'), isTrue);

    final String viewer = File('lib/reader/img_viewer.dart').readAsStringSync();
    expect(viewer.contains('img-viewer-add-note'), isTrue,
        reason: '胶囊上的「加入笔记」按钮');
    expect(viewer.contains('final VoidCallback? onAddNote;'), isTrue);
    // 按钮通道只传定位（闭包），绝不传字节 —— 传字节就会诱导出第二份副本
    expect(viewer.contains('Uint8List? Function(ImageItem item)? onAddNote'), isFalse);
  });
}
