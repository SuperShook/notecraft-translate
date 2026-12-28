/// Flutter 与「书页排版页」（WebView 里的 foliate，或 iframe 里的同一份）之间的协议层。
///
/// 这是 engine-v2 §E3 里那个**唯一的桥**：正文在网页里排、笔记和手写在 Flutter 里画，
/// 两边只交换两件事 —— 「某个锚现在在屏幕上的哪些矩形」（[ReaderPane.rectsOf]）
/// 与「屏幕上这个点落在哪个锚上」（[ReaderPane.cfiAt]）。**只问位置，不搬内容。**
///
/// 坐标约定：rects / cfiAt 的坐标以**那个窗格自己的左上角**为原点（CSS px）。
/// 窗格在舞台里的位置由 [ReaderLayout.paneRect] 给出，调用方自己加上去。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';

/// 一个阅读位置。
///
/// [cfi] 就是以后要落盘的那个锚（`BookLocator` 在 EPUB 侧的替代品）；其余字段都是
/// 「现在排到哪儿」的显示用信息，**不进存储**。
class ReaderLocation {
  const ReaderLocation({
    this.cfi = '',
    this.fraction,
    this.page,
    this.pages,
    this.chapterPage,
    this.chapterPages,
    this.label = '',
    this.tocId,
    this.href = '',
    this.atStart,
    this.atEnd,
  });

  final String cfi;
  final double? fraction;
  final int? page;
  final int? pages;

  /// 章内页码（1 起）：这一章里排到第几页。
  ///
  /// foliate 的 paginator 只排得动当前这一章，它自己报的页码就是这个量。
  /// 整本页数还没量完时，底栏可以退到这里，至少不是一片空白。
  final int? chapterPage;

  /// 本章一共排了几页（章内总量）。
  final int? chapterPages;

  /// 当前位置所属目录项的标题（foliate 的 TOCProgress 算好的）。
  final String label;

  /// 当前位置所属目录项的 **id**。
  ///
  /// foliate 给每个目录项发了全局自增 id，relocate 回来的就是这个。
  /// 按 id 判断才是准的：同一章里十几个小节共用一个 href，按 href 比会把整章点亮。
  final int? tocId;

  final String href;
  final bool? atStart;
  final bool? atEnd;

  static const ReaderLocation none = ReaderLocation();

  /// 0..1 的阅读进度；拿不到就算 0。
  double get progress => fraction?.clamp(0.0, 1.0) ?? 0;

  bool get isAtStart => atStart ?? false;
  bool get isAtEnd => atEnd ?? false;

  /// 整本页数已经量出来了没有（量完之前 [page] / [pages] 都是 null）。
  bool get hasBookPages => page != null && pages != null;

  /// 底栏该显示的当前页：优先整本，还没量完时退到章内。
  int? get displayPage => page ?? chapterPage;

  /// 底栏该显示的总页数：优先整本，还没量完时退到章内。
  int? get displayPages => pages ?? chapterPages;

  /// 「12 / 87」。两个数都凑不齐时给破折号 —— 跟 PDF 侧的兜底写法一致。
  String get pageLabel {
    final int? cur = displayPage;
    final int? total = displayPages;
    return cur == null || total == null ? '—' : '$cur / $total';
  }

  static ReaderLocation fromMap(Map<String, Object?> m) => ReaderLocation(
        cfi: _str(m['cfi']),
        fraction: _dbl(m['fraction']),
        page: _int(m['page']),
        pages: _int(m['pages']),
        chapterPage: _int(m['chapterPage']),
        chapterPages: _int(m['chapterPages']),
        label: _str(m['label']),
        tocId: _int(m['tocId']),
        href: _str(m['href']),
        atStart: m['atStart'] is bool ? m['atStart'] as bool : null,
        atEnd: m['atEnd'] is bool ? m['atEnd'] as bool : null,
      );
}

/// 整本页数的准备状态。
///
/// foliate 的 paginator 只排得动当前这一章（paginator.js:787-792），relocate 事件
/// 里也不带页码（paginator.js:960-969）。整本页数由书页那边另起一个离屏排版实例、
/// 把每一章都排一遍量出来，量一次就缓存 —— 只有版面参数（字号 / 行距 / 字体 /
/// 边距 / 栏数 / 纸面尺寸 / 列区尺寸）变了才会重量，翻页不会重量。
///
/// 所以这里报的是「还没量 / 正在量 / 好了」，界面据此决定要不要显示总页数，
/// 而不是靠猜一个会跳的数字。
class ReaderPager {
  const ReaderPager({
    this.state = 'idle',
    this.total = 0,
    this.sections = 0,
    this.ms = 0,
  });

