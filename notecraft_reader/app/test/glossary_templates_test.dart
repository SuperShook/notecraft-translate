import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/glossary_templates.dart';

void main() {
  test('模板库解码：空/坏数据回退内置模板（量子力学/经济学/通用）', () {
    final List<GlossaryTemplate> a = decodeGlossaryTemplates(null);
    expect(a.length, kBuiltinGlossaryTemplates.length);
    expect(a.any((GlossaryTemplate t) => t.name == '量子力学'), isTrue);
    expect(a.any((GlossaryTemplate t) => t.name == '经济学'), isTrue);
    final List<GlossaryTemplate> b = decodeGlossaryTemplates('{bad json');
    expect(b.length, kBuiltinGlossaryTemplates.length);
    final List<GlossaryTemplate> round = decodeGlossaryTemplates(
      encodeGlossaryTemplates(<GlossaryTemplate>[
        const GlossaryTemplate(id: 'x', name: '自定义', text: 'loss = 损失'),
      ]),
    );
    expect(round.single.name, '自定义');
    expect(round.single.text, 'loss = 损失');
  });

  test('按书绑定：本书绑定优先，其次全局默认，最后第一个模板', () {
    const List<GlossaryTemplate> ts = <GlossaryTemplate>[
      GlossaryTemplate(id: 'q', name: '量子力学', text: 'qubit = 量子比特'),
      GlossaryTemplate(id: 'e', name: '经济学', text: 'inflation = 通货膨胀'),
    ];
    final Map<String, String> bind = <String, String>{'quantum_book': 'q'};
    expect(
      templateForBook(
        templates: ts,
        bindings: bind,
        activeId: 'e',
        bookKey: 'quantum_book',
      ).id,
      'q',
    );
    expect(
      templateForBook(
        templates: ts,
        bindings: bind,
        activeId: 'e',
        bookKey: 'econ_book',
      ).id,
      'e',
    );
    expect(
      templateForBook(
        templates: ts,
        bindings: bind,
        activeId: 'missing',
        bookKey: 'other',
      ).id,
      'q',
    );
  });

  test('导入归一：等号/箭头/冒号/CSV/TSV 都转成 原文 = 译法，注释与坏行丢弃', () {
    const String raw =
        '# comment\nwave function = 波函数\ninflation → 通货膨胀\nGDP: 国内生产总值\nterm,译法\nloss\t损失\nbadline\nempty = \n';
    final String out = normalizeImportedGlossary(raw);
    expect(out.split('\n'), <String>[
      'wave function = 波函数',
      'inflation = 通货膨胀',
      'GDP = 国内生产总值',
      'term = 译法',
      'loss = 损失',
    ]);
  });

  test('默认模板永远是通用（空白），即使旧持久化里量子力学排第一/active 为空', () {
    const List<GlossaryTemplate> legacyOrder = <GlossaryTemplate>[
      GlossaryTemplate(
        id: 'builtin:quantum',
        name: '量子力学',
        text: 'qubit = 量子比特',
      ),
      GlossaryTemplate(id: 'builtin:general', name: '通用（空白）', text: ''),
    ];
    expect(defaultGlossaryTemplate(legacyOrder).id, 'builtin:general');
    expect(kBuiltinGlossaryTemplates.first.id, 'builtin:general');
    expect(
      templateForBook(
        templates: legacyOrder,
        bindings: const <String, String>{},
        activeId: '',
        bookKey: 'brand_new_book',
      ).id,
      'builtin:general',
    );
  });

  test('导入解析：txt/csv 归一；JSON 模板数组/字典/平铺映射；认不出返回 null', () {
    final GlossaryImport? txt = parseGlossaryImport(
      'econ.txt',
      'inflation = 通货膨胀\nbad\nGDP: 国内生产总值',
    );
    expect(txt, isNotNull);
    expect(txt!.format, 'text');
    expect(txt.templates.single.name, 'econ');
    expect(txt.templates.single.text, 'inflation = 通货膨胀\nGDP = 国内生产总值');
    expect(txt.skippedLines, 1);
    final GlossaryImport? arr = parseGlossaryImport(
      'pack.json',
      '[{"name":"物理","text":"spin = 自旋"},{"name":"化学","text":"acid = 酸"}]',
    );
    expect(arr, isNotNull);
    expect(arr!.templates.length, 2);
    expect(arr.templates.first.name, '物理');
    expect(arr.templates.first.text, 'spin = 自旋');
    final GlossaryImport? map = parseGlossaryImport(
      'terms.json',
      '{"qubit":"量子比特","spin":"自旋"}',
    );
    expect(map, isNotNull);
    expect(map!.templates.single.text, contains('qubit = 量子比特'));
    expect(parseGlossaryImport('bad.txt', 'no separator here\n'), isNull);
    expect(parseGlossaryImport('bad.json', '{not json'), isNull);
  });
}
