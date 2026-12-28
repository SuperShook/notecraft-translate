// 术语表模板库：分门别类、持久化、可编辑/导入、按书绑定。
//
// 旧版只有一个全局 `_translate.glossary` 文本；一本书讲量子力学、另一本讲经济学时
// 术语全挤在一起，提示词膨胀还互相干扰。现在改成：
//   · 模板库（List<GlossaryTemplate>）持久化在 PrefsNotesKv；
//   · 每本书绑定一个模板（bindings: bookKey -> templateId），未绑定用全局默认；
//   · 设置面板选模板 / 新建 / 编辑 / 删除 / 从 txt/md/csv 导入；
//   · 宿主把当前书绑定模板的正文写进 `_translate.glossary`，其余链路（译文视图、
//     选中翻译、AI 助手）照旧读它，不改协议。
library;

import 'dart:convert';

import '../notes/notes_store.dart';

const String kGlossaryTemplatesKey = 'notecraft.glossary.templates.v1';
const String kGlossaryBindingsKey = 'notecraft.glossary.bindings.v1';
const String kGlossaryActiveKey = 'notecraft.glossary.active.v1';

class GlossaryTemplate {
  const GlossaryTemplate({
    required this.id,
    required this.name,
    required this.text,
  });

  final String id;
  final String name;
  final String text;

  GlossaryTemplate copyWith({String? name, String? text}) => GlossaryTemplate(
    id: id,
    name: name ?? this.name,
    text: text ?? this.text,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'text': text,
  };

  static GlossaryTemplate? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final String? id = raw['id'] as String?;
    final String? name = raw['name'] as String?;
    final Object? text = raw['text'];
    if (id == null || name == null || text is! String) return null;
    return GlossaryTemplate(id: id, name: name, text: text);
  }
}

/// 首次启动的示例模板（持久化后就是普通模板，可编辑/删除/导入新的）。
const List<GlossaryTemplate> kBuiltinGlossaryTemplates = <GlossaryTemplate>[
  // 通用（空白）永远排第一：新书/未绑定时默认用它，不再默认套用量子力学。
  GlossaryTemplate(id: 'builtin:general', name: '通用（空白）', text: ''),
  GlossaryTemplate(
    id: 'builtin:quantum',
    name: '量子力学',
    text:
        '' +
        '# 量子力学常用术语（可编辑；每行 原文 = 译法）\n' +
        'wave function = 波函数\n' +
        'superposition = 叠加态\n' +
        'entanglement = 量子纠缠\n' +
        'eigenstate = 本征态\n' +
        'eigenvalue = 本征值\n' +
        'Hamiltonian = 哈密顿量\n' +
        'decoherence = 退相干\n' +
        'uncertainty principle = 不确定性原理\n' +
        'spin = 自旋\n' +
        'qubit = 量子比特',
  ),
  GlossaryTemplate(
    id: 'builtin:economics',
    name: '经济学',
    text:
        '' +
        '# 经济学常用术语（可编辑；每行 原文 = 译法）\n' +
        'scarcity = 稀缺性\n' +
        'opportunity cost = 机会成本\n' +
        'marginal utility = 边际效用\n' +
        'inflation = 通货膨胀\n' +
        'fiscal policy = 财政政策\n' +
        'monetary policy = 货币政策\n' +
        'externality = 外部性\n' +
        'comparative advantage = 比较优势\n' +
        'elasticity = 弹性\n' +
        'gross domestic product = 国内生产总值',
  ),
];

/// 默认模板：内置「通用（空白）」优先，用户删掉了就取列表第一个。
GlossaryTemplate defaultGlossaryTemplate(List<GlossaryTemplate> list) {
  if (list.isEmpty) {
    return const GlossaryTemplate(
      id: 'builtin:general',
      name: '通用（空白）',
      text: '',
    );
  }
  for (final GlossaryTemplate t in list) {
    if (t.id == 'builtin:general') return t;
  }
  for (final GlossaryTemplate t in list) {
    if (t.name.contains('通用')) return t;
  }
  return list.first;
}

String newGlossaryTemplateId() =>
    'gl-' + DateTime.now().microsecondsSinceEpoch.toString();

List<GlossaryTemplate> decodeGlossaryTemplates(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return List<GlossaryTemplate>.of(kBuiltinGlossaryTemplates);
  }
  try {
    final Object? jd = jsonDecode(raw);
    if (jd is List) {
      final List<GlossaryTemplate> out = <GlossaryTemplate>[];
      for (final Object? e in jd) {
        final GlossaryTemplate? t = GlossaryTemplate.fromJson(e);
        if (t != null) out.add(t);
      }
      if (out.isNotEmpty) return out;
    }
  } catch (_) {}
  return List<GlossaryTemplate>.of(kBuiltinGlossaryTemplates);
}

