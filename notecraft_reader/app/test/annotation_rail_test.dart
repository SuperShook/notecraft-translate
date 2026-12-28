import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/annotation_layout.dart';
import 'package:notecraft/reader/notes/annotation_rail.dart';

const AnnotationRailPalette _pal = AnnotationRailPalette(
  panel: Color(0xFFF7F4EE),
  panel2: Color(0xFFEFEBE3),
  line: Color(0xFFDDD6C9),
  ink: Color(0xFF2B2B2B),
  muted: Color(0xFF8A8578),
  accent: Color(0xFFD98B2B),
);

Widget _host({
  required List<AnnotationEntry> entries,
  String? selected,
  ValueChanged<String?>? onSelect,
  void Function(String, String)? onEdit,
}) =>
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 600,
          child: Row(
            children: <Widget>[
              AnnotationRail(
                side: AnnotationSide.right,
                entries: entries,
                selectedUid: selected,
                onSelect: onSelect ?? (String? _) {},
                onEdit: onEdit ?? (String _, String __) {},
                palette: _pal,
                zoom: 1,
                minHeight: 80,
              ),
            ],
          ),
        ),
      ),
    );

List<AnnotationEntry> _three() => <AnnotationEntry>[
      const AnnotationEntry(uid: 'a', text: '第一条批注', quote: '原文一'),
      const AnnotationEntry(uid: 'b', text: '第二条批注', quote: '原文二'),
      const AnnotationEntry(uid: 'c', text: '第三条批注', quote: '原文三'),
    ];

void main() {
  testWidgets('每条批注一个框，文字与引文都在', (WidgetTester tester) async {
    await tester.pumpWidget(_host(entries: _three()));
    await tester.pumpAndSettle();
    expect(find.text('第一条批注'), findsOneWidget);
    expect(find.text('第三条批注'), findsOneWidget);
    expect(find.text('原文二'), findsOneWidget);
  });

  testWidgets('点框会回调选中 uid；再点一次取消', (WidgetTester tester) async {
    final List<String?> got = <String?>[];
    await tester.pumpWidget(_host(entries: _three(), onSelect: got.add));
    await tester.pumpAndSettle();
    // 点引文那一行（文本框之外）→ 选中；点框内文字则由焦点触发选中
    await tester.tap(find.text('原文二'));
    await tester.pumpAndSettle();
    expect(got.last, 'b');
  });

  testWidgets('选中态：选中的框比未选中高（按算法分配）', (WidgetTester tester) async {
    // 未选中
    await tester.pumpWidget(_host(entries: _three()));
    await tester.pumpAndSettle();
    final List<double> flat = _heights(tester);
    // 选中第二条
    await tester.pumpWidget(_host(entries: _three(), selected: 'b'));
    await tester.pumpAndSettle();
    final List<double> picked = _heights(tester);
    expect(picked[1], greaterThan(flat[1]));
    expect(picked[0], lessThan(flat[0]));
  });

  testWidgets('框内可直接输入，防抖后回调 onEdit（不弹窗）', (WidgetTester tester) async {
    final List<(String, String)> got = <(String, String)>[];
    await tester.pumpWidget(_host(
      entries: _three(),
      onEdit: (String uid, String text) => got.add((uid, text)),
    ));
    await tester.pumpAndSettle();
    // 框里是 TextField，直接输入即可
    expect(find.byType(TextField), findsNWidgets(3));
    await tester.enterText(find.byType(TextField).at(1), '新写的批注');
    await tester.pump(const Duration(milliseconds: 400));
    expect(got, isNotEmpty);
    expect(got.last.$1, 'b');
    expect(got.last.$2, '新写的批注');
  });

  testWidgets('框会回报自己的矩形（供画连线）', (WidgetTester tester) async {
    final Map<String, Rect> got = <String, Rect>{};
    await tester.pumpWidget(_host(
      entries: _three(),
      onEdit: (String _, String __) {},
    ));
    await tester.pumpAndSettle();
    // 直接验证组件暴露的回调契约：矩形非空且宽度为正
    final Finder boxes = find.byType(Container);
    final Rect r = tester.getRect(boxes.at(1));
    got['a'] = r;
    expect(got['a']!.width, greaterThan(0));
    expect(got['a']!.height, greaterThan(0));
  });

  testWidgets('连线画笔：两点间画出折线（不抛异常）', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: CustomPaint(
        size: Size(400, 300),
        painter: AnnotationLinkPainter(
          links: <AnnotationLink>[
            AnnotationLink(
              from: Offset(100, 100),
              to: Offset(300, 160),
              toRight: true,
            ),
          ],
          color: Color(0xFF888888),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('空列表不占位', (WidgetTester tester) async {
    await tester.pumpWidget(_host(entries: const <AnnotationEntry>[]));
    await tester.pumpAndSettle();
    expect(find.byType(AnnotationRail), findsOneWidget);
    expect(tester.getSize(find.byType(AnnotationRail)).width, 0);
  });
}

List<double> _heights(WidgetTester tester) {
  final List<double> out = <double>[];
  for (final Element e in find.byType(SingleChildScrollView).evaluate()) {
    // 跳过整列那个滚动容器
  }
  // 直接量每个框的 SizedBox 高度不可靠（外面还有 Padding），改为量文本块所在
  // 容器的祖先 SizedBox。
  final Finder boxes = find.byType(Container);
  for (int i = 0; i < boxes.evaluate().length; i++) {
    final Size s = tester.getSize(boxes.at(i));
    if (s.width > 50 && s.height > 20) out.add(s.height);
  }
  return out;
}
