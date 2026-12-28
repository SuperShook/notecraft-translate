// 双栏目录的阅读顺序：栏优先，而不是行优先。
//
// 背景（实测）：双栏目录页上，左栏最后一条与右栏第一条同处一个 y 带，
// 按行合并会把两条标题粘成一行——big_03（《机械设计实用机构与装置图册》）
// p14 的「15.I 控制系统中差速卷简的应用…36 15.8 防止过载的限制器…443」。
// 修法见 toc_parser.dart 的 detectTocColumnGutter / groupTocSpanRows。
import 'package:flutter_ocr/toc/toc.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> sp(String text, double x0, double y0, double x1, double y1) =>
    <String, Object?>{'text': text, 'bbox_px': <double>[x0, y0, x1, y1]};

Map<String, Object?> pageOf(List<Map<String, Object?>> spans) =>
    <String, Object?>{'spans': spans};

List<String> texts(List<MergedLine> lines) =>
    lines.map((MergedLine l) => l.text).toList();

/// 双栏页：栏缝 [600, 680]，左栏 80..600，右栏 680..1160。
/// 每行 = 标题 span + 页码 span（页码是该栏自己的，不是右侧统一页码列）。
List<Map<String, Object?>> twoColumnRow(
  String left,
  String leftPage,
  String right,
  String rightPage,
  double y,
) =>
    <Map<String, Object?>>[
      sp(left, 80, y, 520, y + 24),
      sp(leftPage, 560, y, 596, y + 24),
      sp(right, 720, y, 1100, y + 24),
      sp(rightPage, 1120, y, 1156, y + 24),
    ];

void main() {
  group('双栏目录：栏优先阅读顺序', () {
    test('左右两栏各自成行：整栏读完才读右栏，不按行交错', () {
      final lines = mergeLineSpans(pageOf(<Map<String, Object?>>[
        ...twoColumnRow('第1章 绪论', '12', '第5章 方法', '45', 100),
        ...twoColumnRow('第2章 材料', '30', '第6章 结果', '60', 130),
        ...twoColumnRow('第3章 工艺', '44', '第7章 讨论', '72', 160),
        ...twoColumnRow('第4章 装配', '51', '第8章 结论', '80', 190),
      ]));
      expect(lines.length, 8);
      expect(texts(lines), <String>[
        '第1章 绪论 12',
        '第2章 材料 30',
        '第3章 工艺 44',
        '第4章 装配 51',
        '第5章 方法 45',
        '第6章 结果 60',
        '第7章 讨论 72',
        '第8章 结论 80',
      ]);
    });

    test('居中的章标题横跨栏缝：整行单独成行，并把上下两段各自按栏排', () {
      final lines = mergeLineSpans(pageOf(<Map<String, Object?>>[
        ...twoColumnRow('15.1 张紧', '436', '15.8 限制器', '443', 100),
        ...twoColumnRow('15.2 反转', '438', '15.9 制动', '444', 130),
        ...twoColumnRow('15.3 印刷机', '439', '15.10 拉力', '445', 160),
        // 章标题被 OCR 切成两块，只有右边那块越过了栏缝两侧。
        sp('17', 470, 400, 502, 424),
        sp('／3D数字样机和仿真', 560, 400, 830, 424),
        ...twoColumnRow('17.1 简介', '496', '17.6 工具', '499', 460),
        ...twoColumnRow('17.2 术语', '503', '17.7 文件类型', '500', 490),
        ...twoColumnRow('17.3 制图', '496', '17.8 辅助工程', '501', 520),
      ]));
      // 章标题仍然是一条（跨栏块整行吐出），没有被拆进左右两栏。
      expect(texts(lines).contains('17 ／3D数字样机和仿真'), isTrue);
      final iHead = texts(lines).indexOf('17 ／3D数字样机和仿真');
      expect(texts(lines).sublist(0, iHead), <String>[
        '15.1 张紧 436',
        '15.2 反转 438',
        '15.3 印刷机 439',
        '15.8 限制器 443',
        '15.9 制动 444',
        '15.10 拉力 445',
      ]);
      expect(texts(lines).sublist(iHead + 1), <String>[
        '17.1 简介 496',
        '17.2 术语 503',
        '17.3 制图 496',
        '17.6 工具 499',
        '17.7 文件类型 500',
        '17.8 辅助工程 501',
      ]);
    });

    test('columns: false 退回按行合并（目录页判定用这个档）', () {
      final spans = <Map<String, Object?>>[
        ...twoColumnRow('第1章 绪论', '12', '第5章 方法', '45', 100),
        ...twoColumnRow('第2章 材料', '30', '第6章 结果', '60', 130),
        ...twoColumnRow('第3章 工艺', '44', '第7章 讨论', '72', 160),
        ...twoColumnRow('第4章 装配', '51', '第8章 结论', '80', 190),
      ];
      expect(texts(mergeLineSpans(pageOf(spans), columns: false)), <String>[
        '第1章 绪论 12 第5章 方法 45',
        '第2章 材料 30 第6章 结果 60',
        '第3章 工艺 44 第7章 讨论 72',
        '第4章 装配 51 第8章 结论 80',
      ]);
    });
  });

  group('单栏目录：不误判成双栏', () {
    test('标题与右侧页码列之间有大空隙，仍是一条的宽行', () {
      final lines = mergeLineSpans(pageOf(<Map<String, Object?>>[
        sp('第一章 绪论', 80, 100, 480, 124),
        sp('12', 1000, 100, 1040, 124),
        sp('第二章 方法', 80, 130, 480, 154),
        sp('45', 1000, 130, 1040, 154),
        sp('第三章 工艺', 80, 160, 480, 184),
        sp('44', 1000, 160, 1040, 184),
        sp('第四章 装配', 80, 190, 480, 214),
        sp('51', 1000, 190, 1040, 214),
      ]));
      expect(texts(lines), <String>[
        '第一章 绪论 12',
        '第二章 方法 45',
        '第三章 工艺 44',
        '第四章 装配 51',
      ]);
    });

    test('带引导点的宽行（第一章 绪论 …… 12）不切开', () {
      final lines = mergeLineSpans(pageOf(<Map<String, Object?>>[
        sp('第一章 绪论', 80, 100, 300, 124),
        sp('．．．．．．', 320, 100, 900, 124),
        sp('12', 920, 100, 960, 124),
        sp('第二章 方法', 80, 130, 300, 154),
        sp('．．．．．．', 320, 130, 900, 154),
        sp('45', 920, 130, 960, 154),
      ]));
      expect(texts(lines), <String>[
        '第一章 绪论 ．．．．．． 12',
        '第二章 方法 ．．．．．． 45',
      ]);
    });
  });
}
