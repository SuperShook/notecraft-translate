// PDF 路「双击已落成的截图框 → 看图窗」的判据与接线钉测。
//
// 宿主侧 _pdfCaptureTap / _captureRelOf 全在 _HybridScreenState 私有方法里
// （要 pdfium controller、_ink 笔画、_notes 树），widget 级测不动 ⟹ 这里钉
// 两层能钉的：
//   ① 纯函数 captureRectMatches（几何回退判据本体：逐边对齐 + 容差）。
//   ② 回退链的往返正确性：leaveRect 落的原始矩形（不截断）↔ 笔记 body 的
//      rect: 行（toStringAsFixed(2) 截断）经 captureFromBody 还原后必须互认；
//      挪过位的框必须互斥 —— 这就是「重启后笔画是新实例、链接表空了，双击
//      还能开图」的数学保证。
//   ③ 接线守卫（源码扫描，同 no_bare_calc_rect_test 的路子）：两处 PDF
//      _captureGate 的 tapFirst 链里 _pdfCaptureTap 必须在 _pdfImageTap
//      **之前**（先截图框、后页内图片）；命中判据落空前不许喂 _imgSecondTap
//      （落空不能吞点击、不许污染双击节奏）；第一击命中必须交还截图层。
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/capture_hit.dart';

/// _addCaptureNote 落 body 的同款写法：rect: 行按 toStringAsFixed(2) 截断。
String _bodyOf(String rel, Rect r) =>
    'img:' + rel + '\nrect:' +
        [r.left, r.top, r.width, r.height]
            .map((double v) => v.toStringAsFixed(2))
            .join(',') +
        '\n';

