/// 悬停取词的**雏形**：控制器（防抖 + 取消）与浮窗组件。
///
/// 用户 2026-11-14：「先做个雏形就行，不要太深入做，留好钩子就行。」
///
/// 所以这里只做三件事：
///   1. [HoverLookupController]：鼠标停住 320ms 才查；移动/离开立即取消；
///      同一个词不重复查（配合 `LookupCache`）；
///   2. [HoverLookupCard]：一个能看的浮窗（词卡 / 译文两种形态，由 provider 决定）；
///   3. 宿主接入只需要调 `controller.hover(word, globalPos)` / `controller.leave()`。
///
/// **没有做**（留钩子，后面按需加）：
///   · 取词命中（EPUB 有 `pagedHitAtNearest`，PDF 有 pdfrx 文本层）——宿主负责算出来喂进来；
///   · 浮窗跟随光标的避让/翻转；
///   · 多 provider 切换 UI / 设置项。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'lookup_models.dart';

/// 悬停取词控制器。
class HoverLookupController extends ChangeNotifier {
  HoverLookupController({
    required this.provider,
    this.delay = const Duration(milliseconds: 320),
    LookupCache? cache,
  }) : cache = cache ?? LookupCache();

  final LookupProvider provider;
  final Duration delay;
  final LookupCache cache;

  Timer? _timer;
  int _token = 0;

  String? _word;
  Offset? _anchor;
  bool _loading = false;
  LookupResult? _result;
  bool _disposed = false;

  String? get word => _word;
  Offset? get anchor => _anchor;
  bool get loading => _loading;
  LookupResult? get result => _result;
  bool get visible => _word != null;

  /// 鼠标停在一个词上。[text] 是取词结果（已 trim），[at] 是全局坐标（浮窗锚点）。
  void hover(String text, Offset at) {
    final String q = text.trim();
    if (q.isEmpty) {
      leave();
      return;
    }
    // 同一个词只是位置动了：只挪浮窗，不重新查。
    if (q == _word && _result != null) {
      _anchor = at;
      notifyListeners();
      return;
    }
    _timer?.cancel();
    final int token = ++_token;
    _word = q;
    _anchor = at;

    final LookupResult? cached = cache.get(q);
    if (cached != null) {
      _result = cached;
      _loading = false;
      notifyListeners();
      return;
    }

    _result = null;
    _loading = true;
    notifyListeners();
    _timer = Timer(delay, () => _run(token, q, at));
  }

  /// 鼠标离开文字 / 开始滚动 / 开始拖选：立即收起。
  void leave() {
    _timer?.cancel();
    _token++;
    if (_word == null && !_loading) return;
    _word = null;
    _anchor = null;
    _result = null;
    _loading = false;
    notifyListeners();
  }

  Future<void> _run(int token, String q, Offset at) async {
    try {
      final LookupResult r = await provider.lookup(q);
      if (_disposed || token != _token) return; // 已被新的一次悬停取代
      if (!r.isEmpty) cache.put(q, r);
      _result = r.isEmpty ? null : r;
      _loading = false;
      _anchor = at;
      notifyListeners();
    } catch (_) {
      if (_disposed || token != _token) return;
      _result = null;
      _loading = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// 浮窗：词卡（词典）或译文（翻译）。
///
/// 刻意做得简单：一个卡片 + 最大宽度 + 滚动；样式走主题，不写死颜色。
class HoverLookupCard extends StatelessWidget {
  const HoverLookupCard({
    super.key,
    required this.controller,
    this.maxWidth = 360,
    this.maxHeight = 240,
  });

  final HoverLookupController controller;
  final double maxWidth;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, Widget? _) {
        if (!controller.visible) return const SizedBox.shrink();
        final ThemeData theme = Theme.of(context);
        final LookupResult? r = controller.result;
        return Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(10),
          color: theme.colorScheme.surface,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: controller.loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : (r == null || r.isEmpty)
                      ? Text('未查到',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: theme.hintColor))
                      : _body(context, theme, r),
            ),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, ThemeData theme, LookupResult r) {
    final LookupEntry e = r.entries.first;
    final List<Widget> lines = <Widget>[];
    if (e.phonetic.isNotEmpty) {
      lines.add(Text(e.phonetic, style: theme.textTheme.bodySmall));
    }
    if (e.translation.isNotEmpty) {
      lines.add(Text(e.translation, style: theme.textTheme.bodyMedium));
    }
    for (final String d in e.definitions) {
      lines.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(d, style: theme.textTheme.bodyMedium),
      ));
    }
    for (final String ex in e.examples) {
      lines.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(ex,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor)),
      ));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(e.word.isEmpty ? r.query : e.word,
                  style: theme.textTheme.titleSmall),
            ),
            Text(e.source,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.hintColor)),
          ],
        ),
        const SizedBox(height: 6),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: lines,
            ),
          ),
        ),
      ],
    );
  }
}