String encodeGlossaryTemplates(List<GlossaryTemplate> list) =>
    jsonEncode(<Object?>[for (final GlossaryTemplate t in list) t.toJson()]);

Future<List<GlossaryTemplate>> loadGlossaryTemplates() async {
  try {
    final String? raw = await PrefsNotesKv().read(kGlossaryTemplatesKey);
    final bool existed = raw != null && raw.trim().isNotEmpty;
    final List<GlossaryTemplate> list = decodeGlossaryTemplates(raw);
    if (!existed) {
      try {
        await PrefsNotesKv().write(
          kGlossaryTemplatesKey,
          encodeGlossaryTemplates(list),
        );
      } catch (_) {}
    }
    return list;
  } catch (_) {
    return List<GlossaryTemplate>.of(kBuiltinGlossaryTemplates);
  }
}

Future<void> saveGlossaryTemplates(List<GlossaryTemplate> list) async {
  try {
    await PrefsNotesKv().write(
      kGlossaryTemplatesKey,
      encodeGlossaryTemplates(list),
    );
  } catch (_) {}
}

Future<Map<String, String>> loadGlossaryBindings() async {
  try {
    final String? raw = await PrefsNotesKv().read(kGlossaryBindingsKey);
    if (raw != null && raw.trim().isNotEmpty) {
      final Object? jd = jsonDecode(raw);
      if (jd is Map) {
        return <String, String>{
          for (final MapEntry<Object?, Object?> e in jd.entries)
            if (e.key is String && e.value is String)
              e.key! as String: e.value! as String,
        };
      }
    }
  } catch (_) {}
  return <String, String>{};
}

Future<void> saveGlossaryBindings(Map<String, String> bindings) async {
  try {
    await PrefsNotesKv().write(kGlossaryBindingsKey, jsonEncode(bindings));
  } catch (_) {}
}

Future<String> loadGlossaryActiveId() async {
  try {
    final String? raw = await PrefsNotesKv().read(kGlossaryActiveKey);
    if (raw != null && raw.trim().isNotEmpty) return raw.trim();
  } catch (_) {}
  return '';
}

Future<void> saveGlossaryActiveId(String id) async {
  try {
    await PrefsNotesKv().write(kGlossaryActiveKey, id);
  } catch (_) {}
}

/// 某本书生效的模板：优先本书绑定，其次全局默认，最后第一个模板。
GlossaryTemplate templateForBook({
  required List<GlossaryTemplate> templates,
  required Map<String, String> bindings,
  required String activeId,
  required String bookKey,
}) {
  if (templates.isEmpty) {
    return const GlossaryTemplate(
      id: 'builtin:general',
      name: '通用（空白）',
      text: '',
    );
  }
  GlossaryTemplate? find(String id) {
    for (final GlossaryTemplate t in templates) {
      if (t.id == id) return t;
    }
    return null;
  }

  final String bound = bookKey.isEmpty ? '' : (bindings[bookKey] ?? '');
  return find(bound) ?? find(activeId) ?? defaultGlossaryTemplate(templates);
}

/// 一次导入的结果：可含多个模板（JSON 数组/多模板文件）或单模板（txt/md/csv）。
class GlossaryImport {
  const GlossaryImport({
    required this.templates,
    required this.skippedLines,
    required this.format,
  });

  final List<GlossaryTemplate> templates;

  /// 文本格式里认不出「术语 = 译法」而被丢掉的行数。
  final int skippedLines;

  /// 'json-templates' / 'json-map' / 'text'。
  final String format;
}

