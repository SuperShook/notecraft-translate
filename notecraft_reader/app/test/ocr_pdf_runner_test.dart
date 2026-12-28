import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/ocr_pdf/ocr_pdf_runner.dart';

void main() {
  test('OCR 输出基名：去掉目录和 .pdf，非法字符换成下划线', () {
    expect(sanitizeOcrStem('C:/Books/My Book.pdf'), 'My_Book');
    expect(sanitizeOcrStem('C:\\Books\\量子 力学 (2).PDF'), '_______2_');
    expect(ocrOutputBaseName('My Book.pdf'), 'My_Book_ocr');
    expect(
      ocrOutputBaseName('C:/x/My Book.pdf', onlyPage: 3),
      'My_Book_p4_ocr',
    );
  });

  test('OCR 模型文件名清单与随包 v6_small 四件一致', () {
    expect(kOcrPdfModelFiles, <String>[
      'PP-OCRv6_det_small.onnx',
      'ppocrv6_small_rec.onnx',
      'ppocrv6_small_dict.txt',
      'ch_ppocr_mobile_v2.0_cls_infer.onnx',
    ]);
  });
}
