import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/balloon_layout.dart';

const double _pageW = 600;
const double _pageH = 800;

BalloonInput _a(double y, {double h = 60, double x = 100, String id = ''}) =>
    BalloonInput(anchorX: x, anchorY: y, height: h, id: id);

void main() {
  group('常量照抄 WordCraft（216/9/6/5/3/12/18）', () {
    test('卡片宽 198、内容宽 185', () {
      const BalloonSpec s = BalloonSpec();
      expect(s.markupArea, 216);
      expect(s.cardWidth, 198);
      expect(s.innerWidth, 185);
      expect(s.minCard, 18);
    });
  });

  group('单张卡片：贴近锚点（顶端 = 锚点上方 10pt）', () {
    test('锚点在中间', () {
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[_a(300, id: 'c1')],
        pageWidth: _pageW,
        pageHeight: _pageH,
      );
      expect(r.placed.single.top, 290);
      expect(r.placed.single.rect.left, _pageW + 9);
      expect(r.placed.single.rect.width, 198);
    });

    test('锚点太靠顶：夹到 EDGE=12', () {
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[_a(20)],
        pageWidth: _pageW,
        pageHeight: _pageH,
      );
      expect(r.placed.single.top, 12);
    });
  });

  group('两张卡片：不许重叠（第二张 = 第一张底 + GAP）', () {
    test('锚点很近时被推开', () {
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[_a(300, h: 60), _a(305, h: 60)],
        pageWidth: _pageW,
        pageHeight: _pageH,
      );
      expect(r.placed.length, 2);
      expect(r.placed[1].top, r.placed[0].bottom + 6);
    });
  });

  group('靠页底：反扫把最后一张顶上来，不许出界', () {
    test('两张都在页内', () {
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[_a(700, h: 60), _a(760, h: 60)],
        pageWidth: _pageW,
        pageHeight: _pageH,
      );
      expect(r.placed.length, 2);
      for (final BalloonPlaced p in r.placed) {
        expect(p.bottom, lessThanOrEqualTo(_pageH - 12 + 0.5));
      }
    });
  });

  group('卡片过高：裁切到可用高度并标记 clipped', () {
    test('单张超高', () {
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[_a(300, h: 2000)],
        pageWidth: _pageW,
        pageHeight: _pageH,
      );
      final BalloonPlaced p = r.placed.single;
      expect(p.clipped, isTrue);
      expect(p.rect.height, lessThanOrEqualTo(_pageH - 24 + 0.5));
      expect(p.inputHeight, 2000);
    });
  });

  group('放不下：丢弃剩下的（不画到纸外）', () {
    test('塞 40 条，肯定有被丢的，且画出来的都在页内', () {
      final List<BalloonInput> many = <BalloonInput>[
        for (int i = 0; i < 40; i++) _a(100 + i * 2.0, h: 60),
      ];
      final BalloonLayout r = layoutBalloons(
        inputs: many,
        pageWidth: _pageW,
        pageHeight: _pageH,
      );
      expect(r.dropped, greaterThan(0));
      expect(r.placed.length + r.dropped, 40);
      for (final BalloonPlaced p in r.placed) {
        expect(p.bottom, lessThanOrEqualTo(_pageH - 12 + 0.5));
      }
    });
  });

  group('引线：高亮顶角 ↔ 卡片顶角（照 BookxNote 0x3AB500）', () {
    test('右侧：终点是卡片靠页那条边的顶角，无折点', () {
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[_a(300, id: 'c1')],
        pageWidth: _pageW,
        pageHeight: _pageH,
        // 与运行时同一口径：贴死页面（不传就是 WordCraft 的 9）
        spec: const BalloonSpec(side: 0),
      );
      final BalloonLeader l = r.leaders().single;
      // 没有 anchorRect 时退化用锚点本身
      expect(l.from, const Offset(100, 300));
      // 终点 = 卡片左缘（side=0 ⟹ 就是纸右缘）+ 卡片顶（锚点上方 10）
      expect(l.to, const Offset(_pageW, 290));
      // BookxNote 是一条直连，elbow 与终点重合
      expect(l.elbow, l.to);
    });

    test('起点取高亮外接框靠列那一侧的顶角（不是右下角）', () {
      // 这一条钉住「线的端点连到高亮上」：多行高亮时外接框的右下角会落在
      // 最宽那行的右缘 + 最后一行的底，最后一行偏短时点就飞出文字外。
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[
          BalloonInput(
            id: 'c1',
            anchorX: 100,
            anchorY: 300,
            height: 40,
            anchorRect: const Rect.fromLTRB(80, 270, 200, 320),
          ),
        ],
        pageWidth: _pageW,
        pageHeight: _pageH,
      );
      expect(r.leaders().single.from, const Offset(200, 270)); // topRight
    });
  });

  group('左侧模式：镜像（我们自己的扩展，Word 本身没有）', () {
    test('批注区在纸左缘外侧，卡片贴纸左缘', () {
      final BalloonLayout r = layoutBalloons(
        inputs: <BalloonInput>[_a(300)],
        pageWidth: _pageW, // 左侧模式下 = 纸的左缘
        pageHeight: _pageH,
        rightSide: false,
        spec: const BalloonSpec(side: 0),
      );
      // 边注区从纸左缘往左铺 216
      expect(r.markupRect.left, _pageW - 216);
      expect(r.markupRect.right, _pageW);
      // **卡片贴死纸缘，不留缝**（用户 2026-11-17：「批注框应该贴着页面」）
      expect(r.placed.single.rect.right, _pageW);
      // 引线终点 = 卡片靠页那条边（右侧模式是左边，左侧模式是右边）的顶角
      expect(r.leaders().single.to.dx, _pageW);
      expect(r.leaders().single.to.dy, r.placed.single.rect.top);
    });
  });
}