void main() {
  group('captureRectMatches（几何回退判据）', () {
    const Rect box = Rect.fromLTWH(120.5, 300.25, 640.0, 420.0);

    test('逐边全等 = true', () {
      expect(captureRectMatches(box, box), isTrue);
      expect(captureRectMatches(const Rect.fromLTWH(1, 2, 3, 4),
          const Rect.fromLTWH(1, 2, 3, 4)), isTrue);
    });

    test('每条边各自在容差内都算同一框（2pt 默认）', () {
      expect(captureRectMatches(
          const Rect.fromLTWH(122.5, 300.25, 640.0, 420.0), box), isTrue);
      expect(captureRectMatches(
          const Rect.fromLTWH(118.5, 300.25, 640.0, 420.0), box), isTrue);
      expect(captureRectMatches(
          const Rect.fromLTWH(120.5, 298.25, 640.0, 420.0), box), isTrue);
      expect(captureRectMatches(
          const Rect.fromLTWH(120.5, 302.25, 640.0, 420.0), box), isTrue);
      expect(captureRectMatches(
          const Rect.fromLTWH(120.5, 300.25, 641.9, 420.0), box), isTrue);
      expect(captureRectMatches(
          const Rect.fromLTWH(120.5, 300.25, 640.0, 418.1), box), isTrue);
    });

    test('任一条边出容差 = false（差 2.01 即拒）', () {
      expect(captureRectMatches(
          const Rect.fromLTWH(122.51, 300.25, 640.0, 420.0), box), isFalse);
      expect(captureRectMatches(
          const Rect.fromLTWH(120.5, 300.25, 640.0, 424.01), box), isFalse);
    });

    test('容差可传（嵌套小框挪 5pt：tol 2 拒、tol 8 收）', () {
      const Rect moved = Rect.fromLTWH(125.5, 300.25, 640.0, 420.0);
      expect(captureRectMatches(moved, box), isFalse);
      expect(captureRectMatches(moved, box, tol: 8.0), isTrue);
    });
  });

  group('重启回退链：rect: 行 ↔ 留痕框必须互认', () {
    test('高分辨率原始框经 2 位小数截断还原后互认（落盘往返）', () {
      // _rectHitOf 给的是笔画 start/end 的原始纸点（不截断）；
      // 笔记 body 的 rect: 行是 leaveRect 当时同一矩形的 toStringAsFixed(2)。
      const Rect raw = Rect.fromLTWH(340.126, 310.997, 200.004, 100.001);
      final CaptureRegion? r =
          captureFromBody(page: 3, body: _bodyOf('captures/cap-a.png', raw));
      expect(r, isNotNull);
      expect(captureRectMatches(r!.paperRect, raw), isTrue,
          reason: '截断差 ≤0.005pt，远小于 2pt 容差');
      expect(r.relPath, 'captures/cap-a.png');
    });

    test('框被调整过（挪 30pt）⟹ 旧笔记的 rect 不再互认', () {
      final Rect oldNote =
          captureFromBody(page: 3, body: _bodyOf('captures/cap-a.png',
              const Rect.fromLTWH(100, 100, 200, 120)))!
              .paperRect;
      expect(captureRectMatches(oldNote, const Rect.fromLTWH(130, 100, 200, 120)),
          isFalse);
    });

    test('同页多框：各自只认自己那条笔记（谁都不串）', () {
      final List<Rect> boxes = <Rect>[
        const Rect.fromLTWH(50, 60, 210, 130),
        const Rect.fromLTWH(320, 500, 210, 130),
      ];
      final List<CaptureRegion> notes = <CaptureRegion>[
        captureFromBody(page: 7, body: _bodyOf('captures/cap-1.png', boxes[0]))!,
        captureFromBody(page: 7, body: _bodyOf('captures/cap-2.png', boxes[1]))!,
      ];
      for (int i = 0; i < boxes.length; i++) {
        for (int j = 0; j < notes.length; j++) {
          expect(captureRectMatches(notes[j].paperRect, boxes[i]), i == j,
              reason: '框 $i 与笔记 $j 的认领关系');
        }
      }
    });
  });

  group('接线守卫（lib/hybrid_main.dart 源码扫描）', () {
    late List<String> lines;
    setUpAll(() {
      final File f = File('lib/hybrid_main.dart');
      expect(f.existsSync(), isTrue, reason: '在 app/ 目录下跑');
      lines = f.readAsLinesSync();
    });

    test('两处 PDF 看门链：_pdfCaptureTap 先于 _pdfImageTap', () {
      final List<int> cap = <int>[];
      final List<int> img = <int>[];
      for (int i = 0; i < lines.length; i++) {
        if (lines[i].contains('if (_pdfCaptureTap(pane, slot, g)) return true;')) {
          cap.add(i + 1);
        }
        if (lines[i].contains('return _pdfImageTap(pane, slot, g);')) {
          img.add(i + 1);
        }
      }
      expect(cap.length, 2, reason: '_pdfDualSlot 与 _pdfSlot 各一处');
      expect(img.length, 2);
      // 链序：图片行紧跟在截图行之后（同一个闭包体内、截图先 return）。
      for (int i = 0; i < 2; i++) {
        expect(img[i], cap[i] + 1,
            reason: '第 ${i + 1} 处：截图框必须先问，落空才轮到页内图片');
      }
    });

    test('_pdfCaptureTap：落空（未命中/无笔记）先 return，才许喂 _imgSecondTap', () {
      final int start =
          lines.indexWhere((String l) => l.startsWith('  bool _pdfCaptureTap('));
      expect(start, greaterThan(-1));
      final int gate = lines
          .indexWhere((String l) => l.contains('if (box == null || rel == null) return false;'), start);
      final int second =
          lines.indexWhere((String l) => l.contains('if (!_imgSecondTap(global))'), start);
      expect(gate, greaterThan(-1));
      expect(second, greaterThan(gate),
          reason: '判据落空不能污染双击节奏、不能吞第一击（看门照旧 gateUp/dispatchTap）');
    });

    test('_pdfCaptureTap：命中后的第一击交还截图层（dispatchTap + return true）', () {
      final int start =
          lines.indexWhere((String l) => l.startsWith('  bool _pdfCaptureTap('));
      final int second =
          lines.indexWhere((String l) => l.contains('if (!_imgSecondTap(global))'), start);
      expect(lines.skip(second).take(4).join('\n'),
          contains('PagedCaptureLayer.dispatchTap(global);'));
      expect(lines.skip(second).take(4).join('\n'), contains('return true;'));
    });
  });
}
