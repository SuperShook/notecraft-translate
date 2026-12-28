// test/ocr_test_page.dart
// 可直接运行的 OCR 测试：选图 → 识别 → 显示「文本 + bbox + 耗时」。
// 用法：放到 flutter 项目的 lib/ 下，main.dart 里 MaterialApp(home: OcrTestPage())。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter_ocr/ocr/onnx_ocr.dart';
import 'package:flutter_ocr/ocr/rgb_image.dart';

class OcrTestPage extends StatefulWidget {
  const OcrTestPage({super.key});
  @override
  State<OcrTestPage> createState() => _OcrTestPageState();
}

class _OcrTestPageState extends State<OcrTestPage> {
  OnnxOcr? _ocr;
  final _pathCtrl = TextEditingController();
  String _status = 'init...';
  List<OcrBox> _results = [];
  int _elapsedMs = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final modelDir = dir.path + '/models';
      await Directory(modelDir).create(recursive: true);
      final names = [
        'PP-OCRv6_det_small.onnx',
        'ppocrv6_small_rec.onnx',
        'ch_ppocr_mobile_v2.0_cls_infer.onnx',
        'ppocrv6_small_dict.txt',
      ];
      for (final n in names) {
        final f = File(modelDir + '/' + n);
        if (!f.existsSync()) {
          final data = await rootBundle.load('assets/models/' + n);
          await f.writeAsBytes(data.buffer.asUint8List());
        }
      }
      _ocr = OnnxOcr(modelsDir: modelDir);
      await _ocr!.init();
      setState(() => _status = 'ready (15.4 MB models loaded)');
    } catch (e) {
      setState(() { _error = e.toString(); _status = 'init failed'; });
    }
  }

  Future<void> _pick() async {
    final p = _pathCtrl.text.trim();
    if (p.isEmpty) return;
    final bytes = await File(p).readAsBytes();
    // 解码见 README：推荐 ui.instantiateImageCodec 取 RawRgba 再转 RgbImage
    final img = await decodeToRgb(bytes);
    if (img == null) { setState(() => _status = 'decode failed'); return; }
    setState(() { _status = 'recognizing...'; _results = []; });
    final sw = Stopwatch()..start();
    try {
      final res = await _ocr!.recognize(img);
      sw.stop();
      setState(() { _results = res; _elapsedMs = sw.elapsedMilliseconds;
        _status = 'done: ' + res.length.toString() + ' boxes'; });
    } catch (e) {
      sw.stop();
      setState(() { _error = e.toString(); _status = 'failed'; });
    }
  }

  @override
  void dispose() { _pathCtrl.dispose(); _ocr?.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PP-OCRv4 Dart test')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Align(alignment: Alignment.centerLeft,
                child: Text(_status)),
              Row(children: [
                Expanded(child: TextField(controller: _pathCtrl,
                  decoration: const InputDecoration(hintText: 'image path'))),
                const SizedBox(width: 8),
                ElevatedButton(onPressed: _pick, child: const Text('run')),
              ]),
            ]),
          ),
          if (_error != null)
            Padding(padding: const EdgeInsets.all(8),
              child: Text(_error!, style: const TextStyle(color: Colors.red))),
          Expanded(
            child: _results.isEmpty
              ? const Center(child: Text('no result'))
              : ListView.builder(
                  itemCount: _results.length,
                  itemBuilder: (c, i) {
                    final r = _results[i];
                    final b = r.bbox;
                    return ListTile(
                      dense: true,
                      title: Text(r.text),
                      subtitle: Text('score ' + r.score.toStringAsFixed(3) +
                        '  box [' + b[0].toStringAsFixed(0) + ', ' +
                        b[1].toStringAsFixed(0) + ', ' + b[2].toStringAsFixed(0) +
                        ', ' + b[3].toStringAsFixed(0) + ']'),
                    );
                  },
                ),
          ),
          if (_results.isNotEmpty)
            Padding(padding: const EdgeInsets.all(8),
              child: Text('total ' + _elapsedMs.toString() + ' ms')),
        ],
      ),
    );
  }
}

/// 把 PNG/JPEG 字节解码成 RgbImage。
/// 用 Flutter 自带的 image codec（最快），不用 package:image。
Future<RgbImage?> decodeToRgb(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final img = frame.image;
  final rgba = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (rgba == null) return null;
  final src = rgba.buffer.asUint8List();
  final w = img.width;
  final h = img.height;
  final rgb = Uint8List(w * h * 3);
  for (var i = 0, j = 0; i < src.length; i += 4, j += 3) {
    rgb[j] = src[i];
    rgb[j + 1] = src[i + 1];
    rgb[j + 2] = src[i + 2];
  }
  img.dispose();
  return RgbImage(w, h, rgb);
}