  /// idle = 还没开始，或者这本书根本没有「页」这个概念（连续滚动）；
  /// measuring = 正在后台逐章排版；ready = 量完了，[total] 有效。
  final String state;

  /// 全书总页数，只有 [isReady] 为真时才有意义。
  final int total;

  /// 参与计页的章节数（spine 里 linear 不是 "no" 的那些）。
  final int sections;

  /// 这一轮量完花了多少毫秒（排查用，不进界面文案）。
  final int ms;

  static const ReaderPager none = ReaderPager();

  bool get isReady => state == 'ready' && total > 0;
  bool get isMeasuring => state == 'measuring';

  /// 已经能说出「共几页」了；说不出就是 null。
  int? get totalOrNull => isReady ? total : null;

  static ReaderPager fromMap(Map<String, Object?> m) => ReaderPager(
        state: _str(m['state']).isEmpty ? 'idle' : _str(m['state']),
        total: _int(m['total']) ?? 0,
        sections: _int(m['sections']) ?? 0,
        ms: _int(m['ms']) ?? 0,
      );
}

/// 目录的一条。扁平化之后的列表，[level] 是缩进层级。
class ReaderTocItem {
  const ReaderTocItem({
    this.id = -1,
    required this.label,
    this.href = '',
    this.level = 0,
  });

  /// foliate 的目录项 id；用来和 [ReaderLocation.tocId] 对上，从而只高亮一条。
  final int id;
  final String label;
  final String href;
  final int level;

  static ReaderTocItem fromMap(Map<String, Object?> m) => ReaderTocItem(
        id: _int(m['id']) ?? -1,
        label: _str(m['label']),
        href: _str(m['href']),
        level: _int(m['level']) ?? 0,
      );
}

/// 书页在窗格里的几何。边注带、批注块要贴的就是这个框。
class ReaderLayout {
  const ReaderLayout({
    this.paneRect = Rect.zero,
    this.viewport = Size.zero,
    this.page = Rect.zero,
    this.margin = 0,
    this.gap = 0,
    this.flow = 'paginated',
    this.columns = 1,
  });

  /// 窗格自己在舞台里的矩形（舞台坐标）。
  final Rect paneRect;

  /// 窗格的大小。
  final Size viewport;

  /// 纸张矩形（窗格坐标）。
  final Rect page;

  final double margin;
  final double gap;
  final String flow;
  final int columns;

  static const ReaderLayout none = ReaderLayout();

  static ReaderLayout fromMap(Map<String, Object?> m) => ReaderLayout(
        paneRect: _rect(m['paneRect']) ?? Rect.zero,
        viewport: _size(m['viewport']) ?? Size.zero,
        page: _rect(m['page']) ?? Rect.zero,
        margin: _dbl(m['margin']) ?? 0,
        gap: _dbl(m['gap']) ?? 0,
        flow: _str(m['flow']).isEmpty ? 'paginated' : _str(m['flow']),
        columns: _int(m['columns']) ?? 1,
      );
}

/// 书打开时的一次性信息。
class ReaderOpened {
  const ReaderOpened({
    required this.title,
    required this.author,
    required this.language,
    required this.toc,
  });

  final String title;
  final String author;
  final String language;
  final List<ReaderTocItem> toc;

  static ReaderOpened fromMap(Map<String, Object?> m) => ReaderOpened(
        title: _str(m['title']),
        author: _str(m['author']),
        language: _str(m['language']),
        toc: <ReaderTocItem>[
          for (final Object? e in (m['toc'] as List<Object?>? ?? const <Object?>[]))
            ReaderTocItem.fromMap(_map(e)),
        ],
      );
}

/// 下发到书页的样式/排版参数。键名与 `reader-bridge.js` 的默认对象一一对应。
typedef ReaderStyle = Map<String, Object?>;

const ReaderStyle kDefaultReaderStyle = <String, Object?>{
  'paper': '#F5F0E8',
  'ink': '#1C1917',
  'muted': '#57534E',
  'link': '#B45309',
  'bg': '#FFFDF8',
  'fontFamily': '',
  'fontSize': 100.0,
  'lineHeight': 1.72,
  'margin': 26.0,
  'gap': 10.0,
  'flow': 'paginated',
  'columns': 1,
  'justify': false,
  'hyphenate': false,
};

