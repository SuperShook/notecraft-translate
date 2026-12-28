/// 右侧「助手侧栏」：先做翻译，后续同栏接 AI 助手。
///
/// 用户 2026-11-14：「不做浮窗翻译，是右面单开侧栏翻译的。这个侧栏后面还要集成
/// AI 助手呢。」所以这里是一个**可复用的侧栏骨架**：
///
///   ┌ 翻译 │ AI 助手(占位) ───────── ✕ ┐
///   │ 源文本预览                        │
///   │ 目标语言 · [翻译]  进度 3/12       │
///   │ 译文（可选中复制）                │
///   └──────────────────────────────────┘
///
/// 体积控制：本文件只做"面板 + 控制器"，翻译逻辑全部复用
/// `lookup/paragraph_translate.dart` 与 `lookup/providers/*`，不重复实现。
library;

import 'package:flutter/material.dart';

import '../lookup/languages.dart';
import '../lookup/glossary.dart';
import '../lookup/lookup_models.dart';
import '../lookup/provider_meta.dart';
import '../lookup/paragraph_translate.dart';

/// 侧栏当前状态。
enum AssistantStatus { idle, working, done, failed }

/// 侧栏控制器：谁打开、翻什么、进度多少、结果是什么。
class AssistantController extends ChangeNotifier {
  AssistantController({required this.provider, this.targetLang = 'zh-CN'});

  /// 当前使用的翻译 provider（设置里换 provider 时直接替换）。
  LookupProvider provider;

  /// 目标语言（给 AI 的 prompt 与传统接口共用）。
  String targetLang;

  String _source = '';
  String _result = '';
  int _done = 0;
  int _total = 0;
  int _failures = 0;
  AssistantStatus _status = AssistantStatus.idle;
  String _lastError = '';
  List<String> _alternatives = <String>[];
  List<String> _notes = <String>[];

  /// 术语表（术语 → 译法）。非空且 [glossaryPostProcess] 时，对**译文**做替换。
  List<GlossaryTerm> glossary = const <GlossaryTerm>[];

  /// 术语表后处理开关（默认关：机翻盲替换会改坏句子）。
  bool glossaryPostProcess = false;

  /// 当前页可见文本（只有 [useContext] 时才随请求发出）。
  String visibleText = '';

  /// 是否附带上下文（默认关：会显著增加 token）。
  bool useContext = false;

  String get source => _source;
  String get result => _result;
  int get done => _done;
  int get total => _total;
  int get failures => _failures;
  AssistantStatus get status => _status;

  /// 失败原因（来自 provider 的 `LookupResult.error`，给人看的一句话）。
  String get lastError => _lastError;

  /// 备选译文（最多 3 条，来自结构化输出）。
  List<String> get alternatives => _alternatives;

  /// 译注（最多 3 条）。
  List<String> get notes => _notes;
  bool get busy => _status == AssistantStatus.working;

