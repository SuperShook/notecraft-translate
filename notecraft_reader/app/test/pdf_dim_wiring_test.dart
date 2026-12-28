import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 源码级守卫：这三件事分散在宿主、pdfrx、捕获层，任何一处被后人静默改回去，
/// 用户看到的都是「设置改了没反应」「把手又没了」。
String read(String rel) => File(rel).readAsStringSync();

String functionBody(String source, String signature) {
  final int start = source.indexOf(signature);
  if (start < 0) return '';
  final int open = source.indexOf('{', start);
  if (open < 0) return '';
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    if (source.codeUnitAt(i) == 0x7B) depth++;
    if (source.codeUnitAt(i) == 0x7D && --depth == 0) {
      return source.substring(start, i + 1);
    }
  }
  return '';
}

void main() {
  test('PDF 图片变暗复用 EPUB 的 darkImageMatrix，且与「保持原色」解耦', () {
    final String h = read('lib/hybrid_main.dart');
    expect(h.contains('darkImageMatrix(paper: _pdfPaperDark'), isTrue,
        reason: '变暗必须是 paper_tone.dart 那条算法，不许另写一份');
    expect(h.contains('(!_pdfKeepImages && _imgDim)'), isFalse,
        reason: '用户 2026-11-07：开着「保持原色」时 PDF 图片根本没变暗 —— '
            '变暗不许被保持原色挡住');
    expect(h.contains('final List<double>? dim = _imgDim'), isTrue);
    expect(h.contains('final bool protectImages = dim != null || _pdfKeepImages;'),
        isTrue, reason: '变暗也要保护矩形（否则整页一起压暗）');
    expect(h.contains('protect: protectImages ? protect : const <Rect>[]'), isTrue);
    expect(h.contains('protectMatrix: dim'), isTrue);
    // 落盘键搬到 GlobalSettings.toJson()（L41）。
    final String settings =
        File('lib/reader/settings/global_settings.dart').readAsStringSync();
    expect(settings.contains("'pdfDim': pdfDim,"), isTrue, reason: '开关要落盘');
    expect(settings.contains("'pdfDimK': pdfDimK,"), isTrue, reason: '强度要落盘');
    expect(h.contains("'图片变暗'"), isTrue);
    expect(h.contains('图片压暗强度'), isTrue);
  });

  test('像素钩子的指纹包含变暗两项（否则改强度不会重算页面）', () {
    final String h = read('lib/hybrid_main.dart');
    final int i = h.indexOf('void _syncPdfPixelFilter()');
    expect(i, greaterThan(0));
    final String body = h.substring(i, i + 1400);
    expect(body.contains(r'${_imgDim ? 1 : 0}'), isTrue);
    expect(body.contains(r'${_imgDimStrength.toStringAsFixed(3)}'), isTrue);
  });

  test('代次一变就把 pdfrx 的页位图标脏（否则改色要翻页才生效）', () {
    final String v = read('vendor/pdfrx/lib/src/widgets/pdf_viewer.dart');
    final int i = v.indexOf('void _syncPixelEpoch()');
    expect(i, greaterThan(0));
    final String body = v.substring(i, i + 900);
    expect(body.contains('_imageCache.markAllImagesStale();'), isTrue);
    expect(body.contains('_magnifierImageCache.markAllImagesStale();'), isTrue);
    // 用户 2026-11-07：拖「图片压暗强度」滑块 PDF 连闪白屏。全清会让绘制循环
    // 拿不到图、退化成画白矩形；标脏则旧图继续画，新图落地才替换。
    expect(body.contains('releaseAllImages();'), isFalse,
        reason: '全清 = 重渲染期间画白纸 = 闪白屏');
    expect(v.contains('void markAllImagesStale() {'), isTrue);
  });

  test('插图也有把手：几何不再对 ImageRectSource 提前 return，平移落 move', () {
    final String c = read('lib/reader/paged/paged_capture_layer.dart');
    final int i = c.indexOf('Rect? _handleRect(');
    expect(i, greaterThan(0));
    final String body = c.substring(i, i + 700);
    expect(body.contains('if (_pendingSrc is ImageRectSource) return null;'), isFalse,
        reason: '插图把手被删过一次，用户明确要求加回来');
    final int k0 = c.indexOf('Future<void> _showResizeCommit(');
    expect(k0, greaterThan(0), reason: '收尾方法名变了就得同步这条守卫');
    final int j = c.indexOf('if (src is ImageRectSource) {', k0);
    expect(j, greaterThan(k0));
    final String commit = c.substring(j, j + 700);
    expect(commit.contains('if (translate) {'), isTrue);
    expect(commit.contains('commitImageMove'), isTrue);
    expect(commit.contains('commitImageResize'), isTrue);
  });
  test('插入图片也吃变暗：两处墨层挂载都传矩阵，且开关的滑块不再被隐藏', () {
    final String h = read('lib/hybrid_main.dart');
    expect('imageDimMatrix: _imageDimMatrix('.allMatches(h).length, 2,
        reason: 'EPUB 与 PDF 两处 PagedInkLayer 都要传');
    expect(h.contains('if (_imgDim && !_pdfKeepImages)'), isFalse,
        reason: '用户 2026-11-07：滑块不该藏在「保持原色」后面');
    expect(h.contains('if (_imgDim)'), isTrue);
    expect(h.contains('List<double>? _imageDimMatrix({ui.Color? paper})'), isTrue);
    expect(h.contains('paper: paper ?? _c.paper, strength: _imgDimStrength'), isTrue);
    expect(
      h.replaceAll(RegExp(r'\s+'), ' '),
      contains('_imageDimMatrix( paper: _pdfPaperDark, ),'),
      reason: 'PDF 的纸是用户选的深色纸，插图要压向它',
    );
  });

  test('插入图片没有蓝框：只有 captures/ 的笔记才进纸面框', () {
    final String h = read('lib/hybrid_main.dart');
    expect(h.contains('static bool _isShotRel(String? rel) =>'), isTrue);
    final int i = h.indexOf('List<CaptureBox> _captureBoxesFor(');
    expect(i, greaterThan(0));
    // 读取完整 helper：注释和后续分支长度变化不应使静态守卫失效。
    final String body = functionBody(h, 'List<CaptureBox> _captureBoxesFor(');
    expect(body.contains('if (!_isShotRel(r.relPath)) continue;'), isTrue,
        reason: '插入图片（images/）不该画出可拖不掉的死框');
    expect(body.contains('if (isNativeImageBody(n.body)) {'), isTrue,
        reason: '原生图片笔记要框（可选中），但 movable=false（不可拖缩）');
    // 用户 2026-11-25：「笔记栏跳转没有」—— 书内图（imgref 且无 ImageElement）
    // 也要恢复框；插入图（有 ImageElement）仍然不给框。判据从「只认 img: 行」
    // 扩成「img: 行 或 书内图」，插入图那条不变。
    expect(h.contains('_isShotRel(_imgRelOf(n.body))'), isTrue,
        reason: '截图笔记仍按 img: 行恢复蓝框');
    expect(h.contains('isNativeImageBody(n.body) && _imageForNote(n) == null'),
        isTrue, reason: '书内图要框，插入图不给框');
    expect(h.contains('host._syncImageNoteRect(newEl, newEl.rect);'), isTrue,
        reason: '图挪了，笔记里的 rect: 必须跟着走（撤销也覆盖）');
  });

  test('绘图层真的把矩阵变成了 colorFilter（不是只收不用）', () {
    final String l = read('lib/reader/paged/paged_ink_layer.dart');
    expect(l.contains('final List<double>? imageDimMatrix;'), isTrue);
    expect(l.contains('ui.ColorFilter.matrix(imageDimMatrix!)'), isTrue);
    expect(l.contains('!_sameMatrix(old.imageDimMatrix, imageDimMatrix)'), isTrue,
        reason: '矩阵换了必须重画（按值比，不比 identity）');
  });

  test('画图函数认 colorFilter；宿主把图层的 rect: 同步写回笔记', () {
    final String p = read('lib/reader/ink/image_painter.dart');
    expect(p.contains('ColorFilter? filter'), isTrue);
    expect(p.contains('..colorFilter = filter,'), isTrue);
    final String h = read('lib/hybrid_main.dart');
    expect(h.contains('void _syncImageNoteRect(ImageElement e, Rect paper)'), isTrue);
  });
}