/// 一个窗格：一份独立的阅读位置。
///
/// 不拆分时只有一个（`bridge.primary`）；拆分视图时有两个（`bridge.panes[0..1]`）。
class ReaderPane {
  ReaderPane(this.index, this._send);

  final int index;
  final void Function(Map<String, Object?> message) _send;

  /// 书页那边是否已经 ready。
  final ValueNotifier<bool> ready = ValueNotifier<bool>(false);

  /// 书打开时的信息（目录在这里）。
  final ValueNotifier<ReaderOpened?> opened = ValueNotifier<ReaderOpened?>(null);

  /// 当前位置。
  final ValueNotifier<ReaderLocation> location =
      ValueNotifier<ReaderLocation>(ReaderLocation.none);

  /// 书页几何。
  final ValueNotifier<ReaderLayout> layout = ValueNotifier<ReaderLayout>(ReaderLayout.none);

  /// 整本页数的准备状态（见 [ReaderPager]）。
  final ValueNotifier<ReaderPager> pager = ValueNotifier<ReaderPager>(ReaderPager.none);

  int _seq = 0;
  final Map<int, Completer<Map<String, Object?>>> _pending =
      <int, Completer<Map<String, Object?>>>{};

  Map<String, Object?> _msg(String type, [Map<String, Object?> extra = const <String, Object?>{}]) =>
      <String, Object?>{'type': type, 'pane': index, ...extra};

  void next() => _send(_msg('next'));
  void prev() => _send(_msg('prev'));
  void goTo(String cfi) => _send(_msg('goto', <String, Object?>{'cfi': cfi}));

  /// 跳到一个目录项。传 href（foliate 会自己解析 fragment）比传 CFI 稳。
  void goToHref(String href) => _send(_msg('href', <String, Object?>{'href': href}));

  void goToFraction(double value) => _send(_msg('fraction', <String, Object?>{'value': value}));

  /// 按像素滚动（连续滚动模式里由滚轮驱动）。
  void scrollBy({double dx = 0, double dy = 0}) =>
      _send(_msg('scroll', <String, Object?>{'dx': dx, 'dy': dy}));

  /// 只缩放**页面大小**：把已经排好的页用 transform 放大，不重排、不换页。
  /// 和字号是两件事 —— 字号会重排（每页字数变、页码变），缩放只改变看的远近。
  void setZoom(double value) => _send(_msg('zoom', <String, Object?>{'value': value}));

  /// 只改**本窗格**的视图（拆分视图里两个窗格各有各的单页/双页/连续）。
  void applyMode(ReaderStyle patch) => _send(_msg('mode', <String, Object?>{'style': patch}));

  /// 撤掉网页里那层原生选中（蓝底）。只清调用方自己的状态是不够的：
  /// 章节文档自己的 Selection 对象还挂着，翻页 / 按 Esc 之后蓝底会留在纸上。
  void clearSelection() => _send(_msg('clearSelection'));
  void requestLocation() => _send(_msg('location'));

  /// 主动要一次整本页数。书页那边已经量过就直接回缓存，不会重量。
  void requestPager() => _send(_msg('pager'));

  /// 某个锚现在在屏幕上占哪些矩形。返回 null = **现在回答不了**（那一章还没排到屏幕上），
  /// 不是异常 —— 调用方按「未定位」处理，宁可不画也不画错。
  Future<List<Rect>?> rectsOf(String cfi) async {
    if (cfi.isEmpty) return null;
    final Map<String, Object?>? r = await _ask('rects', <String, Object?>{'cfi': cfi});
    if (r == null || r['ok'] != true) return null;
    final List<Object?> raw = r['rects'] as List<Object?>? ?? const <Object?>[];
    final List<Rect> out = <Rect>[];
    for (final Object? e in raw) {
      final Map<String, Object?> m = _map(e);
      out.add(Rect.fromLTWH(
        _dbl(m['x']) ?? 0,
        _dbl(m['y']) ?? 0,
        _dbl(m['w']) ?? 0,
        _dbl(m['h']) ?? 0,
      ));
    }
    return out;
  }

  /// 窗格内的一个点落在哪个锚上（落笔位置 → CFI）。
  Future<String?> cfiAt(double x, double y) async {
    final Map<String, Object?>? r =
        await _ask('cfiAt', <String, Object?>{'x': x, 'y': y});
    if (r == null || r['ok'] != true) return null;
    final String cfi = _str(r['cfi']);
    return cfi.isEmpty ? null : cfi;
  }