  /// 打开侧栏并翻译 [text]。
  Future<void> translate(String text, {String? to, String? context}) async {
    // 这一次请求的序号（**在 await 之前**取，之后所有回调都拿它比对）。
    final int seq = ++_reqSeq;
    bool stillCurrent() => seq == _reqSeq;
    // **先清洗**：PDF 文本可能带孤立代理项，直接发出去会抛
    // "Contains invalid characters"（EPUB 没事，因为它的文本是干净的）。
    _source = sanitizeForRequest(text).trim();
    _result = '';
    _alternatives = <String>[];
    _notes = <String>[];
    _failures = 0;
    _done = 0;
    _total = 0;
    if (_source.isEmpty) {
      _status = AssistantStatus.idle;
      notifyListeners();
      return;
    }
    // **提取不出文字的 PDF**（字体没有 ToUnicode 表，复制出来是方块）：
    // 直接告诉用户，不要发一段乱码去翻译（白花钱、还看不懂）。
    if (looksLikeUnusableText(_source)) {
      _status = AssistantStatus.failed;
      _lastError = '这段文字提取失败（PDF 字体缺少编码表），需要 OCR 才能翻';
      notifyListeners();
      return;
    }
    _status = AssistantStatus.working;
    notifyListeners();

    final ParagraphTranslation r = await translateParagraphs(
      _source,
      provider: provider,
      to: to ?? targetLang,
      context: useContext ? (context ?? visibleText) : '',
      onProgress: (int d, int t) {
        // 过期请求的进度**不许**改 UI（否则 B 的进度条会被 A 推着倒退）。
        if (!stillCurrent()) return;
        _done = d;
        _total = t;
        notifyListeners();
      },
    );
    // 反序完成：B 已经写完了，A 现在才回来 —— 整个结果丢弃。
    if (!stillCurrent()) return;
    _result = r.join();
    // 术语表**后处理**（默认关）：只替换译文，不动原文；AI 翻译靠提示词遵守术语表。
    if (glossaryPostProcess && glossary.isNotEmpty) {
      _result = applyGlossaryToTranslation(_result, glossary);
    }
    _alternatives = r.alternatives;
    _notes = r.notes;
    _failures = r.failures.length;
    _status = r.allFailed ? AssistantStatus.failed : AssistantStatus.done;
    _lastError = r.allFailed && r.error.isNotEmpty ? r.error : '';
    notifyListeners();
  }

  /// 当前请求序号。**每发起一次翻译就 +1**，只有序号相同的回调才允许发布结果。
  ///
  /// 为什么需要（T07 Q19）：`translate` 先把文本写进共享字段再 await，
  /// 进度与完成回调不核对"我是哪一次请求"。于是「慢 A + 快 B」反序完成时，
  /// A 会覆盖 B 的结果；`clear()` 之后旧请求仍能把结果写回来。
  int _reqSeq = 0;

  /// 当前请求是否还作数（供 UI/测试断言）。
  int get requestSeq => _reqSeq;

  /// 清空（切书 / 关面板时调用）。
  void clear() {
    // **让正在飞的请求作废**：clear 之后旧结果不许再改状态。
    _reqSeq++;
    _lastError = '';
    _alternatives = <String>[];
    _notes = <String>[];
    _source = '';
    _result = '';
    _done = 0;
    _total = 0;
    _failures = 0;
    _status = AssistantStatus.idle;
    notifyListeners();
  }
}

/// 右侧助手侧栏。
class AssistantPanel extends StatefulWidget {
  const AssistantPanel({
    super.key,
    required this.controller,
    required this.onClose,
    required this.targetLang,
    required this.onTargetLangChanged,
    required this.autoTranslate,
    required this.onAutoTranslateChanged,
    required this.providerId,
    required this.onProviderChanged,
    required this.tab,
    required this.onTabChanged,
    this.onOpenSettings,
    this.width = 320,
    this.palette,
  });

  final AssistantController controller;
  final VoidCallback onClose;

  /// 目标语言 code（如 `zh-CN`），由宿主保存。
  final String targetLang;
  final ValueChanged<String> onTargetLangChanged;

  /// 选中即翻译（免去每次点「翻译」）。
  final bool autoTranslate;
  final ValueChanged<bool> onAutoTranslateChanged;

  /// 当前翻译引擎（provider id）。
  final String providerId;

  /// 在侧栏里直接换引擎（用户 2026-11-14：不想每次都进设置）。
  final ValueChanged<String> onProviderChanged;

  /// 当前 tab：0 = 翻译，1 = AI 助手。由宿主持有（自动翻译要读它）。
  final int tab;
  final ValueChanged<int> onTabChanged;

  /// 打开翻译设置（服务/密钥/语言）。
  final VoidCallback? onOpenSettings;

  final double width;

  /// 与阅读器一致的配色（可为空，空则用主题）。
  final dynamic palette;

  @override
  State<AssistantPanel> createState() => _AssistantPanelState();
}

