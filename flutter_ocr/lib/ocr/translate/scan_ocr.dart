// ocr/translate/scan_ocr.dart
// 扫描页 OCR 的默认引擎：把 OnnxOcr 包成「页号 + RGB 图 -> OcrBox 列表」的回调，
// 给 translate_pdf / collectBlocksWithOcr 用。
//
// 关键性质：**懒建**。构造 DefaultScanOcr 不碰模型；只有真遇到没有文字层的页
// 才 new OnnxOcr + init。所以纯原生 PDF 走 translatePdf 永远不会加载 OCR 模型。
library;

import '../onnx_ocr.dart';
import '../rgb_image.dart';

/// 一个扫描页的 OCR 回调：给页号（0 起）和渲染好的 RGB 图，返回识别框。
typedef ScanOcrPage = Future<List<OcrBox>> Function(int pageIndex, RgbImage image);

/// 默认扫描页 OCR（OnnxOcr）：第一次被调用时才创建并 init。
class DefaultScanOcr {
  DefaultScanOcr({
    this.modelsDir,
    this.useLayout,
    this.useGpu,
    this.useArena = false,
    this.ortIntraThreads,
  });

  /// 模型目录；桌面必填（Android/iOS 可省略，走 assets）。
  final String? modelsDir;
  final bool? useLayout;
  final bool? useGpu;

  /// 逐页串行推理时关掉 arena（实测常驻内存 880 MB -> 33-408 MB）。
  final bool? useArena;
  final int? ortIntraThreads;

  OnnxOcr? _ocr;
  int _calls = 0;

  /// 已建了引擎没有（测例用：原生 PDF 不该把它变成 true）。
  bool get isInitialized => _ocr != null;

  /// 已经跑了几次识别（测例用）。
  int get calls => _calls;

  Future<List<OcrBox>> call(int pageIndex, RgbImage image) async {
    var ocr = _ocr;
    if (ocr == null) {
      ocr = OnnxOcr(
        modelsDir: modelsDir,
        useLayout: useLayout,
        useGpu: useGpu,
        useArena: useArena,
        ortIntraThreads: ortIntraThreads,
      );
      try {
        await ocr.init();
      } catch (_) {
        await ocr.dispose();
        rethrow;
      }
      _ocr = ocr;
    }
    _calls += 1;
    return ocr.recognize(image);
  }

  /// 释放已创建的推理会话；没创建过就什么都不做。
  Future<void> dispose() async {
    final ocr = _ocr;
    _ocr = null;
    if (ocr != null) await ocr.dispose();
  }
}