  Future<Map<String, Object?>?> _ask(String type, Map<String, Object?> extra) async {
    final int id = ++_seq;
    final Completer<Map<String, Object?>> c = Completer<Map<String, Object?>>();
    _pending[id] = c;
    _send(_msg(type, <String, Object?>{'id': id, ...extra}));
    try {
      return await c.future.timeout(const Duration(seconds: 4));
    } on TimeoutException {
      _pending.remove(id);
      return null;
    }
  }

  void feed(Map<String, Object?> m) {
    switch (_str(m['type'])) {
      case 'relocate':
        location.value = ReaderLocation.fromMap(m);
        break;
      case 'layout':
        layout.value = ReaderLayout.fromMap(m);
        break;
      case 'pager':
        pager.value = ReaderPager.fromMap(m);
        break;
      case 'rects':
      case 'cfiAt':
        final int? id = _int(m['id']);
        if (id == null) break;
        final Completer<Map<String, Object?>>? c = _pending.remove(id);
        if (c != null && !c.isCompleted) c.complete(m);
        break;
    }
  }

  void dispose() {
    for (final Completer<Map<String, Object?>> c in _pending.values) {
      if (!c.isCompleted) c.complete(<String, Object?>{'ok': false});
    }
    _pending.clear();
    ready.dispose();
    opened.dispose();
    location.dispose();
    layout.dispose();
    pager.dispose();
  }
}

/// 一次文字选区。**只在内存里活一瞬**，落了盘的是高亮（CFI + 原文），不是这个。
///
/// [rects] 的坐标原点是**那个窗格自己的左上角**、单位 CSS px ——
/// 与 [ReaderPane.rectsOf] 同一套约定，换算到舞台坐标是调用方的事。
class ReaderSelection {
  const ReaderSelection({
    required this.pane,
    required this.rects,
    required this.cfi,
    required this.text,
    required this.head,
    required this.tail,
  });

  final int pane;
  final List<Rect> rects;

  /// 选区的 CFI 起锚。选中内容跨节的极端情况由书页那边退化成空串。
  final String cfi;

  /// 选中的原文（书页那边截到 200 字）。
  final String text;

  /// 原文的前 / 后各 32 字。换书之后靠它在章节文本里重找，是自愈的原料。
  final String head;
  final String tail;

  bool get isEmpty => rects.isEmpty;

  /// 选区末尾的右下角 —— 浮窗就贴在它下面。
  Offset get anchor {
    Rect box = rects.first;
    for (final Rect r in rects) {
      box = box.expandToInclude(r);
    }
    return box.bottomRight;
  }

  static ReaderSelection? fromMap(Map<String, Object?> m) {
    final List<Object?> raw = m['rects'] as List<Object?>? ?? const <Object?>[];
    final List<Rect> out = <Rect>[];
    for (final Object? e in raw) {
      final Rect? r = _rect(e);
      if (r != null) out.add(r);
    }
    if (out.isEmpty) return null;
    final Map<String, Object?> q = _map(m['quote']);
    return ReaderSelection(
      pane: _int(m['pane']) ?? 0,
      rects: out,
      cfi: _str(m['cfi']),
      text: _str(m['text']),
      head: _str(q['head']),
      tail: _str(q['tail']),
    );
  }
}
/// 协议层。窗格之上只有「打开」「改排版」「要目录」三件事是全局的。
class ReaderBridge {
  ReaderBridge({
    required void Function(Map<String, Object?> message) send,
    this.onLog,
  }) : _send = send {
    panes = <ReaderPane>[ReaderPane(0, send), ReaderPane(1, send)];
  }

  final void Function(Map<String, Object?> message) _send;

  /// 书页那边打回来的日志（排查用）。
  final void Function(String message)? onLog;

  late final List<ReaderPane> panes;

  ReaderPane get primary => panes[0];

  /// 书页整体是否就绪。
  final ValueNotifier<bool> ready = ValueNotifier<bool>(false);

  /// 致命错误（解析失败之类）。
  final ValueNotifier<String?> error = ValueNotifier<String?>(null);

  /// 书页那边打回来的日志。
  final ValueNotifier<List<String>> logs = ValueNotifier<List<String>>(<String>[]);

  /// 当前的文字选区（没有就是 null）。翻页 / 点空白 / 按 Esc 都会置回 null。
  final ValueNotifier<ReaderSelection?> selection = ValueNotifier<ReaderSelection?>(null);

