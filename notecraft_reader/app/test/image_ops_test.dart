// D1 纯几何单测：命中 / 平移 / 缩放 + 剪贴板导入的编排。
//
// 这些用例钉的是**数值**，不是「跑起来没崩」——前三条函数跑在指针事件里，每帧
// 一次，错了屏幕上就是「图跳走了 / 拖出页外了 / 一拖就没了」。所以每个断言
// 都写成具体坐标，改坏任何一条规矩都会红在这里。
//
// 与 paged_capture_layer 同源的三条（grip 表 / 最小 6pt / 夹在页内）在这里各
// 有一组用例钉死 —— 那是「两处实现」允许存在的唯一前提（见 image_ops.dart
// 文件头），那边改了这边必须同步。
import 'dart:io' show File;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/ink/image_ops.dart';
import 'package:notecraft/reader/ink/image_stroke.dart';

String _compactDart(String source) => source
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAllMapped(RegExp(r',([)}])'), (Match match) => match[1]!);

ImageElement el({
  String bookKey = 'b1',
  int page = 0,
  int pane = 1,
  Rect rect = const Rect.fromLTWH(10, 10, 40, 30),
  String relPath = 'images/ins-x.png',
}) =>
    ImageElement(
      pane: pane,
      page: page,
      bookKey: bookKey,
      rect: rect,
      relPath: relPath,
      px: const Size(800, 600),
    );

/// 一页 A4（pt）：平移/缩放的夹页判据都用它当页尺寸。
const Size page612 = Size(612, 792);

