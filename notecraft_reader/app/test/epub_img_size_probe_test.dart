// 占位取数实测（临时验证件，不动生产代码；验完删）。
//
// 证一件事：排版占位从「只读文件头」拿到的尺寸（B），与现在
// 「解码整图后拿 img.width/height」（A），对真实书 real-fogg 的 109 张
// JPEG 给出同一个版面结果。另加一条「轻帧」路径（C，64px）：它与 A
// 走同一个 codec，EXIF 方向处理必然一致，作为 B 万一不行的保险。
//
// B 的风险只在 EXIF 旋转（orientation 5-8 → 宽高互换）。本测试逐张
// 对比 B 与 A：哪张图带旋转会当场爆出来 —— 它同时是探测器。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_layout.dart' show kCssPxToPt;

/// epub_layout.dart 的 _fitScale（私有，逐行等价复刻：双上限、只缩不放）。
double _fitScale(double w, double h, double maxW, double maxH) {
  if (w <= maxW && h <= maxH) return 1.0;
  final sw = maxW / w;
  final sh = maxH / h;
  return sw < sh ? sw : sh;
}

/// epub_layout.dart:928-944 无声明宽度分支的合成。版面常量是合成的
/// （360×540、0.82）—— 同一组常量用在等式两边，断言「输入来源不同、
/// 输出相同」，与常量具体取值无关。
({double w, double h}) _rectFromNatural(double pxW, double pxH) {
  const contentW = 360.0, contentH = 540.0, imageMaxHeight = 0.82;
  var w = pxW * kCssPxToPt;
  var h = pxH * kCssPxToPt;
  final pageLike = h >= w;
  final capH = pageLike ? contentH * 0.98 : contentH * imageMaxHeight;
  final s = _fitScale(w, h, contentW, capH);
  return (w: w * s, h: h * s);
}

Future<({int w, int h})> _frameSize(ui.ImageDescriptor d, int? targetWidth) async {
  final codec = await d.instantiateCodec(targetWidth: targetWidth);
  final fr = await codec.getNextFrame();
  final out = (w: fr.image.width, h: fr.image.height);
  fr.image.dispose();
  codec.dispose();
  return out;
}

double _aspect(num w, num h) => w / h;

List<ArchiveFile> _bitmaps(List<int> epubBytes) {
  final archive = ZipDecoder().decodeBytes(epubBytes);
  final re = RegExp(r'\.(jpe?g|png)$', caseSensitive: false);
  return archive.files.where((ArchiveFile f) => re.hasMatch(f.name)).toList();
}

void main() {
  final File epub = File('assets/books/real-fogg.epub');

  test('fogg 109 张：B（文件头）与 A（解码帧）同一版面；C 轻帧同源', () async {
    expect(epub.existsSync(), isTrue, reason: '环境不对，不许静默跳过');
    final images = _bitmaps(epub.readAsBytesSync());
    expect(images.length, 109, reason: 'fogg 应有 109 张位图');

    int checked = 0;
    double worstAspectDelta = 0, worstRectDelta = 0;
    String? rotationSuspect;

    for (final ArchiveFile f in images) {
      final bytes = Uint8List.fromList(f.content as List<int>);
      final buf = await ui.ImmutableBuffer.fromUint8List(bytes);
      final desc = await ui.ImageDescriptor.encoded(buf);
      try {
        final a = await _frameSize(desc, desc.width > 1600 ? 1600 : null);
        final c = await _frameSize(desc, 64);
        final rawW = desc.width.toDouble(), rawH = desc.height.toDouble();

        expect(c.w, lessThanOrEqualTo(65), reason: '${f.name} 轻帧宽应 ≤65');
        final acA = _aspect(a.w, a.h);
        // 轻帧的固有量化噪声：高度只有 hpx，±0.5px 舍入 = ±0.5/h 的比例误差。
        // 容差按物理建模（2/h + 0.5%，保守一倍），**它防的目标不是精确性，
        // 是宽高互换** —— 90° 旋转会把 3.59 变成 0.28，任何容差都罩不住互换，
        // 所以这个松容差照样是合格探测器。
        final cNoise = 2.0 / c.h + 0.005;
        final cOkRel = (_aspect(c.w, c.h) - acA).abs() / acA < cNoise;
        expect(cOkRel, isTrue,
            reason: '${f.name} C≠A: C=${c.w}x${c.h} A=${a.w}x${a.h}');

        final aspectDelta = (_aspect(rawW, rawH) - acA).abs() / acA;
        if (aspectDelta > worstAspectDelta) worstAspectDelta = aspectDelta;
        final bOkRel = aspectDelta < 0.006;
        final bOkAbs = (rawW - a.w).abs() <= 2 && (rawH - a.h).abs() <= 2;
        if (!bOkRel && !bOkAbs && rotationSuspect == null) {
          rotationSuspect = '${f.name}: 头 ${rawW.toInt()}x${rawH.toInt()} vs 帧 ${a.w}x${a.h}';
        }
        expect(bOkRel || bOkAbs, isTrue, reason: '${f.name} B≠A（疑似 EXIF 旋转）');

        final rb = _rectFromNatural(rawW, rawH);
        final ra = _rectFromNatural(a.w.toDouble(), a.h.toDouble());
        final rectDelta = (rb.w - ra.w).abs() / ra.w + (rb.h - ra.h).abs() / ra.h;
        if (rectDelta > worstRectDelta) worstRectDelta = rectDelta;
        // 版面是 pt 级：35px 高的图差 1px 舍入 → 0.75pt ≈ 2.9%。
        // 1pt 绝对容差才是读者可感知的下限。
        final rectOkAbs = (rb.w - ra.w).abs() <= 1 && (rb.h - ra.h).abs() <= 1;
        expect(rectDelta < 0.02 || rectOkAbs, isTrue, reason: '${f.name} B≠A 版面矩形');
        checked++;
      } finally {
        desc.dispose();
        buf.dispose();
      }
    }
    expect(checked, 109);
    // ignore: avoid_print
    print('✓ 109/109 通过；最劣比例差 ${(worstAspectDelta * 100).toStringAsFixed(3)}%，'
        '最劣版面差 ${(worstRectDelta * 100).toStringAsFixed(3)}%');
    if (rotationSuspect != null) {
      // ignore: avoid_print
      print('⚠ 旋转嫌疑: $rotationSuspect');
    }
  }, timeout: const Timeout(Duration(minutes: 8)));

  test('坏图（截断 JPEG）：取数阶段就抛 → 排版期落占位框，不崩在画上', () async {
    final images = _bitmaps(epub.readAsBytesSync());
    final truncated =
        Uint8List.fromList((images.first.content as List<int>).sublist(0, 200));
    final buf = await ui.ImmutableBuffer.fromUint8List(truncated);
    Object? caught;
    try {
      await ui.ImageDescriptor.encoded(buf);
    } catch (e) {
      caught = e;
    }
    buf.dispose();
    expect(caught, isNotNull,
        reason: '截断图应在取数阶段就抛（= 排版期走 MissingImageItem 占位）');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
