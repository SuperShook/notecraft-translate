/// 翻译设置面板——**沿用阅读器外壳的视觉语言**（Chrome 配色 + NFonts 字体）。
///
/// 设计约定（与阅读器其它面板一致）：
/// · 标题 13 / w600；小节标题 11 / w600 / muted（0.3 字距）；
/// · 行标签 12.5 / w500；提示 11 / muted；控件文字 12.5；
/// · 行高 30、组间距 14；控件用 panel2 底 + 1px line 边框；
/// · 颜色全部由 [SettingsStyle] 传入，不写死 —— 深浅色主题自动跟随。
///
/// 服务列表来自 `kProviderMetas`，密钥提示来自 `checkSecret()`，
/// 所以**新增服务不需要改这个文件**。
library;

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'ai_presets.dart';
import 'glossary_templates.dart';
import 'languages.dart';
import 'lookup_models.dart';
import 'provider_factory.dart';
import 'provider_meta.dart';
import '../menu/system_fonts.dart';
import 'glossary.dart';

import 'package:flutter_ocr/ocr/translate/batch_translate.dart';

/// 面板配色与字体（由宿主从 Chrome / NFonts 传入）。
class SettingsStyle {
  const SettingsStyle({
    required this.panel,
    required this.panel2,
    required this.line,
    required this.ink,
    required this.muted,
    required this.accent,
    this.fontFamily,
    this.fontFallback,
    this.danger = const Color(0xFFC4553D),
  });

  final Color panel;
  final Color panel2;
  final Color line;
  final Color ink;
  final Color muted;
  final Color accent;
  final String? fontFamily;
  final List<String>? fontFallback;
  final Color danger;

  TextStyle get title => _t(13, FontWeight.w600, ink);
  TextStyle get section =>
      _t(11, FontWeight.w600, muted).copyWith(letterSpacing: 0.3);
  TextStyle get label => _t(12.5, FontWeight.w500, ink);
  TextStyle get hint => _t(11, FontWeight.w400, muted);
  TextStyle get control => _t(12.5, FontWeight.w400, ink);

  TextStyle _t(double size, FontWeight weight, Color color) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: 1.3,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback,
  );
}

class TranslateSettingsPanel extends StatefulWidget {
  const TranslateSettingsPanel({
    super.key,
    required this.initial,
    required this.onChanged,
    required this.getJson,
    required this.postJson,
    required this.postForm,
    required this.style,
    this.glossaryBookKey,
    this.maxHeight,
    this.onClose,
    this.onClearCache,
  });

  final TranslateSettings initial;
  final ValueChanged<TranslateSettings> onChanged;
  final GetJson getJson;
  final PostJson postJson;
  final PostForm postForm;
  final SettingsStyle style;

  /// 当前书键：用于把术语模板绑定到这本书（null/空 = 不按书绑定）。
  final String? glossaryBookKey;

  /// 面板最大高度（宿主按**窗口逻辑高度**算好传进来，避免被窗口裁掉）。
  final double? maxHeight;
  final VoidCallback? onClose;

  /// 清空翻译缓存（磁盘层）。宿主提供，即可在设置里一键清。
  final Future<void> Function()? onClearCache;

  @override
  State<TranslateSettingsPanel> createState() => _TranslateSettingsPanelState();
}

class _TranslateSettingsPanelState extends State<TranslateSettingsPanel> {
  late TranslateSettings _s = widget.initial;
  String _testState = '';
  bool _testBusy = false;
  bool _testOk = false;

  List<GlossaryTemplate>? _glossaryTemplates;
  Map<String, String> _glossaryBindings = <String, String>{};
  String _glossaryActiveId = '';
  String _glossaryId = '';
  bool _glossaryLoading = true;

  SettingsStyle get st => widget.style;

  @override
  void initState() {
    super.initState();
    unawaited(_loadGlossaryState());
  }

  Future<void> _loadGlossaryState() async {
    List<GlossaryTemplate> list;
    Map<String, String> bindings;
    String active;
    try {
      list = await loadGlossaryTemplates();
      bindings = await loadGlossaryBindings();
      active = await loadGlossaryActiveId();
    } catch (_) {
      list = List<GlossaryTemplate>.of(kBuiltinGlossaryTemplates);
      bindings = <String, String>{};
      active = '';
    }
    if (!mounted) return;
    final String legacy = _s.glossary.trim();
    if (legacy.isNotEmpty &&
        !list.any((GlossaryTemplate t) => t.text.trim() == legacy)) {
      final GlossaryTemplate tpl = GlossaryTemplate(
        id: newGlossaryTemplateId(),
        name: '我的术语表',
        text: _s.glossary,
      );
      list = <GlossaryTemplate>[...list, tpl];
      active = tpl.id;
      final String bk = widget.glossaryBookKey ?? '';
      if (bk.isNotEmpty) bindings[bk] = tpl.id;
      await saveGlossaryTemplates(list);
      await saveGlossaryActiveId(active);
      await saveGlossaryBindings(bindings);
    }
    final String bk = widget.glossaryBookKey ?? '';
    GlossaryTemplate? find(String id) {
      for (final GlossaryTemplate t in list) {
        if (t.id == id) return t;
      }
      return null;
    }

    final GlossaryTemplate sel =
        (bk.isNotEmpty ? find(bindings[bk] ?? '') : null) ??
        find(active) ??
        defaultGlossaryTemplate(list);
    setState(() {
      _glossaryTemplates = list;
      _glossaryBindings = bindings;
      _glossaryActiveId = active;
      _glossaryId = sel.id;
      _glossaryLoading = false;
    });
    if (_s.glossary != sel.text) {
      _update(_s.copyWith(glossary: sel.text));
    }
  }

