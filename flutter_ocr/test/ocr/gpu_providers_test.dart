import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/ocr/onnx_ocr.dart' show gpuProvidersForPlatform;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart' show OrtProvider;

void main() {
  test('平台 GPU provider：Win DirectML / Android NNAPI+XNNPACK / iOS+macOS CoreML / 其它 CPU 回退', () {
    expect(gpuProvidersForPlatform(isAndroid: false, isIOS: false, isMacOS: false, isWindows: true), <OrtProvider>[OrtProvider.DIRECT_ML, OrtProvider.CPU]);
    expect(gpuProvidersForPlatform(isAndroid: true, isIOS: false, isMacOS: false, isWindows: false), <OrtProvider>[OrtProvider.NNAPI, OrtProvider.XNNPACK, OrtProvider.CPU]);
    expect(gpuProvidersForPlatform(isAndroid: false, isIOS: true, isMacOS: false, isWindows: false), <OrtProvider>[OrtProvider.CORE_ML, OrtProvider.CPU]);
    expect(gpuProvidersForPlatform(isAndroid: false, isIOS: false, isMacOS: false, isWindows: false), <OrtProvider>[OrtProvider.CPU]);
  });
}
