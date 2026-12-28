// test/ocr/reading_order_test.dart
// XY-Cut 阅读顺序排序的单测。
//
// 覆盖：空输入 / 单栏 / 双栏 / 三栏 / 跨栏标题 / 跨栏块插入垂直区间 /
//      无空隙退化 / 递归深度上限 / 嵌套分栏 / 不变量（坐标与文本不变）。
import 'package:flutter_ocr/ocr/reading_order.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试用的最小框：只需文本 + 包围盒（坐标不会被排序改动）。
class _B {
  final String text;
  final double x0, y0, x1, y1;
  const _B(this.text, this.x0, this.y0, this.x1, this.y1);
  List<double> get bbox => [x0, y0, x1, y1];
  @override
  String toString() => text;
}

List<_B> _sort(List<_B> items, {int maxDepth = 4}) =>
    sortByReadingOrder<_B>(items, bbox: (b) => b.bbox, maxDepth: maxDepth);

String _seq(Iterable<_B> items) => items.map((b) => b.text).join(' ');

/// 单栏页：一行一个框。
List<_B> _oneColumn() => [
      const _B('a1', 100, 100, 900, 130),
      const _B('a2', 100, 140, 900, 170),
      const _B('a3', 100, 180, 900, 210),
      const _B('a4', 100, 220, 900, 250),
    ];

/// 双栏页：左栏 x 100..460，右栏 x 540..900，四行同 y。
List<_B> _twoColumns() => [
      for (var i = 0; i < 4; i++) _B('L${i + 1}', 100, 300 + i * 40, 460, 330 + i * 40),
      for (var i = 0; i < 4; i++) _B('R${i + 1}', 540, 300 + i * 40, 900, 330 + i * 40),
    ];

/// 双栏页 + 通栏标题（标题宽度 ≈ 整页，横跨栏间空隙）。
List<_B> _twoColumnsWithTitle() => [
      const _B('T', 100, 100, 900, 140),
      ..._twoColumns(),
    ];

