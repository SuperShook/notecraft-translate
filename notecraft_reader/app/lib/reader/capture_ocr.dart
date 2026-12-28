import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ocr/ocr/image_ocr_hook.dart' show kAutoDownscaleMaxSide;
import 'package:flutter_ocr/ocr/rgb_image.dart';
import 'package:flutter_ocr/ocr/translate/scan_ocr.dart';

import 'shell/shell_chrome.dart';

Future<RgbImage> decodeCaptureForOcr(Uint8List data) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(data);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      if (w <= kAutoDownscaleMaxSide && h <= kAutoDownscaleMaxSide) {
        return const ui.TargetImageSize();
      }
      return w >= h
          ? const ui.TargetImageSize(width: kAutoDownscaleMaxSide)
          : const ui.TargetImageSize(height: kAutoDownscaleMaxSide);
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final pixels = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final rgba = Uint8List.view(
        pixels.buffer,
        pixels.offsetInBytes,
        pixels.lengthInBytes,
      );
      final rgb = Uint8List(image.width * image.height * 3);
      for (int i = 0, j = 0; i < rgba.length; i += 4) {
        // rawRgba is premultiplied; composite transparent image text on white.
        final white = 255 - rgba[i + 3];
        rgb[j++] = rgba[i] + white;
        rgb[j++] = rgba[i + 1] + white;
        rgb[j++] = rgba[i + 2] + white;
      }
      return RgbImage(image.width, image.height, rgb);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Future<String> recognizeCapture(Uint8List data, {bool useGpu = false}) async {
  final image = await decodeCaptureForOcr(data);
  final models = Platform.isWindows
      ? '${File(Platform.resolvedExecutable).parent.path}/data/flutter_assets/packages/flutter_ocr/assets/models'
      : null;
  final ocr = DefaultScanOcr(
    modelsDir: models,
    useGpu: useGpu,
    useLayout: false,
  );
  try {
    final lines = await ocr(0, image);
    return lines
        .map((line) => line.text.trim())
        .where((t) => t.isNotEmpty)
        .join('\n');
  } finally {
    await ocr.dispose();
  }
}

class CaptureOcrDialog extends StatefulWidget {
  const CaptureOcrDialog({
    super.key,
    required this.palette,
    required this.recognize,
  });
  final ReaderPalette palette;
  final Future<String> Function() recognize;

  @override
  State<CaptureOcrDialog> createState() => _CaptureOcrDialogState();
}

class _CaptureOcrDialogState extends State<CaptureOcrDialog> {
  late Future<String> _result = widget.recognize();
  String _copyLabel = '复制全文';

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _copyLabel = '已复制');
    } on PlatformException {
      if (mounted) setState(() => _copyLabel = '复制失败，重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.palette;
    return FutureBuilder<String>(
      future: _result,
      builder: (context, snap) {
        final waiting = snap.connectionState != ConnectionState.done;
        final text = snap.data ?? '';
        return AlertDialog(
          backgroundColor: c.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: c.line),
          ),
          title: Text('图片文字识别', style: TextStyle(color: c.ink, fontSize: 17)),
          content: SizedBox(
            width: 460,
            child: waiting
                ? Row(
                    children: [
                      const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '正在本机识别…',
                          style: TextStyle(color: c.muted),
                        ),
                      ),
                    ],
                  )
                : text.isNotEmpty
                ? SelectableText(
                    text,
                    maxLines: 14,
                    style: TextStyle(color: c.ink, fontSize: 15, height: 1.55),
                  )
                : Text(
                    snap.hasError
                        ? '识别失败，请重试或检查本地 OCR 模型。'
                        : '未识别到文字，请缩小框选范围后再试。',
                    style: TextStyle(color: c.ink),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
            if (!waiting && snap.hasError)
              TextButton(
                onPressed: () {
                  final retry = widget.recognize();
                  setState(() {
                    _result = retry;
                  });
                },
                child: const Text('重试'),
              ),
            if (!waiting && text.isNotEmpty)
              FilledButton(
                onPressed: () => _copy(text),
                child: Text(_copyLabel),
              ),
          ],
        );
      },
    );
  }
}