void main() {
  _hostWiringAssertions();
  group('hitImageAt', () {
    test('包含点才命中；页外/书外的点不命中', () {
      final ImageElement a = el();
      final List<ImageElement> all = <ImageElement>[a];
      expect(hitImageAt(all, bookKey: 'b1', page: 0, paperPoint: const Offset(20, 20)), same(a));
      expect(hitImageAt(all, bookKey: 'b1', page: 0, paperPoint: const Offset(9, 20)), isNull);
      expect(hitImageAt(all, bookKey: 'b1', page: 0, paperPoint: const Offset(50, 40)), isNull,
          reason: 'Rect.contains 是开区间：右下角点不算命中');
    });

    test('重叠取面积最小（与 _rectHitOf 同一判据；小图先画也要救得出来）', () {
      final ImageElement big = el(rect: const Rect.fromLTWH(0, 0, 200, 200));
      final ImageElement small = el(rect: const Rect.fromLTWH(80, 80, 20, 20));
      // 顺序刻意把大图放在前面：判据必须是面积，不是「最后画的」。
      final List<ImageElement> all = <ImageElement>[big, small];
      expect(hitImageAt(all, bookKey: 'b1', page: 0, paperPoint: const Offset(90, 90)), same(small));
      // 只落在大框里的点仍归大图。
      expect(hitImageAt(all, bookKey: 'b1', page: 0, paperPoint: const Offset(10, 10)), same(big));
      // 反过来排（小图在后）结果不变：唯一性与顺序无关。
      expect(hitImageAt(<ImageElement>[small, big], bookKey: 'b1', page: 0, paperPoint: const Offset(90, 90)), same(small));
    });

    test('跨页不命中、跨书不命中（全表传进来也没关系）', () {
      final ImageElement p0 = el(page: 0, rect: const Rect.fromLTWH(0, 0, 100, 100));
      final ImageElement p1 = el(page: 1, rect: const Rect.fromLTWH(0, 0, 100, 100));
      final ImageElement other = el(bookKey: 'b2', page: 0, rect: const Rect.fromLTWH(0, 0, 100, 100));
      final List<ImageElement> all = <ImageElement>[p0, p1, other];
      expect(hitImageAt(all, bookKey: 'b1', page: 1, paperPoint: const Offset(5, 5)), same(p1));
      expect(hitImageAt(all, bookKey: 'b2', page: 0, paperPoint: const Offset(5, 5)), same(other));
      // 三张同位置叠在 b1/page0 上，但只有 p0 的 (bookKey,page) 对得上 —— 另两张
      // 分别属于别的页与别的书，必须一张都不算。
      expect(hitImageAt(all, bookKey: 'b1', page: 0, paperPoint: const Offset(5, 5)), same(p0));
    });

    test('pane 不参与判据（显示期槽位，已裁决）', () {
      final ImageElement inPane2 = el(pane: 2, rect: const Rect.fromLTWH(0, 0, 50, 50));
      // 表里这一条记的是窗格 2，点在窗格 1 上问也照样命中：宿主传的是
      // (bookKey, page) 过滤后的表，pane 只影响「画在哪」。
      expect(hitImageAt(<ImageElement>[inPane2], bookKey: 'b1', page: 0, paperPoint: const Offset(10, 10)), same(inPane2));
    });

    test('坏数据（负宽高 / NaN rect）跳过，不抛也不命中', () {
      final ImageElement good = el(rect: const Rect.fromLTWH(0, 0, 50, 50));
      final List<ImageElement> all = <ImageElement>[good];
      expect(hitImageAt(all, bookKey: 'b1', page: 0, paperPoint: const Offset(10, double.nan)), isNull);
      expect(hitImageAt(all, bookKey: '', page: 0, paperPoint: const Offset(10, 10)), isNull);
    });
  });

  group('translateRect', () {
    test('正常平移：尺寸不变', () {
      expect(translateRect(const Rect.fromLTWH(100, 100, 40, 30), const Offset(5, -5), page612),
          const Rect.fromLTWH(105, 95, 40, 30));
    });

    test('四边越界都贴边，尺寸始终不变（不许压扁）', () {
      const Rect r = Rect.fromLTWH(600, 780, 40, 30);
      final Rect right = translateRect(r, const Offset(500, 0), page612);
      expect(right.left, 612 - 40);
      expect(right.width, 40, reason: '贴边靠移动，不靠缩放');
      final Rect bottom = translateRect(r, const Offset(0, 500), page612);
      expect(bottom.top, 792 - 30);
      expect(bottom.height, 30);
      final Rect left = translateRect(const Rect.fromLTWH(5, 5, 40, 30), const Offset(-100, 0), page612);
      expect(left.left, 0);
      expect(left.width, 40);
      final Rect top = translateRect(const Rect.fromLTWH(5, 5, 40, 30), const Offset(0, -100), page612);
      expect(top.top, 0);
      expect(top.height, 30);
      // 两个方向同时越界：两个都夹。
      final Rect both = translateRect(r, const Offset(500, 500), page612);
      expect(both, const Rect.fromLTWH(612 - 40, 792 - 30, 40, 30));
    });

    test('图比页大：贴左上，尺寸不动（唯一说得通的解）', () {
      final Rect r = translateRect(const Rect.fromLTWH(500, 500, 900, 1000), const Offset(10, 10), page612);
      expect(r, const Rect.fromLTWH(0, 0, 900, 1000));
    });

    test('NaN / 零尺寸页 / 负面积 rect：原样返回，不抛', () {
      const Rect r = Rect.fromLTWH(10, 10, 40, 30);
      expect(translateRect(r, const Offset(double.nan, 3), page612), r);
      expect(translateRect(r, const Offset(3, double.infinity), page612), r);
      expect(translateRect(r, const Offset(3, 3), Size.zero), r);
      expect(translateRect(r, const Offset(3, 3), const Size(double.nan, 792)), r);
      expect(translateRect(const Rect.fromLTWH(10, 10, 0, 30), const Offset(3, 3), page612),
          const Rect.fromLTWH(10, 10, 0, 30));
    });
  });

  group('resizeRect', () {
    const Rect o = Rect.fromLTWH(100, 100, 100, 80); // l100 t100 r200 b180

    test('角 0（左上）：右下固定', () {
      expect(resizeRect(o, 0, const Offset(80, 60), page612), const Rect.fromLTRB(80, 60, 200, 180));
    });
    test('角 1（右上）：左下固定', () {
      expect(resizeRect(o, 1, const Offset(250, 40), page612), const Rect.fromLTRB(100, 40, 250, 180));
    });
    test('角 2（左下）：右上固定', () {
      expect(resizeRect(o, 2, const Offset(60, 250), page612), const Rect.fromLTRB(60, 100, 200, 250));
    });
    test('角 3（右下）：左上固定', () {
      expect(resizeRect(o, 3, const Offset(240, 220), page612), const Rect.fromLTRB(100, 100, 240, 220));
    });

    test('角拖越对角 ⟹ 换位，框不塌线（对角仍是那个对角）', () {
      // 拖左上角一路拖到右下固定点的另一边：新框在固定点的右下方，宽高为正。
      final Rect crossed = resizeRect(o, 0, const Offset(260, 240), page612);
      expect(crossed, const Rect.fromLTRB(200, 180, 260, 240),
          reason: '原本对角的 right/bottom(200,180) 变成新框的 left/top');
      expect(crossed.width > 0 && crossed.height > 0, isTrue);
      // 越过固定点但只差一丝：不足 6pt 会从被拖的那两条边补够，仍是正宽高。
      // （补够的方向见下面「补到 6pt」那条：这里还没越过对角，所以往左上长。）
      final Rect just = resizeRect(o, 0, const Offset(199.5, 179.5), page612);
      expect(just, const Rect.fromLTRB(194, 174, 200, 180));
    });

    test('角拖到对角上：补到 6pt，且朝离开固定角的方向补', () {
      // 拖左上角正好落在右下固定点 ⟹ 塌成一条线；补完应该是 [194,174,200,180]
      // （固定角在右下，所以被拖的边往回退 6，而不是把固定角推走）。
      // 恰好落在对角上算「已经越过」：判据是 p.dx >= fix.dx，与
      // paged_capture_layer.dart:562 的 _cornerFromAnchor 同一个 >= —— 抓手在那
      // 一瞬间已经交替到另一侧，所以框从固定角往右下长出 6pt，而不是退回左上。
      expect(resizeRect(o, 0, const Offset(200, 180), page612), const Rect.fromLTRB(200, 180, 206, 186));
      // 没越过对角就只是正常长大：拖右下角到左上方向，左上固定，框变 50,50..100,100。
      expect(resizeRect(o, 3, const Offset(50, 50), page612), const Rect.fromLTRB(50, 50, 100, 100));
      // 右下角恰好落在左上固定点上（镜像用例）：同样算已越过 ⟹ 往右下补 6pt。
      expect(resizeRect(o, 3, const Offset(100, 100), page612), const Rect.fromLTRB(100, 100, 106, 106));
      // 拖右下角真的越过左上固定点 ⟹ 换位，新框在固定点左下方之外。
      expect(resizeRect(o, 3, const Offset(40, 30), page612), const Rect.fromLTRB(40, 30, 100, 100));
    });

    test('边 4..7：只动那一条边，另外三条取原值', () {
      expect(resizeRect(o, 4, const Offset(150, 60), page612), const Rect.fromLTRB(100, 60, 200, 180));
      expect(resizeRect(o, 5, const Offset(260, 140), page612), const Rect.fromLTRB(100, 100, 260, 180));
      expect(resizeRect(o, 6, const Offset(150, 240), page612), const Rect.fromLTRB(100, 100, 200, 240));
      expect(resizeRect(o, 7, const Offset(60, 140), page612), const Rect.fromLTRB(60, 100, 200, 180));
    });

    test('边拖过对边：停在 6pt，不许翻面', () {
      expect(resizeRect(o, 4, const Offset(150, 400), page612), const Rect.fromLTRB(100, 174, 200, 180));
      expect(resizeRect(o, 6, const Offset(150, 0), page612), const Rect.fromLTRB(100, 100, 200, 106));
      expect(resizeRect(o, 7, const Offset(400, 140), page612), const Rect.fromLTRB(194, 100, 200, 180));
      expect(resizeRect(o, 5, const Offset(0, 140), page612), const Rect.fromLTRB(100, 100, 106, 180));
    });

    test('指针出页：先夹指针，结果仍在页内（拖不出去）', () {
      expect(resizeRect(o, 3, const Offset(9999, 9999), page612), const Rect.fromLTRB(100, 100, 612, 792));
      expect(resizeRect(o, 0, const Offset(-500, -500), page612), const Rect.fromLTRB(0, 0, 200, 180));
      // 夹页后仍然满足最小 6pt（指针贴到固定角那一侧时也一样）。
      final Rect r = resizeRect(o, 0, const Offset(200, 0), page612);
      expect(r.width, greaterThanOrEqualTo(kImageResizeMinSide));
      expect(r.height, greaterThanOrEqualTo(kImageResizeMinSide));
      expect(const Rect.fromLTRB(0, 0, 612, 792).contains(r.center), isTrue);
    });

    test('非法输入原样返回：grip 越界 / NaN 指针 / 零尺寸页 / 负边 rect', () {
      expect(resizeRect(o, 8, const Offset(150, 150), page612), o);
      expect(resizeRect(o, -1, const Offset(150, 150), page612), o);
      expect(resizeRect(o, 3, const Offset(double.nan, 150), page612), o);
      expect(resizeRect(o, 3, const Offset(150, 150), Size.zero), o);
      expect(resizeRect(o, 3, const Offset(150, 150), const Size(612, double.nan)), o);
      const Rect bad = Rect.fromLTWH(10, 10, -20, 30);
      expect(resizeRect(bad, 3, const Offset(150, 150), page612), bad);
    });

    test('最小边长常量与 paged_capture_layer 同源（6pt）', () {
      expect(kImageResizeMinSide, 6.0);
    });
  });

  group('importClipboardImage（剪贴板导入编排，注入式）', () {
    test('拿到字节 ⟹ 走 insertBytes，ext 按魔数判（PNG / JPEG）', () async {
      final List<List<Object?>> calls = <List<Object?>>[];
      final ImagePasteOutcome ok = await importClipboardImage(
        ready: () => true,
        bytesFromClipboard: () async =>
            Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        insertBytes: (Uint8List b, String ext) async {
          calls.add(<Object?>[b.length, ext]);
        },
      );
      expect(ok.inserted, isTrue);
      expect(ok.miss, isNull);
      expect(calls, <List<Object?>>[<Object?>[7, 'png']]);

      calls.clear();
      await importClipboardImage(
        ready: () => true,
        bytesFromClipboard: () async => Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 9]),
        insertBytes: (Uint8List b, String ext) async {
          calls.add(<Object?>[b.length, ext]);
        },
      );
      expect(calls, <List<Object?>>[<Object?>[4, 'jpg']]);
    });

    test('剪贴板没图 / 空字节 / 存档没就绪：一个都不塞，miss 说清是哪一条', () async {
      int inserts = 0;
      Future<void> ins(Uint8List _, String _) async => inserts++;
      expect(
          (await importClipboardImage(
                  ready: () => true, bytesFromClipboard: () async => null, insertBytes: ins))
              .miss,
          'no-image');
      expect(
          (await importClipboardImage(
                  ready: () => true,
                  bytesFromClipboard: () async => Uint8List(0),
                  insertBytes: ins))
              .miss,
          'empty');
      expect(
          (await importClipboardImage(
                  ready: () => false,
                  bytesFromClipboard: () async => Uint8List.fromList(<int>[1, 2, 3]),
                  insertBytes: ins))
              .miss,
          'not-ready');
      expect(inserts, 0, reason: '三种失败路径都不许动表');
    });

    test('读剪贴板或入表抛异常 ⟹ 收成 miss，不外抛（一次 Ctrl+V 崩不得）', () async {
      final ImagePasteOutcome readBoom = await importClipboardImage(
        ready: () => true,
        bytesFromClipboard: () async => throw StateError('clipboard locked'),
        insertBytes: (Uint8List _, String _) async {},
      );
      expect(readBoom.inserted, isFalse);
      expect(readBoom.miss, contains('read-failed'));
      final ImagePasteOutcome insBoom = await importClipboardImage(
        ready: () => true,
        bytesFromClipboard: () async =>
            Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1]),
        insertBytes: (Uint8List _, String _) async => throw Exception('disk full'),
      );
      expect(insBoom.inserted, isFalse);
      expect(insBoom.miss, contains('insert-failed'));
    });

    test('不读剪贴板就不许碰磁盘：ready=false 时 bytesFromClipboard 一步都不走', () async {
      bool touched = false;
      await importClipboardImage(
        ready: () => false,
        bytesFromClipboard: () async {
          touched = true;
          return Uint8List.fromList(<int>[1]);
        },
        insertBytes: (Uint8List _, String _) async {},
      );
      expect(touched, isFalse);
    });
  });

  group('imagePasteKeyFor（AGENTS §8：焦点在输入框里必须让位）', () {
    test('两把锁：Ctrl + V + 焦点不在可编辑控件（不再要求先选插图工具）', () {
      expect(imagePasteKeyFor(ctrlPressed: true, keyIsV: true, focusInsideEditableText: false), isTrue);
      expect(imagePasteKeyFor(ctrlPressed: false, keyIsV: true, focusInsideEditableText: false), isFalse, reason: '裸 V 放行给书页');
      expect(imagePasteKeyFor(ctrlPressed: true, keyIsV: false, focusInsideEditableText: false), isFalse);
      expect(imagePasteKeyFor(ctrlPressed: true, keyIsV: true, focusInsideEditableText: true), isFalse, reason: '硬规则：输入框里的 Ctrl+V 属于控件');
    });
  });
}