class _AssistantPanelState extends State<AssistantPanel> {
  // 转发表单字段，State 里少写 widget.*
  AssistantController get controller => widget.controller;
  VoidCallback get onClose => widget.onClose;
  VoidCallback? get onOpenSettings => widget.onOpenSettings;
  double get width => widget.width;
  bool get autoTranslate => widget.autoTranslate;
  String get targetLang => widget.targetLang;
  ValueChanged<String> get onTargetLangChanged => widget.onTargetLangChanged;
  ValueChanged<bool> get onAutoTranslateChanged =>
      widget.onAutoTranslateChanged;
  String get providerId => widget.providerId;
  int get tab => widget.tab;
  ValueChanged<int> get onTabChanged => widget.onTabChanged;
  ValueChanged<String> get onProviderChanged => widget.onProviderChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: Theme.of(context).dividerColor)),
        ),
        child: AnimatedBuilder(
          animation: controller,
          builder: (BuildContext context, Widget? _) => _content(context),
        ),
      ),
    );
  }

  /// 原文/译文比例（默认 0.4 = 四六开）。拖动中间的分隔条可调。
  double _ratio = 0.4;

  Widget _content(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _header(theme),
        const Divider(height: 1),
        if (tab == 1)
          Expanded(child: _aiPlaceholder(theme))
        else ...<Widget>[
          _toolbar(theme),
          const Divider(height: 1),
          Expanded(child: _splitView(theme)),
        ],
      ],
    );
  }

  /// 上：原文；中：可拖动分隔条；下：译文。**两块常驻**，空的时候给占位文案。
  Widget _splitView(ThemeData theme) {
    final int flexTop = (_ratio * 1000).round().clamp(180, 820);
    return Column(
      children: <Widget>[
        Expanded(flex: flexTop, child: _pane(theme, '原文', _sourceText(theme))),
        _dragHandle(theme),
        Expanded(
            flex: 1000 - flexTop, child: _pane(theme, '译文', _resultText(theme))),
      ],
    );
  }

  Widget _pane(ThemeData theme, String title, Widget child) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
            child: Text(title,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.hintColor)),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: child,
            ),
          ),
        ],
      );

  Widget _sourceText(ThemeData theme) {
    if (controller.source.isEmpty) {
      return Text('选中一段文字，点「翻译」',
          style:
              theme.textTheme.bodySmall?.copyWith(color: theme.hintColor));
    }
    return SelectableText(controller.source, style: theme.textTheme.bodyMedium);
  }

  Widget _resultText(ThemeData theme) {
    if (controller.status == AssistantStatus.working &&
        controller.result.isEmpty) {
      return Row(
        children: <Widget>[
          const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 8),
          Text('翻译中 ${controller.done}/${controller.total}',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.hintColor)),
        ],
      );
    }
    if (controller.status == AssistantStatus.failed) {
      final String msg = controller.lastError.isEmpty
          ? '翻译失败（检查网络或 API 配置）'
          : '翻译失败：${controller.lastError}';
      return Text(msg,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor));
    }
    if (controller.result.isEmpty) {
      return Text('暂无译文',
          style:
              theme.textTheme.bodySmall?.copyWith(color: theme.hintColor));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SelectableText(controller.result, style: theme.textTheme.bodyMedium),
        // **备选译文**：结构化输出才有（AI 引擎）；含义/语域有实质差异时才给。
        if (controller.alternatives.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Text('备选译文',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.hintColor)),
          const SizedBox(height: 4),
          for (int i = 0; i < controller.alternatives.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SelectableText(
                '${i + 1}. ${controller.alternatives[i]}',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
        // **译注**：解释术语/语气，同样来自结构化输出。
        if (controller.notes.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('译注',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.hintColor)),
                const SizedBox(height: 3),
                for (final String n in controller.notes)
                  SelectableText(n, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// 拖动分隔条改比例（上下拖动）。
  Widget _dragHandle(ThemeData theme) => MouseRegion(
        cursor: SystemMouseCursors.resizeRow,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (DragUpdateDetails d) {
            final double h = context.size?.height ?? 0;
            if (h <= 0) return;
            setState(() {
              _ratio = (_ratio + d.delta.dy / h).clamp(0.2, 0.8);
            });
          },
          child: Container(
            height: 9,
            alignment: Alignment.center,
            child: Container(
              height: 1,
              color: theme.dividerColor,
            ),
          ),
        ),
      );

  Widget _header(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      child: Row(
        children: <Widget>[
          _tabChip(theme, '翻译', 0),
          const SizedBox(width: 4),
          _tabChip(theme, 'AI 助手', 1),
          const Spacer(),
          if (onOpenSettings != null)
            IconButton(
              icon: const Icon(Icons.settings_outlined, size: 18),
              tooltip: '翻译设置',
              onPressed: onOpenSettings,
            ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            tooltip: '关闭',
            onPressed: onClose,
          ),
        ],
      ),
    );
  }

  Widget _tabChip(ThemeData theme, String label, int index) {
    final bool on = tab == index;
    return InkWell(
      onTap: () => onTabChanged(index),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? theme.colorScheme.surfaceContainerHighest : null,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label,
            style: theme.textTheme.labelMedium?.copyWith(
                color: on ? theme.colorScheme.onSurface : theme.hintColor)),
      ),
    );
  }

  /// AI 助手占位页（用户 2026-11-14：先留空白页，等选定现成库再实现）。
  Widget _aiPlaceholder(ThemeData theme) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.auto_awesome_outlined,
                  size: 26, color: theme.hintColor),
              const SizedBox(height: 10),
              Text('AI 助手（待接入）', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Text('接入方式待定（等选定现成方案）。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.hintColor)),
            ],
          ),
        ),
      );

  Widget _sourcePreview(ThemeData theme) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 110),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: SingleChildScrollView(
        child: Text(controller.source,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.hintColor)),
      ),
    );
  }

  Widget _toolbar(ThemeData theme) {
    final bool busy = controller.busy;
    final TargetLang current = targetLangByCode(targetLang);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: providerId,
                    isDense: true,
                    isExpanded: true,
                    style: theme.textTheme.labelSmall,
                    dropdownColor: theme.colorScheme.surfaceContainerHighest,
                    items: <DropdownMenuItem<String>>[
                      for (final ProviderMeta m in kProviderMetas)
                        DropdownMenuItem<String>(
                          value: m.id,
                          child: Text(m.name,
                              style: theme.textTheme.labelSmall,
                              overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (String? v) {
                      if (v != null) onProviderChanged(v);
                    },
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: <Widget>[
              Text('译成', style: theme.textTheme.labelSmall),
              const SizedBox(width: 6),
              DropdownButton<String>(
                value: current.code,
                isDense: true,
                underline: const SizedBox.shrink(),
                style: theme.textTheme.bodySmall,
                items: <DropdownMenuItem<String>>[
                  for (final TargetLang l in kTargetLangs)
                    DropdownMenuItem<String>(value: l.code, child: Text(l.label)),
                ],
                onChanged: (String? v) {
                  if (v != null) onTargetLangChanged(v);
                },
              ),
              const Spacer(),
              if (busy) Text('${controller.done}/${controller.total}',
                  style: theme.textTheme.labelSmall),
              if (busy) const SizedBox(width: 6),
              if (busy)
                const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          Row(
            children: <Widget>[
              Text('选中即翻译', style: theme.textTheme.labelSmall),
              const SizedBox(width: 4),
              Switch(
                value: autoTranslate,
                onChanged: onAutoTranslateChanged,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              const Spacer(),
              TextButton(
                onPressed: busy || controller.source.isEmpty
                    ? null
                    : () => controller.translate(controller.source),
                child: const Text('重新翻译'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _resultArea(ThemeData theme) {
    if (controller.status == AssistantStatus.working &&
        controller.result.isEmpty) {
      return const Center(
          child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (controller.status == AssistantStatus.failed) {
      final String msg = controller.lastError.isEmpty
          ? '翻译失败（检查网络或 API 配置）'
          : '翻译失败：${controller.lastError}';
      return Center(
        child: Text(msg,
            style:
                theme.textTheme.bodySmall?.copyWith(color: theme.hintColor)),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      child: SelectableText(
        controller.result,
        style: theme.textTheme.bodyMedium,
      ),
    );
  }
}
