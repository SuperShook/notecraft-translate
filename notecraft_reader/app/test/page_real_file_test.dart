import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/page_file.dart';
import 'package:notecraft/reader/ink/page_store.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('真实页文件能解出来', () async {
    final File f = File(
        'H:/DSH workspace/demo/notecraft-demo/ink/fogg/pages/p00000.strokes');
    if (!f.existsSync()) {
      // ignore: avoid_print
      print('REALFILE missing');
      return;
    }
    final PageFileStore st =
        PageFileStore(Directory('H:/DSH workspace/demo/notecraft-demo/ink/fogg'));
    final List<int> pages = st.pages();
    final List<Stroke> out = <Stroke>[];
    for (final int page in pages) {
      final raw = await st.readPage(page);
      if (raw == null) continue;
      final List<FreehandStroke> got =
          decodePage(raw, page: page, bookKey: 'fogg', pane: 1);
      out.addAll(got);
    }
    // ignore: avoid_print
    print('REALFILE pages=' + pages.toString() +
        ' strokes=' + out.length.toString() +
        ' bytes=' + f.lengthSync().toString());
    expect(out.length, greaterThan(0));
  });
}