void main() {
  group('sortByReadingOrder 基本约定', () {
    test('空输入返回空列表', () {
      expect(_sort(const <_B>[]), isEmpty);
    });

    test('单元素原样返回', () {
      final one = <_B>[const _B('x', 10, 10, 20, 20)];
      final r = _sort(one);
      expect(r.length, 1);
      expect(identical(r.first, one.first), isTrue);
    });

    test('不改动输入列表本身，返回的元素是原对象（坐标与文本不变）', () {
      final items = _twoColumnsWithTitle();
      final before = [for (final b in items) [...b.bbox]];
      final beforeOrder = [for (final b in items) b.text];
      final r = _sort(items);

      // 输入列表未被就地排序/修改
      expect([for (final b in items) b.text], beforeOrder);
      for (var i = 0; i < items.length; i++) {
        expect(items[i].bbox, before[i], reason: '输入第 $i 个框的坐标被改动');
      }
      // 输出是同一批对象，坐标逐位相同
      expect(r.length, items.length);
      for (final b in r) {
        final src = items.firstWhere((e) => identical(e, b));
        expect(b.bbox, src.bbox);
      }
      expect(r.map((b) => b.text).toSet(), items.map((b) => b.text).toSet());
    });
  });

  group('单栏', () {
    test('乱序输入按 y 主序排好', () {
      final items = _oneColumn().reversed.toList();
      expect(_seq(_sort(items)), 'a1 a2 a3 a4');
    });

    test('同一行多个框按 x 次序（并且不会被误判成两栏）', () {
      final items = <_B>[
        const _B('a2', 240, 200, 400, 230),
        const _B('b1', 100, 240, 300, 270),
        const _B('a1', 100, 200, 200, 230),
      ];
      expect(_seq(_sort(items)), 'a1 a2 b1');
    });

    test('单栏里行尾参差不齐不会触发横切（不存在跨栏块）', () {
      final items = <_B>[
        const _B('s1', 100, 100, 420, 130),
        const _B('s2', 100, 140, 900, 170),
        const _B('s3', 100, 180, 380, 210),
      ];
      expect(_seq(_sort(items.reversed.toList())), 's1 s2 s3');
    });
  });

  group('双栏 / 三栏', () {
    test('双栏：左栏四行在上，右栏四行在下（不是行优先交错）', () {
      final items = _twoColumns();
      // 故意打乱成「光栅扫描」顺序：左1 右1 左2 右2 ...
      final raster = <_B>[];
      for (var i = 0; i < 4; i++) {
        raster.add(items[i]);
        raster.add(items[i + 4]);
      }
      expect(_seq(raster), 'L1 R1 L2 R2 L3 R3 L4 R4');
      expect(_seq(_sort(raster)), 'L1 L2 L3 L4 R1 R2 R3 R4');
    });

    test('双栏：输入本来就按行交错以外的方式乱序也稳定收拢', () {
      final items = _twoColumns();
      final shuffled = <_B>[items[7], items[1], items[5], items[0], items[6], items[3], items[2], items[4]];
      expect(_seq(_sort(shuffled)), 'L1 L2 L3 L4 R1 R2 R3 R4');
    });

    test('三栏：按 x 从左到右，栏内按 y', () {
      final items = <_B>[
        for (var i = 0; i < 2; i++) _B('C1r${i + 1}', 100, 200 + i * 40, 300, 230 + i * 40),
        for (var i = 0; i < 2; i++) _B('C2r${i + 1}', 400, 200 + i * 40, 600, 230 + i * 40),
        for (var i = 0; i < 2; i++) _B('C3r${i + 1}', 700, 200 + i * 40, 900, 230 + i * 40),
      ];
      final raster = <_B>[];
      for (var i = 0; i < 2; i++) {
        raster.add(items[i]);
        raster.add(items[i + 2]);
        raster.add(items[i + 4]);
      }
      expect(_seq(_sort(raster)), 'C1r1 C1r2 C2r1 C2r2 C3r1 C3r2');
    });
  });

  group('跨栏块（标题 / 通栏图）', () {
    test('通栏标题排在两栏内容之前', () {
      expect(_seq(_sort(_twoColumnsWithTitle())), 'T L1 L2 L3 L4 R1 R2 R3 R4');
    });

    test('通栏图按 y 插在它所属的垂直区间（上文 -> 图 -> 下文）', () {
      final items = <_B>[
        const _B('L1', 100, 200, 460, 230),
        const _B('L2', 100, 240, 460, 270),
        const _B('R1', 540, 200, 900, 230),
        const _B('R2', 540, 240, 900, 270),
        const _B('FIG', 100, 400, 900, 600),
        const _B('L3', 100, 700, 460, 730),
        const _B('R3', 540, 700, 900, 730),
      ];
      expect(_seq(_sort(items.reversed.toList())), 'L1 L2 R1 R2 FIG L3 R3');
    });

    test('跨栏块过多时不当作真分栏（退化为 y 主序）', () {
      final items = <_B>[
        const _B('a', 100, 100, 460, 130),
        const _B('b', 540, 100, 900, 130),
        const _B('c', 100, 140, 900, 170),
        const _B('d', 540, 180, 900, 210),
      ];
      // 只有一个窄框 + 三个横跨空隙的框 -> 跨栏块占比过高，不放行竖切
      expect(_seq(_sort(items)), 'a b c d');
    });
  });

  group('通栏标题 + 双栏（F5 版式）', () {
    // F5 的真实几何：内容 x 100..900，栏间距 96（左栏 100..452、右栏 548..900）。
    // 页眉 / 通栏标题 / 页脚都是居中块，且**标题宽度 ≈ 单栏宽度**——按宽度判断
    // 「通栏块」在 F5 上失效（标题 643px vs 单栏 629px），旧实现因此找不到栏间空隙，
    // 退化成「先 y 后 x」，两栏逐行交错。这里用同构的小页把这条路径钉住。
    List<_B> f5Page() {
      final items = <_B>[
        const _B('HEAD', 388, 60, 612, 85),
        const _B('TITLE', 324, 120, 676, 160),
      ];
      for (var i = 0; i < 15; i++) {
        items.add(_B('L${i + 1}', 100, 200 + i * 40, 452, 230 + i * 40));
        items.add(_B('R${i + 1}', 548, 200 + i * 40, 900, 230 + i * 40));
      }
      items.add(const _B('FOOT', 480, 840, 520, 865));
      return items;
    }

    String cols(String p, int n) =>
        [for (var i = 1; i <= n; i++) '$p$i'].join(' ');

    test('页眉 / 通栏标题 / 左栏 / 右栏 / 页脚：两栏整组输出，不逐行交错', () {
      final items = f5Page();
      // 输入按光栅扫描顺序：左1 右1 左2 右2 ...
      final raster = <_B>[items[0], items[1]];
      for (var i = 0; i < 15; i++) {
        raster.add(items[2 + i * 2]);
        raster.add(items[3 + i * 2]);
      }
      raster.add(items.last);
      expect(_seq(_sort(raster)),
          'HEAD TITLE ${cols('L', 15)} ${cols('R', 15)} FOOT');
    });

    test('通栏块只占 ~9% 时仍保持分栏（不因跨栏占比放弃）', () {
      // 3 个通栏块 / 33 个框 = 9%；旧实现按「宽框不进投影」的思路会失守
      final items = f5Page();
      final got = _sort(items.reversed.toList());
      expect(_seq(got), 'HEAD TITLE ${cols('L', 15)} ${cols('R', 15)} FOOT');
    });

    test('通栏标题在两栏中间：按 y 插回该垂直区间', () {
      final items = <_B>[const _B('TITLE', 324, 490, 676, 530)];
      for (var i = 1; i <= 7; i++) {
        items.add(_B('L$i', 100, 160 + i * 40, 452, 190 + i * 40));
        items.add(_B('R$i', 548, 160 + i * 40, 900, 190 + i * 40));
      }
      for (var i = 8; i <= 15; i++) {
        items.add(_B('L$i', 100, 160 + i * 40, 452, 190 + i * 40));
        items.add(_B('R$i', 548, 160 + i * 40, 900, 190 + i * 40));
      }
      expect(_seq(_sort(items)),
          '${cols('L', 7)} ${cols('R', 7)} TITLE ${cols('L', 15).split(' ').skip(7).join(' ')} ${cols('R', 15).split(' ').skip(7).join(' ')}');
    });

    test('上下堆叠的两组框不会被当成并排两栏', () {
      final items = <_B>[
        for (var i = 0; i < 3; i++) _B('R${i + 1}', 548, 200 + i * 40, 900, 230 + i * 40),
        for (var i = 0; i < 3; i++) _B('L${i + 1}', 100, 600 + i * 40, 452, 630 + i * 40),
      ];
      // 右组在上、左组在下：必须按 y 顺排，不能先输出「左栏」
      expect(_seq(_sort(items)), 'R1 R2 R3 L1 L2 L3');
    });

    test('单栏 + 居中页眉页脚：按 y 顺排，不触发分栏', () {
      final items = <_B>[
        const _B('HEAD', 380, 60, 620, 90),
        const _B('FOOT', 470, 700, 530, 725),
        for (var i = 1; i <= 10; i++) _B('b$i', 100, 110 + i * 40, 900, 140 + i * 40),
      ];
      expect(_seq(_sort(items)),
          'HEAD b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 FOOT');
    });
  });

  group('退化与深度上限', () {
    test('完全没有空隙（互相重叠）时 y 主序、x 次序', () {
      final items = <_B>[
        const _B('C', 20, 120, 60, 180),
        const _B('A', 0, 0, 100, 100),
        const _B('B', 50, 50, 150, 150),
      ];
      expect(_seq(_sort(items)), 'A B C');
    });

    test('空框列表 / 所有框同一位置也不崩', () {
      final same = <_B>[
        const _B('p', 10, 10, 50, 40),
        const _B('q', 10, 10, 50, 40),
      ];
      expect(_sort(same).length, 2);
      final zero = <_B>[
        const _B('z1', 10, 10, 10, 10),
        const _B('z2', 10, 10, 10, 10),
      ];
      expect(_sort(zero).length, 2);
    });

    test('maxDepth=0 完全不分栏（等价于 y 主序 = 旧行为）', () {
      final items = _twoColumns();
      final raster = <_B>[];
      for (var i = 0; i < 4; i++) {
        raster.add(items[i]);
        raster.add(items[i + 4]);
      }
      expect(_seq(_sort(raster, maxDepth: 0)), 'L1 R1 L2 R2 L3 R3 L4 R4');
    });

    test('maxDepth=1 够用于双栏（栏内退回 y 主序，结果仍正确）', () {
      final items = _twoColumns();
      expect(_seq(_sort(items.reversed.toList(), maxDepth: 1)),
          'L1 L2 L3 L4 R1 R2 R3 R4');
    });

    test('嵌套：右栏内部再分两栏，递归生效', () {
      final items = <_B>[
        for (var i = 0; i < 3; i++) _B('L${i + 1}', 100, 200 + i * 40, 400, 230 + i * 40),
        for (var i = 0; i < 3; i++) _B('S1${i + 1}', 500, 200 + i * 40, 680, 230 + i * 40),
        for (var i = 0; i < 3; i++) _B('S2${i + 1}', 720, 200 + i * 40, 900, 230 + i * 40),
      ];
      final raster = <_B>[];
      for (var i = 0; i < 3; i++) {
        raster.add(items[i]);
        raster.add(items[i + 3]);
        raster.add(items[i + 6]);
      }
      expect(_seq(_sort(raster)), 'L1 L2 L3 S11 S12 S13 S21 S22 S23');
    });
  });

  group('窄栏距（大 16 开书：栏间距 1.2%-1.9% 内容宽）', () {
    // 实测来源：现代主义烹调 第1卷（200 dpi）的栏间距只有 23-33 px = 1.3-1.9%
    // 内容宽，旧的 2% 门槛把整本书的双栏判据全部拒掉，退化成逐行交错。
    // 门槛降到 1.2% 后必须靠「两侧各自构成完整栏」把它与单栏行尾参差分开。

    /// 双栏窄栏距页：左栏 100..leftEnd，右栏 rightStart..rightEnd，
    /// 两栏各 8 行、行高 30、行距 60，两栏竖直范围完全一致（铺满整页）。
    List<_B> narrowTwoColumns({
      required double leftEnd,
      required double rightStart,
      required double rightEnd,
      int rows = 8,
    }) {
      final items = <_B>[];
      for (var i = 0; i < rows; i++) {
        final y = 100.0 + i * 60;
        items.add(_B('L${i + 1}', 100, y, leftEnd, y + 30));
        items.add(_B('R${i + 1}', rightStart, y, rightEnd, y + 30));
      }
      return items;
    }

    /// 光栅顺序（左1 右1 左2 右2 …）：修复前的实际输入顺序。
    List<_B> rasterOf(List<_B> items) => [
          for (var i = 0; i < items.length ~/ 2; i++) ...[items[i * 2], items[i * 2 + 1]],
        ];

    String cols8() => [
          for (var i = 1; i <= 8; i++) 'L$i',
          for (var i = 1; i <= 8; i++) 'R$i',
        ].join(' ');

    test('窄空隙 1.5% 但两侧都是完整栏 -> 应分栏', () {
      // 内容宽 1000（100..1100），空隙 15 px = 1.5% 内容宽
      final items = narrowTwoColumns(leftEnd: 600, rightStart: 615, rightEnd: 1100);
      expect(_seq(_sort(rasterOf(items))), cols8());
    });

    test('栏间距 1.2%（门槛临界）且两侧栏高足够 -> 应分栏', () {
      // 内容宽 980（100..1080），空隙 12 px = 1.22% 内容宽
      final items = narrowTwoColumns(leftEnd: 600, rightStart: 612, rightEnd: 1080);
      expect(_seq(_sort(items.reversed.toList())), cols8());
    });

    test('单栏行尾参差：1.5% 的空隙只留下一个孤立方块 -> 不应分栏', () {
      // 单栏 10 行（100..380），右侧 12 px 之外只有一块图/页码（y 与 s5 同行）。
      // 仅按宽度看这 12 px（1.5% 内容宽）够宽了，但右侧撑不起一栏：
      // 行数只有 1、墨迹竖直覆盖 30/390 ≈ 8% < 30%。
      final items = <_B>[
        for (var i = 0; i < 10; i++)
          _B('s${i + 1}', 100, 100 + i * 40, 380, 130 + i * 40),
        const _B('fig', 392, 260, 900, 290),
      ];
      expect(_seq(_sort(items.reversed.toList())),
          's1 s2 s3 s4 s5 fig s6 s7 s8 s9 s10');
    });

    test('单行跨过窄空隙（通栏行）不影响两栏判定', () {
      // 两栏 + 一行横跨栏间空隙（通栏末行）：容忍 1 个跨栏块，仍按栏输出
      final items = narrowTwoColumns(leftEnd: 600, rightStart: 615, rightEnd: 1100);
      final tail = _B('TAIL', 100, 640, 1100, 670);
      expect(_seq(_sort(rasterOf(items)..add(tail))), '${cols8()} TAIL');
    });
  });

  group('宽正文 + 窄侧栏（教材最常见的不对称版式）', () {
    /// 正文单栏 x100..800；侧栏 x815..1100 只占页面上部；
    /// 正文在侧栏下方回到通栏宽度 x100..1100。
    ///
    /// 这正是实测教材页的几何（跨栏空隙 1.5% 内容宽，侧栏竖直覆盖率 ≈29% < 30%）：
    /// 按「两侧各铺满 30% 页高」验必然失败，旧实现于是整页退化成逐行交错。
    List<_B> sidebarPage({double sideX = 815}) {
      final items = <_B>[];
      for (var i = 0; i < 11; i++) {
        items.add(_B('m${i + 1}', 100, 100 + i * 50, 800, 130 + i * 50));
      }
      for (var i = 0; i < 8; i++) {
        items.add(_B('s${i + 1}', sideX, 110 + i * 50, 1100, 140 + i * 50));
      }
      for (var i = 0; i < 9; i++) {
        items.add(_B('f${i + 1}', 100, 650 + i * 45, 1100, 680 + i * 45));
      }
      return items;
    }

    /// 光栅顺序（m1 s1 m2 s2 …）：det 出来的实际输入顺序。
    List<_B> raster(List<_B> items) => [...items]..sort((a, b) {
          final c = a.y0.compareTo(b.y0);
          return c != 0 ? c : a.x0.compareTo(b.x0);
        });

    final bodySeq = [
      for (var i = 1; i <= 11; i++) 'm${i}',
      for (var i = 1; i <= 9; i++) 'f${i}',
    ].join(' ');
    final sideSeq = [for (var i = 1; i <= 8; i++) 's${i}'].join(' ');

    test('窄空隙（1.5%）+ 侧栏只占上部：正文整段在前、侧栏成块在后', () {
      expect(_seq(_sort(raster(sidebarPage()))), '${bodySeq} ${sideSeq}');
    });

    test('跨栏空隙 3%（不被窄空隙门槛拦住）时同样按侧栏处理', () {
      expect(_seq(_sort(raster(sidebarPage(sideX: 830)).reversed.toList())),
          '${bodySeq} ${sideSeq}');
    });

    test('侧栏上方还有通栏标题：标题仍在最前', () {
      final items = <_B>[
        const _B('T', 100, 60, 1100, 90),
        for (var i = 0; i < 8; i++)
          _B('m${i + 1}', 100, 110 + i * 50, 800, 140 + i * 50),
        for (var i = 0; i < 6; i++)
          _B('s${i + 1}', 815, 120 + i * 50, 1100, 150 + i * 50),
        for (var i = 0; i < 8; i++)
          _B('f${i + 1}', 100, 520 + i * 45, 1100, 550 + i * 45),
      ];
      final got = _seq(_sort(raster(items)));
      expect(got.split(' ').first, 'T');
      expect(got, contains('m1 m2 m3 m4 m5 m6 m7 m8'));
      expect(got, endsWith('s6'));
    });
  });

  group('双栏区 + 通栏区上下分段', () {
    /// 上半双栏（左 x100..640 / 右 x680..1100，两栏同高），下半通栏 x100..1100。
    /// 整页 x 投影里没有一条全高栏间空隙（下半的通栏行压住了它），旧实现
    /// 因为「压住空隙的框超过容忍量」直接放弃分栏 -> 逐行交错。
    List<_B> columnsThenFull() {
      final items = <_B>[];
      for (var i = 0; i < 10; i++) {
        items.add(_B('L${i + 1}', 100, 100 + i * 60, 640, 140 + i * 60));
        items.add(_B('R${i + 1}', 680, 110 + i * 58, 1100, 150 + i * 58));
      }
      for (var i = 0; i < 6; i++) {
        items.add(_B('F${i + 1}', 100, 720 + i * 50, 1100, 750 + i * 50));
      }
      return items;
    }

    test('先左栏整组、再右栏整组、最后通栏区', () {
      final raster = [...columnsThenFull()]..sort((a, b) {
          final c = a.y0.compareTo(b.y0);
          return c != 0 ? c : a.x0.compareTo(b.x0);
        });
      final want = [
        for (var i = 1; i <= 10; i++) 'L${i}',
        for (var i = 1; i <= 10; i++) 'R${i}',
        for (var i = 1; i <= 6; i++) 'F${i}',
      ].join(' ');
      expect(_seq(_sort(raster)), want);
    });
  });

  group('不该被切成两栏的版式（回归护栏）', () {
    /// 行首编号 + 正文（上半），左侧术语栏 + 正文（下半）：一条 4% 内容宽的
    /// 空隙横穿全页，左侧那一组其实是「上边的编号列 + 下边的术语栏」两段东西，
    /// 不是一条并排的栏。
    List<_B> numberedListPlusSidebar() {
      final items = <_B>[];
      for (var i = 0; i < 6; i++) {
        items.add(_B('n${i + 1}', 100, 100 + i * 60, 150, 130 + i * 60));
        items.add(_B('b${i + 1}', 160, 100 + i * 60, 900, 130 + i * 60));
      }
      for (var i = 0; i < 6; i++) {
        items.add(_B('s${i + 1}', 100, 700 + i * 60, 500, 730 + i * 60));
        items.add(_B('c${i + 1}', 540, 700 + i * 60, 900, 730 + i * 60));
      }
      return items;
    }

    test('保持旧行为：按 y 主序排（不把编号列和术语栏并成一栏）', () {
      final raster = [...numberedListPlusSidebar()]..sort((a, b) {
          final c = a.y0.compareTo(b.y0);
          return c != 0 ? c : a.x0.compareTo(b.x0);
        });
      final got = _sort(raster);
      expect(_seq(got.take(4)), 'n1 b1 n2 b2');
      // 上半的编号列不会被当成「左栏」整体挤到前面：s1 不会出现在 n1 之前
      expect(_seq(got.take(1)), 'n1');
      expect(_seq(got.skip(12).take(6)), 's1 s2 s3 s4 s5 s6');
    });

    test('对角分布的两块（不是并排两栏）不会被切成两栏', () {
      final items = <_B>[
        for (var i = 0; i < 5; i++)
          _B('a${i + 1}', 100, 100 + i * 60, 600, 130 + i * 60),
        for (var i = 0; i < 5; i++)
          _B('b${i + 1}', 700, 900 + i * 60, 1100, 930 + i * 60),
      ];
      final raster = [...items]..sort((a, b) => a.y0.compareTo(b.y0));
      expect(_seq(_sort(raster)), 'a1 a2 a3 a4 a5 b1 b2 b3 b4 b5');
    });
  });

  // 横带切分（_yBands）的门槛：空白要宽到「版块级」才切。
  //
  // 教材/期刊正文是逐行对齐的，每两行之间都有一条 7–11 px 的零跨越空白带（行距）。
  // 按「有空白就切」会把整页切成几十条单行带，每条带里只剩一两行，竖切再也凑不出
  // 「并排两栏」，双栏页退化成逐行交错（左1 右1 左2 …）。这里的三条用例把门槛的
  // 两侧都钉住：行距必须不切、版块分界必须切、以及 p60/p42 那种上下通栏夹中间双栏。
  group('横带切分门槛（版块级空白 vs 行距）', () {
    const double h = 30; // 框高：行距 8 px = 0.27 倍行高（< 0.3），版块空白 32 px = 1.07 倍
    const double rowGap = 8;

    /// 上块三栏（3 行）+ 下块双栏（2 行），块内行距 [rowGap]。
    /// 两块的分栏位置不同（三栏空隙在 340/620，双栏空隙在 480），所以整页的 x 投影
    /// 里没有一条通到底的栏间空隙——横带切分是唯一能分开它们的手段。
    /// [blockGap] 是块间空白：>= 0.3 倍行高（9 px）才算版块分界。
    List<_B> stackedBlocks({required double blockGap}) {
      final items = <_B>[];
      for (var i = 0; i < 3; i++) {
        final y = 100 + i * (h + rowGap);
        items.add(_B('A${i + 1}', 100, y, 340, y + h));
        items.add(_B('B${i + 1}', 380, y, 620, y + h));
        items.add(_B('C${i + 1}', 660, y, 900, y + h));
      }
      final y0 = 100 + 3 * (h + rowGap) - rowGap + blockGap;
      for (var i = 0; i < 2; i++) {
        final y = y0 + i * (h + rowGap);
        items.add(_B('D${i + 1}', 120, y, 480, y + h));
        items.add(_B('E${i + 1}', 550, y, 900, y + h));
      }
      return items;
    }

    List<_B> raster(List<_B> items) => [...items]..sort((a, b) {
        final c = a.y0.compareTo(b.y0);
        return c != 0 ? c : a.x0.compareTo(b.x0);
      });

    test('逐行基线网格（行距 8 px = 0.27 倍行高）不被当成版块分界', () {
      // 行距（8 px）不是版块分界：整块应当内部按栏整组输出，
      // 而不是「A1 B1 C1 / A2 B2 C2 / …」逐行交错。
      final want = [
        for (var i = 1; i <= 3; i++) 'A$i',
        for (var i = 1; i <= 3; i++) 'B$i',
        for (var i = 1; i <= 3; i++) 'C$i',
        'D1', 'D2', 'E1', 'E2',
      ].join(' ');
      expect(_seq(_sort(raster(stackedBlocks(blockGap: 32)))), want);
    });

    test('真实版块分界（空白 >= 0.3 倍行高）必须切分，行距级空白不切', () {
      // 块间 10 px >= 9 px（0.3 × 30）：切，两块各自成组。
      final split = [
        for (var i = 1; i <= 3; i++) 'A$i',
        for (var i = 1; i <= 3; i++) 'B$i',
        for (var i = 1; i <= 3; i++) 'C$i',
        'D1', 'D2', 'E1', 'E2',
      ].join(' ');
      // 块间 8 px < 9 px：不切，两块被并成一条带 → 逐行交错。
      const merged = 'A1 B1 C1 A2 B2 C2 A3 B3 C3 D1 E1 D2 E2';
      expect(_seq(_sort(raster(stackedBlocks(blockGap: 8)))), merged);
      expect(_seq(_sort(raster(stackedBlocks(blockGap: 10)))), split);
    });

    /// p60/p42 版式：上下通栏 + 中间双栏（双栏区两侧的通栏行让它没有全高的栏间空隙）。
    List<_B> fullColumnsFull() {
      final items = <_B>[];
      for (var i = 0; i < 2; i++) {
        items.add(_B('T${i + 1}', 100, 100 + i * (h + rowGap), 900,
            100 + i * (h + rowGap) + h));
      }
      for (var i = 0; i < 4; i++) {
        final y = 200 + i * (h + rowGap);
        items.add(_B('L${i + 1}', 120, y, 480, y + h));
        items.add(_B('R${i + 1}', 550, y, 900, y + h));
      }
      for (var i = 0; i < 3; i++) {
        items.add(_B('B${i + 1}', 100, 376 + i * (h + rowGap), 900,
            376 + i * (h + rowGap) + h));
      }
      return items;
    }

    test('p60/p42 版式（上下通栏 + 中间双栏）：通栏行在前、双栏左整组再右整组、通栏行在后', () {
      final want = [
        'T1', 'T2',
        for (var i = 1; i <= 4; i++) 'L$i',
        for (var i = 1; i <= 4; i++) 'R$i',
        'B1', 'B2', 'B3',
      ].join(' ');
      expect(_seq(_sort(raster(fullColumnsFull()))), want);
    });
  });

  group('行内参差（封面/页脚列表）不被误切为栏', () {
    // 实测来源：Countries and Concepts 封面的页脚城市名列表（3 行、每行 6-10 个
    // 单词、空格位置每行都不同）。旧 XY-Cut 在 x 投影上找到一条「空隙」把每行
    // 切成左右两段 → 按「栏」输出后整行顺序错乱（San Francisco, Boston, Columbus…）。
    test('三行参差列表：按行输出，行内按 x', () {
      final items = <_B>[
        const _B('A1', 100, 500, 140, 510),
        const _B('A2', 155, 500, 200, 510),
        const _B('A3', 215, 500, 260, 510),
        const _B('B1', 80, 516, 120, 526),
        const _B('B2', 140, 516, 190, 526),
        const _B('B3', 205, 516, 255, 526),
        const _B('B4', 270, 516, 320, 526),
        const _B('C1', 110, 532, 150, 542),
        const _B('C2', 165, 532, 222, 542),
        const _B('C3', 240, 532, 290, 542),
      ];
      final shuffled = <_B>[
        items[4], items[0], items[8], items[2], items[6],
        items[1], items[9], items[3], items[7], items[5],
      ];
      expect(_seq(_sort(shuffled)), 'A1 A2 A3 B1 B2 B3 B4 C1 C2 C3');
    });

    test('单行内的词（y 微小差异）按 x 排序，不被 minY 打乱', () {
      // 实测：San Francisco 与 Boston 的 minY 差 0.4pt（字母上伸不同）。
      final items = <_B>[
        const _B('SanFrancisco', 352, 573.4, 409, 580.4),
        const _B('Boston', 147, 573.0, 175, 580.0),
        const _B('Columbus', 185, 573.8, 228, 580.8),
      ];
      expect(_seq(_sort(items)), 'Boston Columbus SanFrancisco');
    });
  });
}
