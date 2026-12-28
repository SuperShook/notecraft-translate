// 「复制图片」按钮的判据。
//
// 钉住三件事：
//   1. 宿主传了 copyBytes → 胶囊上出现按钮，点一次调一次，且传回的是
//      **开窗那份原图字节**（同一个对象）——旋转/镜像只改显示矩阵，
//      不许影响复制的内容（涂鸦回写走 onInk，与复制语义分开）。
//   2. 没传（null）→ 按钮根本不出现（纯看图窗口的旧行为不变）。
//   3. 按钮风格与信息胶囊里现有三颗一致（iconSize 18、同色）。
//
// 查看器不 import 平台代码，所以这里全是纯 widget 测试。

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/img_viewer.dart';

/// 1x1 PNG（与 img_viewer_test 同一份）：够走一次真实解码，不引入资源文件。
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/'
  'iZk9HQAAAABJRU5ErkJggg==',
);

Future<void> _pump(WidgetTester tester, ImgViewer viewer) async {
  await tester.pumpWidget(MaterialApp(home: Material(child: viewer)));
  await tester.pump();
  await tester.pump();
}

ImgViewer _viewer({VoidCallback? onCopy}) => ImgViewer(
  image: MemoryImage(_png),
  name: 'a.png',
  pixelWidth: 100,
  pixelHeight: 100,
  onCopy: onCopy,
);

/// 与 hybrid_main 的接线同形：宿主手里有字节 → 字节入口。
class _BytesHost extends StatelessWidget {
  const _BytesHost({required this.copyBytes});

  final void Function(Uint8List bytes)? copyBytes;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('host'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails _) {
        showImgViewerBytes(
          context,
          _png,
          pixelWidth: 100,
          pixelHeight: 100,
          copyBytes: copyBytes,
        );
      },
      child: const SizedBox.expand(child: ColoredBox(color: Colors.white)),
    );
  }
}

void main() {
  testWidgets('传了 copyBytes ⟹ 胶囊上有复制按钮，点一次调一次', (
    WidgetTester tester,
  ) async {
    int hits = 0;
    await _pump(tester, _viewer(onCopy: () => hits++));
    expect(find.byKey(const Key('img-viewer-copy')), findsOneWidget);
    await tester.tap(find.byKey(const Key('img-viewer-copy')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('img-viewer-copy')));
    await tester.pump();
    expect(hits, 2, reason: '点一次调一次，不许合并也不许重复触发');
  });

  testWidgets('onCopy 为 null ⟹ 按钮不出现，其余三颗照旧', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _viewer());
    expect(find.byKey(const Key('img-viewer-copy')), findsNothing);
    expect(find.byKey(const Key('img-viewer-rotate')), findsOneWidget);
    expect(find.byKey(const Key('img-viewer-mirror')), findsOneWidget);
    expect(find.byKey(const Key('img-viewer-close')), findsOneWidget);
  });

  testWidgets('字节入口：复制的是开窗那份原图字节（同一个对象）', (
    WidgetTester tester,
  ) async {
    final List<Uint8List> got = <Uint8List>[];
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: _BytesHost(copyBytes: got.add))),
    );
    await tester.tap(find.byKey(const Key('host')));
    await tester.pumpAndSettle();
    final IconButton btn = tester.widget<IconButton>(
      find.byKey(const Key('img-viewer-copy')),
    );
    // 先转 90°、再镜像：显示变了，复制的内容必须一个字节都不变。
    await tester.tap(find.byKey(const Key('img-viewer-rotate')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('img-viewer-mirror')));
    await tester.pump();
    btn.onPressed!();
    expect(got, hasLength(1));
    expect(identical(got.single, _png), isTrue, reason: '复制 = 原图字节本体');
  });

  testWidgets('字节入口不传 copyBytes ⟹ 纯看图，没有按钮', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: _BytesHost(copyBytes: null))),
    );
    await tester.tap(find.byKey(const Key('host')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('img-viewer')), findsOneWidget);
    expect(find.byKey(const Key('img-viewer-copy')), findsNothing);
  });

  testWidgets('复制按钮与信息胶囊其他按钮同风格', (WidgetTester tester) async {
    await _pump(tester, _viewer(onCopy: () {}));
    final IconButton copy = tester.widget<IconButton>(
      find.byKey(const Key('img-viewer-copy')),
    );
    final IconButton rotate = tester.widget<IconButton>(
      find.byKey(const Key('img-viewer-rotate')),
    );
    expect(copy.iconSize, rotate.iconSize);
    expect(copy.color, rotate.color);
    expect(copy.tooltip, '复制图片');
    expect(find.byIcon(Icons.copy_all), findsOneWidget);
  });
}
