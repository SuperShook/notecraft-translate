// 空格与常见字符在真实字体里的 width1000（决定文字层排版宽度）。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ocr/pdf/ttf_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('字体度量：空格宽度', () {
    const List<String> paths = <String>[
      'C:/Windows/Fonts/arial.ttf',
      'C:/Windows/Fonts/times.ttf',
      'C:/Windows/Fonts/calibri.ttf',
    ];
    for (final String path in paths) {
      final File f = File(path);
      if (!f.existsSync()) {
        print(path + ' 不存在');
        continue;
      }
      final FontMetrics m = readMetrics(Uint8List.fromList(f.readAsBytesSync()));
      final String name = path.split('/').last;
      print(name + ': unitsPerEm=' + m.unitsPerEm.toString() +
          ' space=' + m.width1000(' ').toString() +
          ' n=' + m.width1000('n').toString() +
          ' m=' + m.width1000('m').toString() +
          ' zero=' + m.width1000('0').toString() +
          ' cjk=' + m.width1000(String.fromCharCode(0x764C)).toString());
    }
  });
}