  void setPaneCount(int n) => _send(<String, Object?>{'type': 'panes', 'n': n});

  /// 翻一整跨页（双页模式）。左页走两步、右页自动跟上，见 pages 侧 syncSecondPane。
  void spreadTurn(int d) => _send(<String, Object?>{'type': 'spread', 'd': d});

  /// 打开一本书。[src] 是书页能 fetch 到的地址（虚拟域名或 iframe 同源路径）；
  /// 没有 [src] 时退回把字节塞进消息里。
  void open({required String name, String? src, List<int>? bytes}) {
    final Map<String, Object?> m = <String, Object?>{'type': 'open', 'name': name};
    if (src != null) {
      m['src'] = src;
    } else {
      m['bytes'] = bytes;
    }
    _send(m);
  }

  /// 下发排版参数。只传要改的键；传 `pane` 可以只改一个窗格。
  void applyStyle(ReaderStyle patch, {int? pane}) => _send(<String, Object?>{
        'type': 'mode',
        'pane': ?pane,
        'style': patch,
      });

  /// 缩放页面大小（所有窗格一起）。传 `pane` 只缩一个。
  void setZoom(double value, {int? pane}) => _send(<String, Object?>{
        'type': 'zoom',
        'pane': ?pane,
        'value': value,
      });

  void requestToc() => _send(<String, Object?>{'type': 'toc'});

  void ping() => _send(<String, Object?>{'type': 'ping'});

  void feed(Object? raw) {
    Map<String, Object?>? m;
    if (raw is Map) {
      m = _map(raw);
    } else if (raw is String) {
      try {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map) m = _map(decoded);
      } catch (_) {
        return;
      }
    }
    if (m == null) return;
    switch (_str(m['type'])) {
      case 'ready':
        ready.value = true;
        break;
      case 'opened':
        final ReaderOpened o = ReaderOpened.fromMap(m);
        for (final ReaderPane p in panes) {
          p.opened.value = o;
        }
        break;
      // 整本页数是「这本书」的属性，不是某个窗格的：两个窗格都该拿到同一份。
      case 'pager':
        final ReaderPager pager = ReaderPager.fromMap(m);
        for (final ReaderPane p in panes) {
          p.pager.value = pager;
        }
        break;
      case 'relocate':
      case 'layout':
      case 'rects':
      case 'cfiAt':
        final int i = (_int(m['pane']) ?? 0).clamp(0, panes.length - 1);
        panes[i].feed(m);
        break;
      case 'selection':
        final ReaderSelection? sel = ReaderSelection.fromMap(m);
        // 空选区和 'selectionClear' 是一回事，只是书页那边偶尔会发一个空 rects。
        // 只认「本桥最后一次报上来的那个窗格」，避免另一格的旧选区把浮窗抢回来。
        if (sel == null) {
          selection.value = null;
        } else {
          selection.value = sel;
        }
        break;
      case 'selectionClear':
        selection.value = null;
        break;
      case 'error':
        error.value = _str(m['message']);
        break;
      case 'log':
        final String s = _str(m['message']);
        logs.value = <String>[...logs.value, s];
        onLog?.call(s);
        break;
    }
  }

  void dispose() {
    for (final ReaderPane p in panes) {
      p.dispose();
    }
    ready.dispose();
    error.dispose();
    logs.dispose();
    selection.dispose();
  }
}

// ── 取值小工具（JSON 解码出来的类型不一定是我们以为的那个）────────────────────

Map<String, Object?> _map(Object? v) => v is Map
    ? v.map<String, Object?>((Object? k, Object? val) => MapEntry<String, Object?>(k.toString(), val))
    : <String, Object?>{};

String _str(Object? v) => v == null ? '' : v.toString();

int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : (v is String ? int.tryParse(v) : null));

double? _dbl(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

Rect? _rect(Object? v) {
  if (v is! Map) return null;
  final Map<String, Object?> m = _map(v);
  final double? x = _dbl(m['x']), y = _dbl(m['y']), w = _dbl(m['w']), h = _dbl(m['h']);
  if (x == null || y == null || w == null || h == null) return null;
  return Rect.fromLTWH(x, y, w, h);
}

Size? _size(Object? v) {
  if (v is! Map) return null;
  final Map<String, Object?> m = _map(v);
  final double? w = _dbl(m['w']), h = _dbl(m['h']);
  if (w == null || h == null) return null;
  return Size(w, h);
}