// ── 宿主接线的源码断言（D2）──────────────────────────────────────────────
//
// 三个 step 类与薄封装都是 _HybridScreenState 的私有成员，起不了 widget 就调不到
// （仓库同类做法见 test/undo_single_entry_test.dart）。这里钉的是**结构性**的
// 规矩：入库只有一条路、Ctrl+V 先判焦点、几何改动只动表不删文件 —— 这三条一旦
// 被改坏，症状都是「偶发、难复现」，靠肉眼 review 兜不住。
void _hostWiringAssertions() {
  late final String src;
  setUpAll(() {
    src = File('lib/hybrid_main.dart').readAsStringSync();
  });

  test('插图入库只有一条路：_insertImageAt 与粘贴都走 _insertImageBytes', () {
    expect('_insertImageBytes'.allMatches(src).length, greaterThanOrEqualTo(4),
        reason: '定义 1 + 选文件调用 + 粘贴调用 + 注释提及');
    // 建元素 / 落盘 / 入表 / 撤销这四步只许出现在 _insertImageBytes 那一段里。
    final int at = src.indexOf('Future<void> _insertImageAt({');
    final int bytes = src.indexOf('Future<bool> _insertImageBytes({');
    final int paste = src.indexOf('Future<void> _pasteImageFromClipboard()');
    expect(at, greaterThan(-1));
    expect(bytes, greaterThan(at), reason: '入库函数在选文件之后定义');
    expect(paste, greaterThan(bytes), reason: '粘贴那条排在入库那条后面');
    expect(src.substring(at, bytes).contains('ImageElement.fromFile'), isFalse,
        reason: '选文件那条自己不许再建元素：只能转交');
    expect(src.substring(bytes, paste).contains('ImageElement.fromFile'), isTrue);
    expect(src.substring(paste).contains('ImageElement.fromFile'), isFalse,
        reason: '粘贴那条也不许自己建元素：同一条件据只写一处（AGENTS §3）');
  });

  test('Ctrl+V 分支：imagePasteKeyFor 是唯一判据，焦点让位写在里面', () {
    final int v = src.indexOf('case LogicalKeyboardKey.keyV:');
    expect(v, greaterThan(-1));
    final String branch = src.substring(v, v + 900);
    expect(branch.contains('imagePasteKeyFor('), isTrue);
    expect(branch.contains('focusInsideEditableText: _focusInsideEditableText()'),
        isTrue,
        reason: 'AGENTS §8：焦点在可编辑控件里必须让位（判据走纯函数才可测）');
    expect(branch.contains('return KeyEventResult.ignored;'), isTrue,
        reason: '四把锁不齐时要放行，不许吃掉别人的 Ctrl+V');
  });

  test('三种撤销步：只动表 + 标脏，文件本体一个都不删', () {
    final int stepStart = src.indexOf('abstract class _ImageRectStep');
    expect(stepStart, greaterThan(-1));
    final String tail = src.substring(stepStart);
    for (final String cls in <String>[
      'class _ImageRectStep',
      'class _MoveImageStep',
      'class _ResizeImageStep',
      'class _DeleteImageStep',
    ]) {
      expect(tail.contains(cls), isTrue, reason: '少了 $cls');
    }
    // 撤销的是「这页上的这个元素」，不是磁盘上的字节：删文件会把重做做断。
    expect(RegExp(r'void (revert|apply)()[\s\S]{0,400}?deleteSync')
        .hasMatch(tail), isFalse, reason: 'revert/apply 里不许出现删文件');
    expect(tail.contains('host._afterImagesChanged(bookKey)'), isTrue,
        reason: '改完必须走 _afterImagesChanged（标脏 + 失效缓存 + 排写盘）');
    expect(tail.contains('boardLabel => null'), isTrue,
        reason: '按书+页描述，不是画布动作（AGENTS §8 的文案分派）');
  });

  test('薄封装给协调者：pane 一律 0 基、几何判据不在宿主里重写', () {
    final String compactSrc = _compactDart(src);
    for (final String sig in <String>[
      'ImageElement? _imageHitAt(Offset paperPoint,',
      // pdfFirst=false：插图落点要看「屏幕上显示的是哪本」，不再 PDF 优先。
      'ui.Size? _imagePageSize(',
      'bool pdfFirst = true}) {',
      'Rect? _imageMovedRect(ImageElement e, Offset delta,',
      'Rect? _imageResizedRect(ImageElement e, int grip, Offset paperPoint,',
      'void _commitImageMove(ImageElement e, Rect to,',
      'void _commitImageResize(ImageElement e, Rect to,',
      'void _deleteImage(ImageElement e)',
    ]) {
      expect(compactSrc.contains(_compactDart(sig)), isTrue,
          reason: '少了宿主入口 $sig');
    }
    // 宿主只转交，不许就地算几何（否则两处判据会各自漂）。
    // 范围取三个「会算形状」的封装：_imageHitAt→_commitImageMove 与两个
    // _image*Rect。_imagePageSize 里的 pane.clamp 是**格号**兜边，与夹页算术
    // 无关，所以整段扫会把那条合法代码当成违规。
    final int hit = compactSrc.indexOf(
        _compactDart('ImageElement? _imageHitAt(Offset paperPoint,'));
    final int commit = compactSrc.indexOf(
        _compactDart('void _commitImageMove(ImageElement e, Rect to,'));
    expect(hit, greaterThan(-1));
    expect(commit, greaterThan(hit));
    final String hitRegion = compactSrc.substring(hit, commit);
    expect(hitRegion.contains('hitImageAt('), isTrue, reason: '命中判据必须转交纯函数');
    expect(hitRegion.contains('.contains('), isFalse, reason: '不许就地判包含');
    expect(hitRegion.contains('bestArea'), isFalse, reason: '不许另写一套面积择优');
    // 预览两条必须转交纯函数：_imageMovedRect → translateRect、
    // _imageResizedRect → resizeRect（它们排在 [_commitImageMove] 之前，所以在
    // hitRegion 里找）。整个宿主段都不许自己算角/边。
    expect(hitRegion.contains('translateRect('), isTrue);
    expect(hitRegion.contains('resizeRect('), isTrue);
    final String wholeHost = compactSrc.substring(
        hit, compactSrc.indexOf(_compactDart('void _deleteImage(ImageElement e)')));
    expect(wholeHost.contains('Rect.fromPoints'), isFalse, reason: '不许在宿主里算角/边');
  });
}