/// 从导入文件解析术语模板（纯函数，可单测）。
///
/// 支持：
///   · .json：本应用模板数组 [{id,name,text}] 或 {templates:[...]}；
///            也认平铺字典 {"wave function":"波函数"} / {"terms":{...}}；
///   · .txt/.md/.csv/.tsv：每行 术语 = 译法（也认 → : , Tab 与 # 注释）。
/// 解析不出任何术语返回 null（界面给出可见提示，而不是静默无反应）。
GlossaryImport? parseGlossaryImport(String fileName, String raw) {
  String stem = fileName.trim();
  final int slash = stem.lastIndexOf('/');
  final int back = stem.lastIndexOf('\\');
  final int cut = slash > back ? slash : back;
  if (cut >= 0) stem = stem.substring(cut + 1);
  final int dot = stem.lastIndexOf('.');
  final String ext = dot > 0 ? stem.substring(dot + 1).toLowerCase() : '';
  if (ext == 'json') {
    try {
      final Object? jd = jsonDecode(raw);
      final List<GlossaryTemplate> out = <GlossaryTemplate>[];
      void takeTemplate(Object? e) {
        GlossaryTemplate? t = GlossaryTemplate.fromJson(e);
        if (t == null && e is Map && e['text'] is String) {
          // 外部模板 JSON 常常没有 id（只有 name/text）：照样收下，自动生成 id。
          final String n = (e['name'] is String ? e['name'] as String : '')
              .trim();
          t = GlossaryTemplate(
            id: 'imp',
            name: n.isEmpty ? '导入的术语表' : n,
            text: e['text'] as String,
          );
        }
        if (t == null) return;
        final String name = t.name.trim().isEmpty ? '导入的术语表' : t.name.trim();
        out.add(
          GlossaryTemplate(
            id: newGlossaryTemplateId() + '-' + out.length.toString(),
            name: name,
            text: normalizeImportedGlossary(t.text),
          ),
        );
      }

      if (jd is List) {
        for (final Object? e in jd) {
          takeTemplate(e);
        }
        if (out.isNotEmpty) {
          return GlossaryImport(
            templates: out,
            skippedLines: 0,
            format: 'json-templates',
          );
        }
        // 也许是 [["term","译法"], ...]
        final List<String> lines = <String>[];
        for (final Object? e in jd) {
          if (e is List && e.length >= 2 && e[0] is String && e[1] is String) {
            final String a = (e[0] as String).trim();
            final String b = (e[1] as String).trim();
            if (a.isNotEmpty && b.isNotEmpty) lines.add(a + ' = ' + b);
          }
        }
        if (lines.isNotEmpty) {
          return GlossaryImport(
            templates: <GlossaryTemplate>[
              GlossaryTemplate(
                id: newGlossaryTemplateId(),
                name: stem.isEmpty ? '导入的术语表' : stem,
                text: lines.join('\n'),
              ),
            ],
            skippedLines: 0,
            format: 'json-map',
          );
        }
      } else if (jd is Map) {
        if (jd['templates'] is List) {
          for (final Object? e in jd['templates'] as List) {
            takeTemplate(e);
          }
        } else if (jd.containsKey('name') || jd.containsKey('text')) {
          takeTemplate(jd);
        } else {
          final Object? terms = jd['terms'];
          final Map<Object?, Object?> map = terms is Map ? terms : jd;
          final List<String> lines = <String>[];
          map.forEach((Object? k, Object? v) {
            if (k is String && v is String) {
              final String a = k.trim();
              final String b = v.trim();
              if (a.isNotEmpty && b.isNotEmpty) lines.add(a + ' = ' + b);
            }
          });
          if (lines.isNotEmpty) {
            out.add(
              GlossaryTemplate(
                id: newGlossaryTemplateId(),
                name: stem.isEmpty ? '导入的术语表' : stem,
                text: lines.join('\n'),
              ),
            );
          }
        }
        if (out.isNotEmpty) {
          return GlossaryImport(
            templates: out,
            skippedLines: 0,
            format: 'json-templates',
          );
        }
      }
    } catch (_) {
      // 不是合法 JSON → 下面按文本再试一次（有人把 txt 改成 .json）。
    }
  }
  int skipped = 0;
  final int before = raw.split(RegExp(r'\r?\n')).length;
  final String text = normalizeImportedGlossary(raw);
  if (text.isEmpty) return null;
  final int kept = text.split('\n').length;
  skipped = before > kept ? before - kept : 0;
  String name = stem;
  if (dot > 0) name = stem.substring(0, dot);
  return GlossaryImport(
    templates: <GlossaryTemplate>[
      GlossaryTemplate(
        id: newGlossaryTemplateId(),
        name: name.trim().isEmpty ? '导入的术语表' : name.trim(),
        text: text,
      ),
    ],
    skippedLines: skipped,
    format: 'text',
  );
}

/// 导入文本归一：把 CSV/TSV/冒号/等号/箭头等格式统一成 `术语 = 译法` 行。
/// 认不出的行丢弃；上限 200 条（与 parseGlossary 一致）。
String normalizeImportedGlossary(String raw) {
  final List<String> out = <String>[];
  for (final String rawLine in raw.split(RegExp(r'\r?\n'))) {
    final String line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) continue;
    String? sep;
    for (final String s in <String>['->', '→', '＝', '=', '：', ':', '\t', ',']) {
      if (line.contains(s)) {
        sep = s;
        break;
      }
    }
    if (sep == null) continue;
    final int i = line.indexOf(sep);
    String a = line.substring(0, i).trim();
    String b = line.substring(i + sep.length).trim();
    if (a.length >= 2 &&
        (a.startsWith('"') || a.startsWith("'")) &&
        a.endsWith(a[0])) {
      a = a.substring(1, a.length - 1).trim();
    }
    if (b.length >= 2 &&
        (b.startsWith('"') || b.startsWith("'")) &&
        b.endsWith(b[0])) {
      b = b.substring(1, b.length - 1).trim();
    }
    if (a.isEmpty || b.isEmpty) continue;
    out.add(a + ' = ' + b);
    if (out.length >= 200) break;
  }
  return out.join('\n');
}
