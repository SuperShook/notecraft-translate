import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// 官方 ImageCache 接线的地基验证（决定整个方案的形态）：
/// Picture 用 drawImage 录进去之后，源 ui.Image 被 dispose ——
/// 重放这张 Picture 会怎样？
///
/// 官方缓存驱逐 → completer.maybeDispose → _currentImage.dispose()，
/// 这条链一定会发生（框架源码 image_cache / image_stream 都读过了）。
/// 若 Picture 重绘安全（Skia 在录制时引用了 SkImage），我们就不需要
/// keepAlive 锁，也不需要"淘汰不 dispose"的老纪律 —— 重访自动重解码。
/// 若这里画出来是黑的/抛的，方案就得改成持锁。
Future<ui.Image> _makeImage() async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas c = ui.Canvas(rec);
  c.drawRect(
      const ui.Rect.fromLTWH(0, 0, 8, 8), ui.Paint()..color = const ui.Color(0xFFFF0000));
  return (await rec.endRecording().toImage(8, 8));
}

void main() {
  test('Picture 持有 drawImage 引用的位图：源图 dispose 后重放不崩', () async {
    final ui.Image img = await _makeImage();
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(rec);
    canvas.drawImage(img, ui.Offset.zero, ui.Paint());
    final ui.Picture picture = rec.endRecording();
    // 官方链路里这一刻 img 已随 completer 被 dispose。
    img.dispose();
    // 重放：录过的那张图必须还在（Skia 在 drawImage 录制时拿了引用）。
    final ui.PictureRecorder rec2 = ui.PictureRecorder();
    final ui.Canvas canvas2 = ui.Canvas(rec2);
    canvas2.drawPicture(picture);
    final ui.Picture replay = rec2.endRecording();
    // 能转成像素并且红色还在 = 内容真的活着，不是"不抛但画黑"。
    final ui.Image out = await replay.toImage(8, 8);
    final ByteData? bytes = await out.toByteData();
    out.dispose();
    expect(bytes, isNotNull);
    final Uint8List px = bytes!.buffer.asUint8List();
    // 中心像素：R 高、G/B 低 → 红色被重放出来。
    expect(px[2 * 8 * 4 + 2 * 4], greaterThan(200), reason: 'R 通道');
    expect(px[2 * 8 * 4 + 2 * 4 + 2], lessThan(80), reason: 'B 通道（黑块会失败）');
    picture.dispose();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
