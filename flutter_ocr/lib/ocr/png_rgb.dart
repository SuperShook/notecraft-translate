// ocr/png_rgb.dart
// PNG 解码结果 -> 行主序 RGB888，零逐像素循环。
//
// 背景：旧实现在批处理里写
//     for (final p in decoded) { rgb[j] = p.r.toInt(); ... }
// package:image 的这个迭代器**每个像素构造一个 Pixel 对象**，
// 21.5 MP 的页要装箱 2100 万次（实测 110 ms/页，全部可省）。
//
// image 4.x 的 Image 底层就是紧密排布的 uint8 缓冲，3 通道时
// toUint8List() 直接返回该缓冲的视图（零拷贝、零转换）。
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 逐像素参考实现（旧路径）。保留作为等价性对照，勿在生产路径调用。
Uint8List toRgb888PerPixel(img.Image decoded) {
  final w = decoded.width;
  final h = decoded.height;
  final rgb = Uint8List(w * h * 3);
  var j = 0;
  for (final p in decoded) {
    rgb[j] = p.r.toInt();
    rgb[j + 1] = p.g.toInt();
    rgb[j + 2] = p.b.toInt();
    j += 3;
  }
  return rgb;
}

/// 解码结果 -> RGB888。
///
/// 快路径（本项目全部输入都走这里）：uint8 / 3 通道 / 无调色板 /
/// rowStride 紧密 —— 直接返回底层缓冲视图，字节与原逐像素实现完全相同。
/// 其余情况交给 image 包做格式转换（会分配副本，但仍然没有逐像素 Dart 循环）。
Uint8List toRgb888(img.Image decoded) {
  if (!decoded.hasPalette &&
      decoded.format == img.Format.uint8 &&
      decoded.numChannels == 3 &&
      decoded.rowStride == decoded.width * 3) {
    return decoded.toUint8List();
  }
  return decoded.getBytes(order: img.ChannelOrder.rgb);
}
