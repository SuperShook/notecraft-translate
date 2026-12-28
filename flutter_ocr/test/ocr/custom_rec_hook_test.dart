// 自备 rec 模型钩子的守卫：
//  1) 给模型不给字典 -> 当场拒绝（不能让用户静默得到乱码）
//  2) 字典为空 -> 拒绝
//  3) 都不给 -> 正常（走随包 mobile 模型，行为与历史一致）
import 'dart:io';

import 'package:flutter_ocr/ocr/onnx_ocr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('自定义 rec：缺字典时 init 必须拒绝', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('rec_hook');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final File fakeModel = File('${tmp.path}${Platform.pathSeparator}r.onnx')
      ..writeAsStringSync('not a real model');
    // 故意不给字典：构造期就该拒绝（不需要 init，不碰插件）。
    final OnnxOcr Function() make = () => OnnxOcr(
          modelsDir: tmp.path,
          loadFromAsset: false,
          customRecModelPath: fakeModel.path,
        );
    expect(make, throwsA(isA<ArgumentError>()));
  });

  test('自定义 rec：字典为空时 init 必须拒绝', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('rec_hook2');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final File emptyDict = File('${tmp.path}${Platform.pathSeparator}d.txt')
      ..writeAsStringSync('');
    final OnnxOcr Function() make = () => OnnxOcr(
          modelsDir: tmp.path,
          loadFromAsset: false,
          customRecModelPath: '${tmp.path}${Platform.pathSeparator}r.onnx',
          customRecDictPath: emptyDict.path,
        );
    expect(make, throwsA(isA<StateError>()));
  });

  test('不指定自定义模型时不校验（默认路径不受影响）', () {
    final OnnxOcr ocr = OnnxOcr(
      modelsDir: 'G:/OCRPDF/flutter_ocr/assets/models',
      loadFromAsset: false,
    );
    expect(ocr.customRecModelPath, isNull);
    expect(ocr.customRecDictPath, isNull);
  });
}
