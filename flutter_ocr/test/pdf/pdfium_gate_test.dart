import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_ocr/pdf/pdfium_gate.dart';

void main() {
  test('withPdfiumGate：可嵌套（同 isolate 重入不死锁），返回值透传', () {
    final v = withPdfiumGate(() {
      expect(withPdfiumGate(() => 1), 1);
      expect(withPdfiumGate(() => withPdfiumGate(() => 2)), 2);
      return 3;
    });
    expect(v, 3);
  });

  test('withPdfiumGate：异常也释放门（之后还能再次进入）', () {
    expect(() => withPdfiumGate(() => throw StateError('x')), throwsStateError);
    expect(withPdfiumGate(() => 42), 42);
  });
}
