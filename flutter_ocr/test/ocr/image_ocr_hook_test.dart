// 图片 OCR 钩子的端到端测试（真实跑 ONNX，不是 mock）。
// 夹具：.tmp/noteimg/*.png（笔记真实场景）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/image_ocr_hook.dart';

const String _models = 'G:/OCRPDF/flutter_ocr/assets/models';
const String _imgDir = 'G:/OCRPDF/.tmp/noteimg';

String? _skipReason() {
  if (!Directory(_models).existsSync()) return '缺模型目录 ' + _models;
  if (!Directory(_imgDir).existsSync()) return '缺测试图 ' + _imgDir;
  // flutter test 没有插件宿主，ONNX 跑不起来（MissingPluginException）。
  // 真正的端到端验证走 exe 取证通道，见 doc/图片OCR钩子-使用说明.md。
  return 'flutter test 无插件宿主（flutter_onnxruntime），跳过；请用 exe 验证';
}

void main() {
  // flutter_onnxruntime 插件需要 binding 初始化。
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = _skipReason();

  group('recognizeImageToText', () {
    test('中文正文：纯文字输出', () async {
      final r = await recognizeImageToText(_imgDir + '/n1_full.png', modelsDir: _models);
      expect(r.text.isNotEmpty, isTrue, reason: '不该是空串');
      final flat = r.text.replaceAll(RegExp(r'\s'), '');
      expect(flat.contains('机器学习'), isTrue, reason: '实际: ' + r.text);
      expect(r.width, 1400);
      expect(r.height, 300);
    }, skip: skip);

    test('小图 + JPEG 压缩：仍能识别', () async {
      final r = await recognizeImageToText(_imgDir + '/n1_small_jpeg.png', modelsDir: _models);
      final flat = r.text.replaceAll(RegExp(r'\s'), '');
      expect(flat.contains('机器学习'), isTrue, reason: '实际: ' + r.text);
    }, skip: skip);

    test('长边超限自动缩放（scaled=true）', () async {
      final r = await recognizeImageToText(_imgDir + '/n1_full.png', modelsDir: _models, maxSide: 500);
      expect(r.scaled, isTrue);
      expect(r.width, 1400, reason: '返回原图尺寸');
    }, skip: skip);

    test('maxSide=0 关闭缩放', () async {
      final r = await recognizeImageToText(_imgDir + '/n1_half.png', modelsDir: _models, maxSide: 0);
      expect(r.scaled, isFalse);
    }, skip: skip);

    test('文件不存在抛 ArgumentError', () async {
      await expectLater(
        recognizeImageToText('/no/such/file.png', modelsDir: _models),
        throwsA(isA<ArgumentError>()),
      );
    }, skip: skip);

    test('非图片文件抛 FormatException', () async {
      final f = File(Directory.systemTemp.path + '/not_an_image.txt');
      f.writeAsStringSync('hello');
      await expectLater(
        recognizeImageToText(f.path, modelsDir: _models),
        throwsA(isA<FormatException>()),
      );
      f.deleteSync();
    }, skip: skip);
  });

  group('recognizeImagesToText 批量', () {
    test('多张图复用会话，缺失文件为 null', () async {
      final paths = <String>[
        _imgDir + '/n1_full.png',
        _imgDir + '/n5_mid.png',
        _imgDir + '/does_not_exist.png',
      ];
      final rs = await recognizeImagesToText(paths, modelsDir: _models);
      expect(rs.length, 3);
      expect(rs[0]!.text, isNotEmpty);
      expect(rs[1]!.text, isNotEmpty);
      expect(rs[2], isNull);
    }, skip: skip);

    test('空列表返回空', () async {
      final rs = await recognizeImagesToText(const <String>[], modelsDir: _models);
      expect(rs, isEmpty);
    }, skip: skip);
  });
}