  GlossaryTemplate? get _currentGlossaryTemplate {
    final List<GlossaryTemplate>? list = _glossaryTemplates;
    if (list == null) return null;
    for (final GlossaryTemplate t in list) {
      if (t.id == _glossaryId) return t;
    }
    return list.isNotEmpty ? defaultGlossaryTemplate(list) : null;
  }

  Future<void> _persistGlossarySelection() async {
    await saveGlossaryActiveId(_glossaryActiveId);
    await saveGlossaryBindings(_glossaryBindings);
  }

  Future<void> _selectGlossaryTemplate(String id) async {
    final List<GlossaryTemplate> list =
        _glossaryTemplates ?? const <GlossaryTemplate>[];
    GlossaryTemplate? tpl;
    for (final GlossaryTemplate t in list) {
      if (t.id == id) tpl = t;
    }
    if (tpl == null) return;
    setState(() {
      _glossaryId = id;
      _glossaryActiveId = id;
      final String bk = widget.glossaryBookKey ?? '';
      if (bk.isNotEmpty) _glossaryBindings[bk] = id;
    });
    _update(_s.copyWith(glossary: tpl.text));
    await _persistGlossarySelection();
  }

  Future<void> _toggleBookGlossaryBinding() async {
    final String bk = widget.glossaryBookKey ?? '';
    if (bk.isEmpty) return;
    setState(() {
      if (_glossaryBindings[bk] == _glossaryId) {
        _glossaryBindings.remove(bk);
      } else {
        _glossaryBindings[bk] = _glossaryId;
      }
    });
    await saveGlossaryBindings(_glossaryBindings);
  }

