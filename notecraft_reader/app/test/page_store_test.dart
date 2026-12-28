import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/page_store.dart';

void main() {
  test('页文件：写→读、只改一页只动一个文件、pending 恢复', () async {
    final Directory dir = Directory.systemTemp.createTempSync('pagefile');
    final PageFileStore st = PageFileStore(dir);
    await st.writePage(0, Uint8List.fromList(<int>[1, 2, 3]));
    await st.writePage(137, Uint8List.fromList(<int>[7, 7, 7, 7]));
    final Uint8List? a = await st.readPage(137);
    final List<int> pages0 = st.pages();
    // 模拟崩溃：pending 里留一份更新的 137
    st.pendingFile(137)
        .writeAsBytesSync(Uint8List.fromList(<int>[9, 9, 9, 9, 9]));
    final int promoted = await st.recoverPending();
    final Uint8List? b = await st.readPage(137);
    final bool pendingGone = !st.pendingFile(137).existsSync();
    // ignore: avoid_print
    print('PAGESTORE pages=' + pages0.toString() +
        ' first=' + (a == null ? -1 : a.length).toString() +
        ' promoted=' + promoted.toString() +
        ' after=' + (b == null ? -1 : b.length).toString() +
        ' pendingGone=' + pendingGone.toString());
    expect(pages0, <int>[0, 137]);
    expect(a!.length, 4);
    expect(promoted, 1, reason: 'pending 更新 ⟹ 启动时接管');
    expect(b!.length, 5, reason: '接管的是 pending 那份');
    expect(pendingGone, isTrue);
    dir.deleteSync(recursive: true);
  });
}
