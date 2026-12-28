import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/paged/paged_ink_layer.dart';

/// 用**真实 Canvas**（PictureRecorder）画，而不是假录音器。
///
/// 理由：假录音器的 noSuchMethod 会吞掉一切，所以「绘制里抛异常导致整层空白」
/// 这类故障在假画布上完全测不出来 —— 而在真画布上，NaN 坐标、非法 Path 之类
/// 会直接抛，用户看到的就是「一笔都没有」。
void main() {
  test('真实画布上画一条带压感的平滑笔迹：不抛异常，且确实有像素', () async {
    final ui.PictureRecorder rec = ui.PictureRecorder();
    final Canvas canvas = Canvas(rec);

    final List<Offset> pts = <Offset>[
      for (int i = 0; i < 40; i++) Offset(20 + i * 3.0, 100 + (i.isEven ? 1 : -1)),
    ];
    final List<double> ps = <double>[
      for (int i = 0; i < 40; i++) 0.1 + 0.02 * i,
    ];

    paintPagedSmoothStroke(
      canvas,
      points: pts,
      pressures: ps,
      color: const Color(0xFF000000),
      nominalWidth: 3.2,
    );

    final ui.Picture pic = rec.endRecording();
    // 真栅格化一遍：这一步会真正执行绘制指令，NaN 坐标 / 非法 Path 在这里抛。
    // 然后数非透明像素 —— 只有真的画出东西才 > 0。
    final ui.Image img = pic.toImageSync(200, 200);
    final ByteData? bytes =
        await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(bytes, isNotNull);
    int opaque = 0;
    final Uint8List data = bytes!.buffer.asUint8List();
    for (int i = 3; i < data.length; i += 4) {
      if (data[i] != 0) opaque++;
    }
    expect(opaque, greaterThan(0),
        reason: '真实光栅化后必须有不透明像素 —— 为 0 就是用户看到的「没有笔迹」');
    img.dispose();
    pic.dispose();
  });

  test('极端输入不炸：单点 / 两点 / 压力表为空 / 全部重合', () {
    for (final List<Offset> pts in <List<Offset>>[
      const <Offset>[Offset(10, 10)],
      const <Offset>[Offset(10, 10), Offset(10, 10)],
      const <Offset>[Offset(5, 5), Offset(5.0001, 5.0001)],
    ]) {
      final ui.PictureRecorder rec = ui.PictureRecorder();
      paintPagedSmoothStroke(
        Canvas(rec),
        points: pts,
        pressures: List<double>.filled(pts.length, 1.0),
        color: const Color(0xFF000000),
        nominalWidth: 3.2,
      );
      rec.endRecording().dispose();
    }
    // 压力表为空也要能画（走恒 1.0 分支）。
    final ui.PictureRecorder rec2 = ui.PictureRecorder();
    paintPagedSmoothStroke(
      Canvas(rec2),
      points: const <Offset>[Offset(0, 0), Offset(30, 0), Offset(60, 5)],
      pressures: const <double>[],
      color: const Color(0xFF000000),
      nominalWidth: 3.2,
    );
    rec2.endRecording().dispose();
  });
}