  Future<void> _editGlossaryTemplate(
    GlossaryTemplate? base, {
    bool isNew = false,
  }) async {
    final TextEditingController nameCtl = TextEditingController(
      text: isNew ? '' : (base?.name ?? ''),
    );
    final TextEditingController textCtl = TextEditingController(
      text: isNew ? '' : (base?.text ?? ''),
    );
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: st.panel,
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(isNew ? '新建术语模板' : '编辑术语模板', style: st.title),
                    ),
                    InkWell(
                      onTap: () => Navigator.of(ctx).pop(false),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close, size: 16, color: st.muted),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: st.line),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                child: Row(
                  children: <Widget>[
                    Text('名称', style: st.label),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: nameCtl,
                        style: st.control,
                        cursorColor: st.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '例如：量子力学',
                          hintStyle: st.hint,
                          filled: true,
                          fillColor: st.panel2,
                          contentPadding: const EdgeInsets.all(8),
                          border: _border(st.line),
                          enabledBorder: _border(st.line),
                          focusedBorder: _border(st.accent),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('术语（每行一条：原文 = 译法）', style: st.hint),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                child: TextFormField(
                  controller: textCtl,
                  style: st.control,
                  cursorColor: st.accent,
                  minLines: 8,
                  maxLines: 12,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'wave function = 波函数',
                    hintStyle: st.hint,
                    filled: true,
                    fillColor: st.panel2,
                    contentPadding: const EdgeInsets.all(8),
                    border: _border(st.line),
                    enabledBorder: _border(st.line),
                    focusedBorder: _border(st.accent),
                  ),
                ),
              ),
              Divider(height: 1, thickness: 1, color: st.line),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text(
                        '取消',
                        style: st.label.copyWith(color: st.muted),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: st.accent),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) {
      nameCtl.dispose();
      textCtl.dispose();
      return;
    }
    final String name = nameCtl.text.trim().isEmpty
        ? (isNew ? '未命名模板' : (base?.name ?? '未命名模板'))
        : nameCtl.text.trim();
    final String text = textCtl.text.trim();
    nameCtl.dispose();
    textCtl.dispose();
    List<GlossaryTemplate> list = List<GlossaryTemplate>.of(
      _glossaryTemplates ?? const <GlossaryTemplate>[],
    );
    final GlossaryTemplate tpl = GlossaryTemplate(
      id: isNew
          ? newGlossaryTemplateId()
          : (base?.id ?? newGlossaryTemplateId()),
      name: name,
      text: text,
    );
    if (isNew) {
      list.add(tpl);
    } else {
      list = <GlossaryTemplate>[
        for (final GlossaryTemplate t in list) t.id == tpl.id ? tpl : t,
      ];
    }
    setState(() {
      _glossaryTemplates = list;
      _glossaryId = tpl.id;
      _glossaryActiveId = tpl.id;
      final String bk = widget.glossaryBookKey ?? '';
      if (bk.isNotEmpty) _glossaryBindings[bk] = tpl.id;
    });
    _update(_s.copyWith(glossary: tpl.text));
    await saveGlossaryTemplates(list);
    await _persistGlossarySelection();
  }

  Future<void> _deleteGlossaryTemplate() async {
    final List<GlossaryTemplate> list =
        _glossaryTemplates ?? const <GlossaryTemplate>[];
    final GlossaryTemplate? cur = _currentGlossaryTemplate;
    if (cur == null || list.length <= 1) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: st.panel,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('删除术语模板', style: st.title),
              const SizedBox(height: 10),
              Text('删除「' + cur.name + '」？已绑定这本书的会退回全局默认。', style: st.label),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: Text(
                      '取消',
                      style: st.label.copyWith(color: st.muted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: st.danger),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final List<GlossaryTemplate> next = <GlossaryTemplate>[
      for (final GlossaryTemplate t in list)
        if (t.id != cur.id) t,
    ];
    final String fallback = next.first.id;
    _glossaryBindings.removeWhere((String _, String id) => id == cur.id);
    setState(() {
      _glossaryTemplates = next;
      _glossaryId = fallback;
      _glossaryActiveId = fallback;
    });
    _update(_s.copyWith(glossary: next.first.text));
    await saveGlossaryTemplates(next);
    await _persistGlossarySelection();
  }

  /// 导入术语模板：文件对话框按扩展名过滤（txt/md/csv/tsv/json），
  /// 解析交给纯函数 parseGlossaryImport；失败/成功都在页脚状态区给出可见提示。
  Future<void> _importGlossaryTemplate() async {
    String? raw;
    String name = '';
    try {
      const XTypeGroup group = XTypeGroup(
        label: '术语表 (*.txt, *.md, *.csv, *.tsv, *.json)',
        extensions: <String>['txt', 'md', 'csv', 'tsv', 'json'],
      );
      final XFile? f = await openFile(acceptedTypeGroups: <XTypeGroup>[group]);
      if (f == null) return;
      raw = await f.readAsString();
      name = f.name;
    } catch (e) {
      if (mounted) {
        setState(() => _testState = '导入失败：读不了文件（' + e.toString() + '）');
      }
      return;
    }
    final GlossaryImport? parsed = parseGlossaryImport(name, raw ?? '');
    if (parsed == null || parsed.templates.isEmpty) {
      if (mounted) {
        setState(
          () => _testState = '导入失败：没有认出任何术语（支持每行「术语 = 译法」、CSV/TSV，或本应用模板 JSON）',
        );
      }
      return;
    }
    final List<GlossaryTemplate> list = <GlossaryTemplate>[
      ...?_glossaryTemplates,
      ...parsed.templates,
    ];
    final GlossaryTemplate tpl = parsed.templates.last;
    int termCount = 0;
    for (final String ln in tpl.text.split('\n')) {
      if (ln.trim().isNotEmpty) termCount++;
    }
    setState(() {
      _glossaryTemplates = list;
      _glossaryId = tpl.id;
      _glossaryActiveId = tpl.id;
      final String bk = widget.glossaryBookKey ?? '';
      if (bk.isNotEmpty) _glossaryBindings[bk] = tpl.id;
      _testState =
          '已导入 ' +
          parsed.templates.length.toString() +
          ' 个模板（' +
          tpl.name +
          '，' +
          termCount.toString() +
          ' 条术语' +
          (parsed.skippedLines > 0
              ? '，忽略 ' + parsed.skippedLines.toString() + ' 行'
              : '') +
          '）';
    });
    _update(_s.copyWith(glossary: tpl.text));
    await saveGlossaryTemplates(list);
    await _persistGlossarySelection();
  }

  Widget _smallBtn(String label, VoidCallback? onTap) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(
      minimumSize: const Size(0, 26),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    ),
    child: Text(label, style: st.control.copyWith(color: st.accent)),
  );

  List<Widget> _glossaryControls() {
    final List<GlossaryTemplate>? list = _glossaryTemplates;
    if (_glossaryLoading || list == null || list.isEmpty) {
      return <Widget>[_hint('正在读取术语模板…')];
    }
    final String bk = widget.glossaryBookKey ?? '';
    final String? boundId = bk.isEmpty ? null : _glossaryBindings[bk];
    String boundName = '';
    for (final GlossaryTemplate t in list) {
      if (t.id == boundId) boundName = t.name;
    }
    final GlossaryTemplate? cur = _currentGlossaryTemplate;
    return <Widget>[
      _row(
        '模板',
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _dropdown<String>(
              value: cur?.id ?? defaultGlossaryTemplate(list).id,
              items: <String, String>{
                for (final GlossaryTemplate t in list) t.id: t.name,
              },
              onChanged: _selectGlossaryTemplate,
            ),
            const SizedBox(width: 4),
            _smallBtn('新建', () => _editGlossaryTemplate(null, isNew: true)),
            _smallBtn('编辑', () => _editGlossaryTemplate(cur)),
            _smallBtn('删除', list.length <= 1 ? null : _deleteGlossaryTemplate),
            _smallBtn('导入', _importGlossaryTemplate),
          ],
        ),
      ),
      _hint(
        '每本书可绑定一个模板；译文视图与选中翻译用当前书绑定的模板（未绑定用全局默认）。'
        '导入支持 txt/md/csv：每行「术语 = 译法」或「术语,译法」。',
      ),
      _row(
        '这本书',
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              boundId != null ? ('已绑定：' + boundName) : '未绑定（用全局默认）',
              style: st.hint,
            ),
            if (bk.isNotEmpty) ...<Widget>[
              const SizedBox(width: 6),
              _smallBtn(
                boundId == (cur?.id ?? '') ? '解除绑定' : '绑定本书到此模板',
                _toggleBookGlossaryBinding,
              ),
            ],
          ],
        ),
      ),
      _hint(
        _glossaryTermCount == 0
            ? '当前模板 0 条术语。'
            : '当前模板 ' +
                  _glossaryTermCount.toString() +
                  ' 条术语，AI 翻译会拼进提示词（最高优先级）。',
      ),
    ];
  }

  void _update(TranslateSettings next) {
    setState(() => _s = next);
    widget.onChanged(next);
  }

  ProviderMeta get _meta =>
      providerMetaById(_s.providerId) ?? kProviderMetas.first;

  List<SystemFontFile>? _fontFilesCache;
  List<SystemFontFile> get _systemFontFiles {
    final List<SystemFontFile>? hit = _fontFilesCache;
    if (hit != null) return hit;
    try {
      _fontFilesCache = enumerateSystemFontFiles();
    } catch (_) {
      _fontFilesCache = const <SystemFontFile>[];
    }
    return _fontFilesCache!;
  }

  String get _fontDropdownValue {
    final List<SystemFontFile> files = _systemFontFiles;
    for (final SystemFontFile f in files) {
      if (f.path == _s.transFontPath) return f.path;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final SecretCheck check = checkSecret(_meta, _s.apiKey);
    // **高度跟窗口走**：固定 640 在小窗口里会被裁掉底部（测试连通按钮看不见）。
    // **硬上限 520**：桌面窗口高度不定（有的会话是 900、有的是 1440），
    // 面板再高就会被窗口底边裁掉"测试连通"那一行。超出的内容走内部滚动。
    final double maxH = (widget.maxHeight ?? 520).clamp(280.0, 520.0);
    // **固定高度**：Column(mainAxisSize.min) + Flexible 在"只有最大高度"时
    // 会把可滚动区算成 0（表现为只剩标题和 tab、正文空白）。给死高度即可。
    return SizedBox(
      width: 470,
      height: maxH,
      child: Container(
        decoration: BoxDecoration(color: st.panel),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _header(),
            Divider(height: 1, thickness: 1, color: st.line),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _section('服务'),
                    _row(
                      '翻译服务',
                      _dropdown<String>(
                        value: _s.providerId,
                        items: <String, String>{
                          for (final ProviderMeta m in kProviderMetas)
                            m.id: (m.free ? '${m.name} · 免费' : m.name),
                        },
                        onChanged: (String v) =>
                            _update(_s.copyWith(providerId: v)),
                      ),
                    ),
                    if (_meta.note.isNotEmpty) _hint(_meta.note),
                    if (_meta.helpUrl.isNotEmpty)
                      _link('申请 / 文档：${_meta.helpUrl}'),

                    if (_s.providerId == 'ai') ...<Widget>[
                      _gap(14),
                      _section('AI 服务'),
                      _row(
                        '服务商',
                        _dropdown<String>(
                          value:
                              aiPresetById(_s.presetId)?.id ??
                              kAiPresets.first.id,
                          items: <String, String>{
                            for (final AiPreset p in kAiPresets) p.id: p.name,
                          },
                          onChanged: (String v) => _update(
                            _s.copyWith(presetId: v, model: '', baseUrl: ''),
                          ),
                        ),
                      ),
                      _row(
                        '模型',
                        _field(
                          initial: _s.model,
                          hint: aiPresetById(_s.presetId)?.defaultModel ?? '',
                          onChanged: (String v) =>
                              _update(_s.copyWith(model: v)),
                        ),
                      ),
                      _row(
                        'Base URL',
                        _field(
                          initial: _s.baseUrl,
                          hint: aiPresetById(_s.presetId)?.baseUrl ?? '',
                          onChanged: (String v) =>
                              _update(_s.copyWith(baseUrl: v)),
                        ),
                      ),
                    ],

                    if (_s.providerId == 'ai') ...<Widget>[
                      _gap(14),
                      _section('AI 提示词'),
                      _multiline(
                        initial: _s.aiPrompt,
                        hint: '留空用内置默认；{target} 会替换成目标语言',
                        onChanged: (String v) =>
                            _update(_s.copyWith(aiPrompt: v)),
                      ),
                      _hint(
                        '改这里可以调语气/格式；默认已要求"只输出译文、保留结构与代码块"。译文视图的批量翻译也会把这段作为自定义要求追加进系统提示词（与硬规则冲突时以硬规则为准）',
                      ),
                    ],

                    if (_meta.needsSecret) ...<Widget>[
                      _gap(14),
                      _section('密钥'),
                      _field(
                        initial: _s.apiKey,
                        hint: _meta.secretFormat,
                        obscure: true,
                        onChanged: (String v) =>
                            _update(_s.copyWith(apiKey: v)),
                      ),
                      _hint(
                        check.ok ? _meta.secretHint : check.hint,
                        danger: !check.ok,
                      ),
                      if (_s.providerId == 'ai')
                        _hint(
                          '粘贴的换行/空格会自动去掉。自定义中转：服务商选「自定义（OpenAI 兼容）」，模型（如 gpt-6.2-sol）和 Base URL（如 https://你的中转/v1，不带 /chat/completions）都要手填。',
                        ),
                    ],

                    _gap(14),
                    _section('译文'),
                    _row(
                      '译成',
                      _dropdown<String>(
                        value: targetLangByCode(_s.targetLang).code,
                        items: <String, String>{
                          for (final TargetLang l in kTargetLangs)
                            l.code: l.label,
                        },
                        onChanged: (String v) =>
                            _update(_s.copyWith(targetLang: v)),
                      ),
                    ),
                    _hint('源语言：自动识别（侧栏/划词共用；译文视图可在下方单独指定源语言）'),
                    _row(
                      '接口协议',
                      _dropdown<String>(
                        value: _s.transWireProtocol,
                        items: const <String, String>{
                          'openai': 'OpenAI 兼容（默认）',
                          'anthropic': 'Anthropic Messages',
                          'responses': 'OpenAI Responses',
                        },
                        onChanged: (String v) =>
                            _update(_s.copyWith(transWireProtocol: v)),
                      ),
                    ),
                    _hint(
                      '译文任务请求格式与端点：OpenAI 兼容 /chat/completions、Anthropic /messages（x-api-key）、Responses /responses；Base URL 仍填到 /v1 为止（侧栏划词仍按 OpenAI 兼容）',
                    ),

                    _gap(14),
                    _section('行为'),
                    _row(
                      '选中即翻译',
                      _switch(
                        value: _s.autoTranslateSelection,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(autoTranslateSelection: v)),
                      ),
                    ),
                    _hint('选中文字后自动打开侧栏翻译；默认关'),
                    _row(
                      '触发延迟',
                      _dropdown<int>(
                        value: _s.autoTranslateDelayMs,
                        items: const <int, String>{
                          0: '0 ms（选中立即）',
                          150: '150 ms',
                          300: '300 ms',
                          450: '450 ms',
                          600: '600 ms',
                          900: '900 ms（稳）',
                        },
                        onChanged: (int v) =>
                            _update(_s.copyWith(autoTranslateDelayMs: v)),
                      ),
                    ),
                    _hint('选中后等这么久再翻译；嫌慢就调小'),

                    _gap(14),
                    _section('网络'),
                    _row(
                      'HTTP 代理',
                      _field(
                        initial: _s.proxy,
                        hint: 'http://127.0.0.1:7897（可留空）',
                        onChanged: (String v) => _update(_s.copyWith(proxy: v)),
                      ),
                    ),
                    _hint('桌面应用默认不走系统代理；需要翻墙请在这里填本地代理端口'),

                    _gap(14),
                    _section('术语表模板'),
                    ..._glossaryControls(),
                    _gap(8),
                    _row(
                      '译文后处理',
                      _switch(
                        value: _s.glossaryPostProcess,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(glossaryPostProcess: v)),
                      ),
                    ),
                    _hint('打开后对**译文**做术语替换；机翻语序对不上时可能改坏句子，默认关'),

                    _gap(14),
                    _section('AI 输出内容'),
                    _row(
                      '备选译文',
                      _switch(
                        value: _s.wantAlternatives,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(wantAlternatives: v)),
                      ),
                    ),
                    _hint('关掉可省 token；只在 AI 服务下有'),
                    _row(
                      '译注',
                      _switch(
                        value: _s.wantNote,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(wantNote: v)),
                      ),
                    ),
                    _hint('术语/语气需要解释时才给；关掉可省 token'),
                    _row(
                      '附带上下文',
                      _switch(
                        value: _s.useContext,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(useContext: v)),
                      ),
                    ),
                    _hint('把当前页可见文本一起发过去（只用于消歧，不翻译）；**会增加 token**，默认关'),

                    _gap(18),
                    Divider(height: 1, thickness: 1, color: st.line),
                    _gap(10),
                    _section('译文视图（PDF 全文翻译）'),
                    _row(
                      '源语言',
                      _dropdown<String>(
                        value: _s.transSourceLang.isEmpty
                            ? 'auto'
                            : _s.transSourceLang,
                        items: const <String, String>{
                          'auto': '自动识别（默认）',
                          '英语': '英语 English',
                          '法语': '法语 Français',
                          '德语': '德语 Deutsch',
                          '西班牙语': '西班牙语 Español',
                          '俄语': '俄语 Русский',
                          '日语': '日语 日本語',
                          '中文': '中文',
                        },
                        onChanged: (String v) =>
                            _update(_s.copyWith(transSourceLang: v)),
                      ),
                    ),
                    _hint('自动识别：模型判每条原文的语种（英语/法语/德语等混排也行）；也可手动指定源语言'),
                    _row(
                      '上下文模式',
                      _dropdown<String>(
                        value: _s.transContextMode,
                        items: const <String, String>{
                          'needed': '按需（半句/短块才带前文）',
                          'all': '每批都带',
                          'off': '不带',
                        },
                        onChanged: (String v) =>
                            _update(_s.copyWith(transContextMode: v)),
                      ),
                    ),
                    _hint('对标 RetainPDF context_mode：前文只供消歧，禁止译进输出或借词补全半句'),
                    _row(
                      '术语模式',
                      _dropdown<String>(
                        value: _s.transGlossaryMode,
                        items: const <String, String>{
                          'matched': '只注入原文命中的术语',
                          'all': '整份模板都注入',
                          'off': '不注入',
                        },
                        onChanged: (String v) =>
                            _update(_s.copyWith(transGlossaryMode: v)),
                      ),
                    ),
                    _hint(
                      '对标 RetainPDF glossary_mode：默认 matched 省 token，避免无关术语干扰',
                    ),
                    _row(
                      '记忆模式',
                      _dropdown<String>(
                        value: _s.transMemoryMode,
                        items: const <String, String>{
                          'matched': '按关键词取前文译法',
                          'broad': '取最近已译页',
                          'off': '不用记忆',
                        },
                        onChanged: (String v) =>
                            _update(_s.copyWith(transMemoryMode: v)),
                      ),
                    ),
                    _hint('对标 RetainPDF memory_mode：从已译内容取术语/风格参考，禁止抄进当前译文'),
                    _row(
                      '译前准备',
                      _switch(
                        value: _s.transPreScan,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(transPreScan: v)),
                      ),
                    ),
                    _hint(
                      '对标 RetainPDF：开译前抽前两页做全书术语预扫/审定 + 领域推断 + 风格指南，结果并入术语表与提示词；默认关（多花几次模型调用）',
                    ),
                    _row(
                      '审校 + 定点修订',
                      _switch(
                        value: _s.transReview,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(transReview: v)),
                      ),
                    ),
                    _hint(
                      '对标 RetainPDF：每页译完后审校找问题 → 只对问题块做最小编辑修订 → 真改了才重渲；并跑确定性 QA 记日志。默认关（每页多 1~2 次模型调用）',
                    ),
                    _row(
                      '页级上下文复核',
                      _switch(
                        value: _s.transPageReview,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(transPageReview: v)),
                      ),
                    ),
                    _hint(
                      '对标 PaperBridge：整页原文+译文一起复核，只接收需改条目（纠错 JSON）；逐条校验、不回退首轮。默认关（每页多 1 次模型调用）',
                    ),
                    _hint(
                      '批量翻译的系统提示词 = 内置默认规则（只输出译文/保留数字占位符/简体中文…）+ 上方「AI 提示词」里的自定义要求；术语按上方「术语表」注入（最高优先级）。',
                    ),
                    _row(
                      '翻译提示词',
                      _button('提示词（编辑自定义 / 查看默认）', onTap: _showDefaultPrompt),
                    ),
                    _hint(
                      _glossaryTermCount == 0
                          ? '术语表：未填。在面板「术语表」段按「原文 = 译法」每行一条编辑；译文视图批量翻译会注入'
                          : '术语表：已填 ' +
                                _glossaryTermCount.toString() +
                                ' 条，译文视图批量翻译会注入（最高优先级）',
                    ),
                    _row(
                      '嵌入字体',
                      SizedBox(
                        width: 220,
                        child: DropdownButton<String>(
                          value: _fontDropdownValue,
                          isDense: true,
                          isExpanded: true,
                          style: TextStyle(fontSize: 12, color: st.ink),
                          dropdownColor: st.panel2,
                          underline: const SizedBox.shrink(),
                          items: <DropdownMenuItem<String>>[
                            DropdownMenuItem<String>(
                              value: '',
                              child: Text(
                                '默认（系统黑体）',
                                style: TextStyle(fontSize: 12, color: st.ink),
                              ),
                            ),
                            for (final SystemFontFile f in _systemFontFiles)
                              DropdownMenuItem<String>(
                                value: f.path,
                                child: Text(
                                  f.label,
                                  style: TextStyle(
                                    fontFamily: f.family,
                                    fontSize: 13,
                                    color: st.ink,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (String? path) {
                            if (path == null) return;
                            if (path.isEmpty) {
                              _update(
                                _s.copyWith(
                                  transFontPath: '',
                                  transFontLabel: '',
                                ),
                              );
                              return;
                            }
                            for (final SystemFontFile f in _systemFontFiles) {
                              if (f.path == path) {
                                _update(
                                  _s.copyWith(
                                    transFontPath: f.path,
                                    transFontLabel: f.label,
                                  ),
                                );
                                break;
                              }
                            }
                          },
                        ),
                      ),
                    ),
                    _hint(
                      '译文 PDF 内嵌的字体（独立于阅读器正文字体设置，只列系统已装 .ttf；每项用字体本身预览）；改后对之后翻译/重排的页生效',
                    ),
                    _row(
                      '字号比例',
                      _dropdown<int>(
                        value:
                            (_s.transFontPercent >= 70 &&
                                _s.transFontPercent <= 160)
                            ? _s.transFontPercent
                            : 100,
                        items: const <int, String>{
                          85: '85%（更小）',
                          100: '100%（默认 · 自适应）',
                          115: '115%',
                          130: '130%',
                          150: '150%',
                        },
                        onChanged: (int v) =>
                            _update(_s.copyWith(transFontPercent: v)),
                      ),
                    ),
                    _hint('译文从「原字号 × 比例」起排，装不下会自动缩到块框内；觉得空就调大（改后重译/重排的页生效）'),
                    _row(
                      '悬停句对照',
                      _switch(
                        value: _s.transHoverSync,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(transHoverSync: v)),
                      ),
                    ),
                    _hint('对照模式下鼠标悬停在原文或译文的句子上，另一侧同一句自动高亮（双向）；只看译文/原文模式不显示'),
                    _row(
                      '每批段数',
                      _dropdown<int>(
                        value: _s.transBatchItems,
                        items: const <int, String>{
                          3: '3',
                          4: '4',
                          6: '6',
                          8: '8',
                          10: '10',
                          12: '12（默认）',
                          16: '16',
                          24: '24（短块合批上限）',
                        },
                        onChanged: (int v) =>
                            _update(_s.copyWith(transBatchItems: v)),
                      ),
                    ),
                    _hint('一页的段落一批发多少条给翻译接口：越大越快，失败重发越贵'),
                    _row(
                      '每批字数上限',
                      _dropdown<int>(
                        value: _s.transBatchChars,
                        items: const <int, String>{
                          900: '900',
                          1800: '1800',
                          2400: '2400（默认）',
                          3600: '3600',
                          5200: '5200',
                        },
                        onChanged: (int v) =>
                            _update(_s.copyWith(transBatchChars: v)),
                      ),
                    ),
                    _hint('一批的总字符数太多会被接口截断'),
                    _row(
                      '批并发数',
                      _dropdown<int>(
                        value: _s.transConcurrency,
                        items: const <int, String>{
                          1: '1（串行）',
                          2: '2',
                          3: '3（默认 · PB 同款）',
                          4: '4',
                          6: '6',
                        },
                        onChanged: (int v) =>
                            _update(_s.copyWith(transConcurrency: v)),
                      ),
                    ),
                    _hint('同时在飞的批量请求数：并发是互不相关的独立请求，不影响译文质量；只受接口限流约束'),
                    _row(
                      '翻页优先防抖',
                      _dropdown<int>(
                        value: _s.transFocusDebounceMs,
                        items: const <int, String>{
                          0: '0（立即切换）',
                          300: '300 ms',
                          600: '600 ms（默认）',
                          1000: '1000 ms',
                          1500: '1500 ms',
                          2500: '2500 ms',
                        },
                        onChanged: (int v) =>
                            _update(_s.copyWith(transFocusDebounceMs: v)),
                      ),
                    ),
                    _hint(
                      '翻到新页停留这么久后，翻译顺序才切到当前页并向后顺译（快速翻页途中不抢占；当前页已译完则接着译后面第一个未译页）',
                    ),
                    _row(
                      '保留颜色 / 粗体 / 斜体',
                      _switch(
                        value: _s.transKeepStyle,
                        onChanged: (bool v) =>
                            _update(_s.copyWith(transKeepStyle: v)),
                      ),
                    ),
                    _hint('用 <sN> 样式段让译文保留原文的颜色、粗体、斜体（每个样式段只多几个字符标记）'),
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: st.line),
            // **页脚固定**：测试连通永远看得见（内容再长也不靠滚动去找按钮）。
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
              child: Row(
                children: <Widget>[
                  _button(
                    _testBusy ? '测试中…' : '测试连通',
                    onTap: _testBusy ? null : _test,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _testState,
                      style: st.hint.copyWith(
                        color: _testOk ? st.accent : null,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.onClearCache != null)
                    TextButton(
                      onPressed: () async {
                        await widget.onClearCache!();
                        if (!mounted) return;
                        setState(() {
                          _testOk = false;
                          _testState = '翻译缓存已清空';
                        });
                      },
                      child: Text('清缓存', style: st.hint),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _multiline({
    required String initial,
    required String hint,
    required ValueChanged<String> onChanged,
  }) => TextFormField(
    initialValue: initial,
    style: st.control,
    cursorColor: st.accent,
    minLines: 2,
    maxLines: 4,
    decoration: InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: st.hint,
      filled: true,
      fillColor: st.panel2,
      contentPadding: const EdgeInsets.all(8),
      border: _border(st.line),
      enabledBorder: _border(st.line),
      focusedBorder: _border(st.accent),
    ),
    onChanged: onChanged,
  );

  // ── 视觉零件（与阅读器面板同一套尺寸）────────────────────────────────

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
    child: Row(
      children: <Widget>[
        Text('翻译设置', style: st.title),
        const Spacer(),
        if (widget.onClose != null)
          InkWell(
            onTap: widget.onClose,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 16, color: st.muted),
            ),
          ),
      ],
    ),
  );

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(title, style: st.section),
  );

  Widget _row(String label, Widget control) => SizedBox(
    height: 30,
    child: Row(
      children: <Widget>[
        Text(label, style: st.label),
        const Spacer(),
        control,
      ],
    ),
  );

  Widget _hint(String text, {bool danger = false}) => Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 2),
    child: Text(
      text,
      style: st.hint.copyWith(color: danger ? st.danger : null),
    ),
  );

  Widget _link(String text) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: SelectableText(text, style: st.hint.copyWith(color: st.muted)),
  );

  Widget _gap(double h) => SizedBox(height: h);

  Widget _field({
    required String initial,
    required String hint,
    required ValueChanged<String> onChanged,
    bool obscure = false,
  }) => SizedBox(
    width: 250,
    height: 26,
    child: TextFormField(
      initialValue: initial,
      obscureText: obscure,
      style: st.control,
      cursorColor: st.accent,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: st.hint,
        filled: true,
        fillColor: st.panel2,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        border: _border(st.line),
        enabledBorder: _border(st.line),
        focusedBorder: _border(st.accent),
      ),
      onChanged: onChanged,
    ),
  );

  OutlineInputBorder _border(Color c) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: c),
  );

  /// 下拉与**外层阅读器设置窗**同源：普通 DropdownButton + 宿主给翻译设置弹窗
  /// 套同一份 Chrome.popupTheme（popupMenuTheme：popupBg、圆角 10、13 号字）。
  /// 外观/弹向完全由 Flutter 与同一套主题决定，不再自绘弹层。
  Widget _dropdown<T>({
    required T value,
    required Map<T, String> items,
    required ValueChanged<T> onChanged,
  }) => DropdownButtonHideUnderline(
    child: DropdownButton<T>(
      value: value,
      isDense: true,
      style: st.control.copyWith(fontSize: 12),
      dropdownColor: st.panel,
      borderRadius: BorderRadius.circular(6),
      icon: Icon(Icons.expand_more, size: 16, color: st.muted),
      items: <DropdownMenuItem<T>>[
        for (final MapEntry<T, String> e in items.entries)
          DropdownMenuItem<T>(
            value: e.key,
            child: Text(e.value, style: st.control.copyWith(fontSize: 12)),
          ),
      ],
      onChanged: (T? v) {
        if (v != null) onChanged(v);
      },
    ),
  );

  Widget _switch({
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => Transform.scale(
    scale: 0.82,
    child: Switch(
      value: value,
      onChanged: onChanged,
      activeThumbColor: st.accent,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );

  int get _glossaryTermCount => parseGlossary(_s.glossary).length;

  Future<void> _showDefaultPrompt() async {
    // 预览必须按**当前设置的目标语言**生成（以前写死 targetLang:'中文'，
    // 外面把「译成」改成繁體中文/English 后这里还是简体中文，看着像目标语言没生效；
    // 实际翻译走 live 任务的 targetLang，不受这段只读预览影响）。
    final String code = normalizeLangCode(_s.targetLang);
    final String name = promptNameForCode(code);
    final String text = buildBatchSystemPrompt(
      BatchTranslateRequest(
        items: const <BatchTranslateItem>[],
        sourceLang: 'auto',
        targetLang: code,
        targetLangName: name,
      ),
    );
    if (!mounted) return;
    final SettingsStyle st = this.st;
    final TextEditingController ctrl = TextEditingController(text: _s.aiPrompt);
    final String? saved = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: st.panel,
        title: Text(
          '翻译提示词：编辑自定义要求 + 查看内置默认',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: st.ink,
          ),
        ),
        content: SizedBox(
          width: 680,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '自定义要求（可编辑；追加在默认规则之后，与硬规则冲突时以硬规则为准；{target} 会替换成目标语言）',
                  style: TextStyle(fontSize: 12, color: st.ink),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: ctrl,
                  maxLines: 6,
                  style: TextStyle(fontSize: 12, color: st.ink),
                  decoration: InputDecoration(
                    hintText: '例如：术语尽量用大陆通行译名；保持教材语气，少用口语……',
                    hintStyle: TextStyle(fontSize: 12, color: st.muted),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderSide: BorderSide(color: st.line),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: st.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderSide: BorderSide(color: st.accent),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '内置默认系统提示词（只读；按当前目标语言「' +
                      name +
                      '」生成——改设置里的「译成」这里会跟着变；实际翻译也用它）',
                  style: TextStyle(fontSize: 12, color: st.ink),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: st.panel2,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: st.line),
                  ),
                  child: SelectableText(
                    text,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: st.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('取消', style: TextStyle(color: st.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: Text('保存', style: TextStyle(color: st.accent)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved != null) {
      _update(_s.copyWith(aiPrompt: saved.trim()));
    }
  }

  Widget _button(String label, {VoidCallback? onTap}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(6),
    child: Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: st.panel2,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: st.line),
      ),
      child: Text(label, style: st.label),
    ),
  );

  Future<void> _test() async {
    final LookupProvider? p = buildProvider(
      _s,
      getJson: widget.getJson,
      postJson: widget.postJson,
      postForm: widget.postForm,
    );
    if (p == null) {
      setState(() {
        _testOk = false;
        _testState = '这个服务还没实现（需要签名协议）';
      });
      return;
    }
    setState(() {
      _testBusy = true;
      _testState = '正在请求…';
    });
    final String probe = _s.targetLang.startsWith('zh') ? 'Hello' : '你好';
    final LookupResult r = await p.lookup(probe);
    if (!mounted) return;
    final String first = r.isEmpty
        ? ''
        : (r.entries.first.translation.isNotEmpty
              ? r.entries.first.translation
              : r.entries.first.definitions.join(' / '));
    setState(() {
      _testBusy = false;
      _testOk = first.isNotEmpty;
      _testState = first.isEmpty
          ? '失败：' + (r.error ?? '没返回内容（检查密钥 / 网络 / 模型）')
          : '成功：$first';
    });
  }
}
