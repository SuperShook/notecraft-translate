import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engines/book_locator.dart';
import 'anchor/anchor.dart';
import 'excerpt/excerpt_contract.dart';
import 'excerpt/excerpt_locator.dart';
import 'fixture/fake_book.dart';
import 'ink/ink_cells.dart';
import 'ink/ink_contract.dart';
import 'ink/ink_eraser.dart';
import 'ink/ink_eraser_layer.dart';
import 'ink/ink_freehand.dart';
import 'ink/ink_input.dart';
import 'ink/ink_painter.dart';
import 'proto_store.dart';

/// 原型统一使用的字体族。必须是应用自带的那一个（pubspec 里 assets/fonts/NotoSansSC-VF.ttf，
/// family 名 `NotoSansSC`），**不能留空让平台挑**：
///   * 留空时 golden 测试回退到 Ahem 类字体，每个字形都是实心方块；
///   * web 构建里 Flutter 只带 Roboto，中文全是豆腐块。
const String kProtoFontFamily = 'NotoSansSC';

/// 原型外壳：两条链条在同一页上跑。
///
/// 刻意用最朴素的布局 —— 原型要验的是链路，不是界面。等链路稳了，
/// 这套东西会被搬进正式的阅读页（hybrid_main.dart），那时才接真实引擎。
class ProtoShell extends StatefulWidget {
  const ProtoShell({super.key, this.store, this.book});

  /// 不传就用 prefs。测试里传 [MemoryProtoStore] 躲开平台通道。
  final ProtoStore? store;

  /// 不传就自建一本假书。
  ///
  /// 必须可注入：摘录的文本指纹、矩形、命中测试**全部来自同一本书**。
  /// 如果外壳自己造一本、验收脚本又造另一本（哪怕内容一样但排版参数不同），
  /// 画面上的文字位置和摘录矩形就会对不上 —— 这种错只有看图才发现得了。
  ///
  /// 类型是 [LocatableBook] 而不是 `FakeBook`：这条链的每一处都只依赖「能定位、
  /// 能选字的书」这个接口，换成真引擎（引擎侧实现它）时这里一个字都不用改。
  /// 假书只多做一件事 —— 它同时实现了 `CellBook`，所以字格笔迹那条路能走通。
  final LocatableBook? book;

  @override
  State<ProtoShell> createState() => _ProtoShellState();
}

enum _Tool { select, pen, highlighter, eraser }

class _ProtoShellState extends State<ProtoShell> {
  late final ProtoStore _store = widget.store ?? PrefsProtoStore();
  late final LocatableBook _book = widget.book ?? FakeBook();

  /// 这本书有多少页。
  ///
  /// [LocatableBook] 上没有「页数」这个查询 —— 页码本身就是排版产物。所以这里
  /// 用「第 n 页还在不在」往后探，探到空为止（上限防呆）。只在启动时做一次。
  /// 真引擎接上之后，更好的来源是引擎自己的总页数状态（它已经有了）。
  late final int _pageTotal = _probePageTotal();

  int _probePageTotal() {
    int n = 0;
    while (n < 5000 && _book.locatorAtPage(n) != null) {
      n++;
    }
    return n == 0 ? 1 : n;
  }
  late final ExcerptLocator _locator = ExcerptLocator(book: _book);

  ProtoDoc? _doc;
  int _revision = 0;
  _Tool _tool = _Tool.select;
  final ExcerptKind _kind = ExcerptKind.highlight;
  int _page = 0;

  EraserMode _eraserMode = EraserMode.wholeStroke;
  double _eraserDiameter = 12;

  /// 统一的撤销栈。
  ///
  /// 每项是「怎么把这一步反向做回去」。不用 `removeLast()`：擦除会把一笔变成两段、
  /// 或者把整笔删掉，事后没法从结果反推出原来是什么样子 —— 只能事先记下来。
  final List<void Function()> _undo = <void Function()>[];

  /// 拖选的两个端点（页框坐标）。拖完就清空。
  Offset? _selStart;
  Offset? _selEnd;
  bool _dragging = false;

  /// 本次拖选结束时要追加的那一段（Ctrl 多选就是一段一段往里塞）。
  final List<ExcerptRun> _pendingRuns = <ExcerptRun>[];

  /// 这次「攒段」是不是以 Ctrl 按下开始的。
  ///
  /// 语义（DECISIONS-anchor-v1 §E1）：按住 Ctrl 的每一次拖选都只是**加一段**，
  /// 攒到松开 Ctrl 后的第一次普通拖选才落成一条摘录。所以 Ctrl 段按完抬手不能收尾，
  /// 它要留在 [_pendingRuns] 里等下一段。
  bool _keptAlive = false;

  /// 摘录 id 的递增尾号。同一毫秒内连做两条摘录时不能撞 id。
  int _seq = 0;

  List<ExcerptPlacement> _placements = const <ExcerptPlacement>[];

  /// 每条摘录在当前排版下占的矩形（页 -> 矩形），键是摘录 id。
  ///
  /// **由 locator 现算**，画家只负责画 —— 于是画家不认识书，也不认识假书。
  /// 这是把「锚 → 矩形」的唯一实现留在 locator 里的前提：画家自己算的话，
  /// 它就得认识 FakeBook，链接真引擎时又得改一遍。
  Map<String, Map<int, List<Rect>>> _markRects = const <String, Map<int, List<Rect>>>{};

  /// Ctrl 攒着、还没落成摘录的那几段的矩形。
  Map<int, List<Rect>> _draftRects = const <int, List<Rect>>{};

  /// 按字格记的笔迹，**已经投影到当前排版**，画家直接画。
  ///
  /// 为什么要提前算：投影要问书要字格（异步），而画家是同步的。
  /// 这与摘录矩形同一种做法 —— 排版一变就重算一遍，画家永远只拿算好的结果。
  List<ExtraStroke> _freePaths = const <ExtraStroke>[];
  int _freeSeq = 0;

  /// 现在画在哪一层。
  ///
  /// 图层存在的唯一理由：让橡皮的「裁剪」与「穿透」真的不一样 —— 只有一层时
  /// 那两档行为完全相同，用户按下去找不到差别。层序 = 每层第一次被写到的先后。
  String _layer = InkStroke.baseLayer;
  int _layerSeq = 0;

  String _status = '就绪';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ProtoDoc d = await _store.load();
    if (!mounted) return;
    setState(() {
      _doc = d;
      _revision++;
    });
    await _replace();
  }

  Future<void> _replace() async {
    final ProtoDoc? d = _doc;
    if (d == null) return;
    final List<ExcerptPlacement> out = <ExcerptPlacement>[];
    // 顺带把每条摘录的矩形也现算出来 —— 它们是 locator 的产物，画家不该自己算。
    final Map<String, Map<int, List<Rect>>> rects = <String, Map<int, List<Rect>>>{};
    for (final Excerpt e in d.excerpts) {
      final ExcerptPlacement p = await _locator.place(e);
      out.add(p);
      rects[e.id] = await _locator.rectsFor(p);
    }
    if (!mounted) return;
    setState(() {
      _placements = out;
      _markRects = rects;
    });
    await _refreshDraftRects();
    await _projectFreehands();
  }

  /// 重算 Ctrl 攒着那几段的矩形。攒段、落地、翻页时都要过一次。
  Future<void> _refreshDraftRects() async {
    final Map<int, List<Rect>> out = <int, List<Rect>>{};
    for (final ExcerptRun r in _pendingRuns) {
      final Map<int, List<Rect>> one = await _locator.rectsForRun(r);
      for (final MapEntry<int, List<Rect>> e in one.entries) {
        out.putIfAbsent(e.key, () => <Rect>[]).addAll(e.value);
      }
    }
    if (!mounted) return;
    setState(() => _draftRects = out);
  }

  /// 把这一页上按字格记的笔迹投影成点位。解析不出来的一律**不画**（§A4）。
  Future<void> _projectFreehands() async {
    final ProtoDoc? d = _doc;
    if (d == null) return;
    final AnchorContext ctx = AnchorContext(book: _book);
    final List<ExtraStroke> out = <ExtraStroke>[];
    int dropped = 0;
    for (final FreehandInk f in d.freehandsFor('fake:$_page')) {
      final v = await f.projectVectors(ctx);
      if (v == null || v.length < 2) {
        dropped++;
        continue;
      }
      out.add((brush: f.brush, vectors: v));
    }
    if (!mounted) return;
    setState(() {
      _freePaths = out;
      if (dropped > 0) {
        _status = '有 $dropped 笔压在文字上的笔迹定位不到，先不画';
      }
    });
  }

  Future<void> _persist() async {
    final ProtoDoc? d = _doc;
    if (d == null) return;
    await _store.save(d);
  }

  Brush get _brush => _tool == _Tool.highlighter ? Brushes.highlighter : Brushes.pen;

  InkPage get _inkPage => _doc!.pageFor('fake:$_page');

  /// 这一页已有的层。新笔迹落在 [_layer] 上。
  List<String> get _layers {
    final List<String> used = _inkPage.layers;
    if (!used.contains(_layer)) used.add(_layer);
    return used;
  }

  void _addLayer() {
    setState(() => _layer = 'l${++_layerSeq}');
  }

  Future<void> _commit(InkStroke s) async {
    final ProtoDoc? doc = _doc;
    if (doc == null) return;

    // 先看这一笔是不是压在文字上。压上了就按字格分解记 —— 换排版之后它跟着那行字走；
    // 压不上（写在留白 / 页边）就还是老办法：页框坐标 + 一个页锚。
    // 这条分叉正是 DECISIONS-ink-v1 §C1 里 ② 与 ③ 的分界。
    final FreehandInk? free = await _tryDecompose(s);
    // 两条路都要带上当前层：换层之后再画，新笔迹落在新层上。
    if (free != null) {
      final List<FreehandInk> bag = doc.freehandsFor(s.pageId);
      setState(() {
        bag.add(free);
        _revision++;
        _undo.add(() {
          bag.remove(free);
        });
        _status = '这一笔压在文字上：${free.length} 点按字格记 —— 换排版后它跟着那行字走';
      });
      await _projectFreehands();
      await _persist();
      return;
    }

    final InkPage page = doc.pageFor(s.pageId);
    // 落笔时补一个页锚：位置不再由页框坐标独自承担，换纸张尺寸 / 转屏之后
    // 这一笔跟着纸走（DECISIONS-anchor-v1 §C1）。锚点取这一笔的起笔点 ——
    // 它是「用户从哪儿开始写」这个意图最直接的表达。
    final InkStroke onLayer = s.withLayer(_layer);
    final InkStroke anchored = onLayer.anchor != null
        ? onLayer
        : onLayer.withAnchor(PageAnchor(
            docId: 'fake-book',
            page: _page,
            u: (s.points.first.x / kPageFrame.width).clamp(0.0, 1.0),
            v: (s.points.first.y / kPageFrame.height).clamp(0.0, 1.0),
            pageW: kPageFrame.width,
            pageH: kPageFrame.height,
          ));
    setState(() {
      page.add(anchored);
      _revision++;
      _undo.add(() {
        page.strokes.remove(anchored);
      });
      _status = '在「$_layer」画了一笔：${s.length} 点，'
          '压感可见度 ${(s.pressureSpan * 100).toStringAsFixed(0)}%';
    });
    unawaited(_persist());
  }

  /// 试着把一笔按字格分解（§C3 ②）。做不到就返回 null，调用方退回整笔平移。
  ///
  /// 三个门槛，缺一不可：
  ///   1. 这一笔得**横跨一个字以上** —— 落在一个字里，字格表示并不比坐标更稳；
  ///   2. 书得给得出字格（引擎实现了 `CellBook` 才有，见 [cellsFor]）；
  ///   3. 这一笔得**真的压在某个行箱上** —— 写在页面下半部的留白里时，书也会给一个
  ///      「最近的行号」，那时按字格记就等于把随笔硬贴到一行字上。
  Future<FreehandInk?> _tryDecompose(InkStroke s) async {
    if (s.points.length < 2) return null;

    final BookLocator? a = await _book.locatorAt(_page, s.points.first.offset);
    final BookLocator? b = await _book.locatorAt(_page, s.points.last.offset);
    if (a == null || b == null || a.compareTo(b) == 0) return null;
    final bool forward = a.compareTo(b) < 0;
    final BookLocator from = forward ? a : b;
    final BookLocator to = forward ? b : a;

    final List<CharCell> cells = await cellsFor(_book, from, to);
    if (cells.length < 2) return null;

    final Rect box = inkBounds(s);
    if (!cells.any((CharCell c) => c.lineBox.overlaps(box))) return null;

    final BookSelection? sel = await _book.selectionBetween(from, to);
    if (sel == null || sel.text.trim().isEmpty) return null;

    return FreehandInk.decompose(
      id: 'f${DateTime.now().microsecondsSinceEpoch}-${_freeSeq++}',
      docId: 'fake-book',
      pageId: s.pageId,
      stroke: s,
      anchor: TextRangeAnchor(
        docId: 'fake-book',
        runs: <TextRange>[TextRange(start: from, end: to)],
        fingerprint: sel.text,
      ),
      cells: cells,
      layerId: _layer,
    );
  }

  Future<void> _erase(List<Offset> trail) async {
    if (trail.isEmpty || _doc == null) return;
    final InkPage page = _inkPage;
    final EraserSweep sweep = EraserSweep(
      centers: trail,
      radius: _eraserDiameter / 2,
    );

    int serial = 0;
    final EraseResult r = Eraser.erasePage(
      page,
      sweep,
      _eraserMode,
      nextId: () => 'k${DateTime.now().microsecondsSinceEpoch}-${serial++}',
      // 「本层」那几档只碰当前层 —— 有了层，裁剪与穿透才真的不一样。
      activeLayer: _layer,
    );

    // 档 4（全擦）连摘录一起擦。摘录是文字区间，不是点流 —— 只能整条删：
    // 拆成两半会得到两条各自语义残缺的摘录，用户无法理解发生了什么。
    final List<Excerpt> hitExcerpts = <Excerpt>[];
    if (_eraserMode.touchesExcerpts) {
      for (final ExcerptPlacement pl in _placements) {
        final Map<int, List<Rect>> rects = await _locator.rectsFor(pl);
        final bool hit = rects.values
            .expand((List<Rect> rs) => rs)
            .any((Rect rc) => sweepHitsRect(sweep, rc));
        if (hit) hitExcerpts.add(pl.excerpt);
      }
    }

    // 按字格记的笔迹不在 [InkPage.strokes] 里，只擦 strokes 会让它们变成擦不掉的鬼影。
    // 它们只能**整笔删**：几何是「落在哪个字的格子里」，裁一刀会得到两段各自
    // 锚在半截区间上的笔迹，语义上说不通（与摘录同一条道理）。
    final List<FreehandInk> hitFree = <FreehandInk>[];
    final bool sameLayerOnly = _eraserMode.reach == EraserReach.currentLayer;
    for (final FreehandInk f in _doc!.freehandsFor(page.pageId)) {
      if (sameLayerOnly && f.layerId != _layer) continue;
      final v = await f.projectVectors(AnchorContext(book: _book));
      if (v == null) continue;
      if (v.any((p) => sweep.covers(Offset(p.x, p.y)))) hitFree.add(f);
    }

    if (r.isEmpty && hitExcerpts.isEmpty && hitFree.isEmpty) return;

    setState(() {
      Eraser.apply(page, r);
      for (final FreehandInk f in hitFree) {
        _doc!.freehandsFor(page.pageId).remove(f);
      }
      for (final Excerpt e in hitExcerpts) {
        _doc!.excerpts.removeWhere((Excerpt x) => x.id == e.id);
      }
      _revision++;
      _undo.add(() {
        Eraser.revert(page, r);
        _doc!.freehandsFor(page.pageId).addAll(hitFree);
        _doc!.excerpts.addAll(hitExcerpts);
      });
      final String extra =
          (hitExcerpts.isEmpty ? '' : '，擦掉 ${hitExcerpts.length} 条摘录') +
              (hitFree.isEmpty ? '' : '，擦掉 ${hitFree.length} 笔压在文字上的笔迹');
      _status = r.netChange > 0
          ? '裁剪成 ${r.added.length} 段$extra'
          : '擦掉 ${r.removed.length} 笔$extra';
    });
    await _persist();
    if (hitExcerpts.isNotEmpty || hitFree.isNotEmpty) await _replace();
  }

  /// Ctrl 是否按着。它决定这次拖选是「加一段」还是「收尾出摘录」。
  ///
  /// 读的是全局键盘状态而不是 GestureDetector 的事件：拖选本身不带修饰键信息，
  /// 而 Ctrl 一定是在按下鼠标之前就按住的（Krita / Preview 的多选都是这个手感）。
  bool get _ctrlHeld => HardwareKeyboard.instance.isControlPressed;

  void _beginSelection(Offset at) {
    final bool ctrl = _ctrlHeld;
    // 普通拖选开始时，先把上一批「Ctrl 攒出来的段」落地成一条多段摘录。
    // 这样「Ctrl 拖两段 -> 普通拖一段」得到的是 2 条：前一条 2 段、后一条 1 段（验收 e）。
    if (!ctrl && _pendingRuns.isNotEmpty) unawaited(_commitPending());
    setState(() {
      _keptAlive = ctrl;
      _selStart = at;
      _selEnd = at;
      _dragging = true;
    });
  }

  void _updateSelection(Offset at) => setState(() => _selEnd = at);

  /// 把 [_pendingRuns] 攒成**一条**摘录（多段）。空的时候什么都不做。
  ///
  /// 取快照的动作在第一个 await 之前完成，所以这里可以对 [_pendingRuns] 放心清空 ——
  /// 调用方紧接着往里塞下一段也不会串。
  Future<void> _commitPending() async {
    final List<ExcerptRun> runs = List<ExcerptRun>.of(_pendingRuns);
    _pendingRuns.clear();
    _keptAlive = false;
    if (runs.isEmpty || _doc == null) return;

    final int now = DateTime.now().millisecondsSinceEpoch;
    final Excerpt? e = await _locator.makeExcerptFromRuns(
      id: 'e$now-${_seq++}',
      docId: 'fake-book',
      runs: runs,
      kind: _kind,
      color: _colorFor(_kind),
      now: now,
    );
    if (e == null) {
      if (mounted) setState(() => _status = '没选到字');
      return;
    }

    if (!mounted) return;
    setState(() {
      _doc!.excerpts.add(e);
      _status = e.runCount > 1
          ? '摘录 ${e.runCount} 段（${e.text.length} 字）'
          : '摘录「${e.text.replaceAll('\n', '⏎')}」';
    });
    await _persist();
    await _replace();
  }

  /// 抬笔：把这一段加进待合并的段；Ctrl 还按着就继续等下一段，否则立刻落地。
  Future<void> _endSelection() async {
    final Offset? a = _selStart;
    final Offset? b = _selEnd;
    setState(() {
      _selStart = null;
      _selEnd = null;
      _dragging = false;
    });
    if (a == null || b == null || _doc == null) return;

    final BookLocator? la = await _book.locatorAt(_page, a);
    final BookLocator? lb = await _book.locatorAt(_page, b);
    if (la == null || lb == null) return;

    final ExcerptRun run = ExcerptRun.normalized(la, lb);
    if (!run.isValid) {
      // 点了一下没拖动：这一段不算。但已攒的几段不能因此丢掉。
      if (!_keptAlive) await _commitPending();
      return;
    }

    _pendingRuns.add(run);
    if (_ctrlHeld) {
      if (!mounted) return;
      setState(() => _status = '已加 ${_pendingRuns.length} 段（按住 Ctrl 继续加）');
      // 攒下的段要**立刻**看得见（画家只拿算好的矩形，不自己问书）。
      await _refreshDraftRects();
      return;
    }
    await _commitPending();
  }

  static int _colorFor(ExcerptKind k) => switch (k) {
        ExcerptKind.highlight => 0xFFFFE082,
        ExcerptKind.underline => 0xFF4FC3F7,
        ExcerptKind.wavy => 0xFF81C784,
        ExcerptKind.strike => 0xFFE57373,
        ExcerptKind.note => 0xFFBA68C8,
      };

  void _removeExcerpt(Excerpt e) {
    setState(() {
      _doc!.excerpts.removeWhere((Excerpt x) => x.id == e.id);
      _undo.add(() => _doc!.excerpts.add(e));
      _status = '删掉一条摘录';
    });
    _persist();
    _replace();
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    setState(() {
      _undo.removeLast()();
      _revision++;
      _status = '撤销一步';
    });
    _persist();
    _replace();
  }

  @override
  Widget build(BuildContext context) {
    final ProtoDoc? d = _doc;
    return Scaffold(
      backgroundColor: const Color(0xFF2A2622),
      body: SafeArea(
        child: d == null
            ? const Center(child: CircularProgressIndicator())
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(width: 300, child: _sidePanel(d)),
                  Expanded(child: _pageArea(d)),
                ],
              ),
      ),
    );
  }

  Widget _sidePanel(ProtoDoc d) {
    final int unlocated = _placements
        .where((ExcerptPlacement p) => p.state == PlacementState.unlocated)
        .length;
    final int partial = _placements
        .where((ExcerptPlacement p) => p.state == PlacementState.partial)
        .length;
    return Container(
      color: const Color(0xFF1F1B18),
      padding: const EdgeInsets.all(14),
      child: ListView(
        children: <Widget>[
          const Text('笔记', style: TextStyle(color: Colors.white, fontSize: 15)),
          const SizedBox(height: 8),
          Text(
            '${d.excerpts.length} 条摘录 · ${d.strokeCount} 笔 · ${d.pointCount} 点'
            '${unlocated > 0 ? ' · $unlocated 未定位' : ''}'
            '${partial > 0 ? ' · $partial 条部分未定位' : ''}',
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
          const Divider(color: Colors.white12, height: 20),
          for (final ExcerptPlacement p in _placements)
            _row(
              p.excerpt.text.replaceAll('\n', '⏎'),
              // 每一段单独报，绝不拼成「第一段 start..最后一段 end」——
              // 那个区间根本不存在，显示出来就是在骗人。
              _placementLine(p),
              p.state == PlacementState.exact
                  ? const Color(0xFFDCD0BE)
                  : p.state == PlacementState.unlocated
                      ? const Color(0xFFE57373)
                      : const Color(0xFFFFB74D),
              () => _removeExcerpt(p.excerpt),
            ),
          const Divider(color: Colors.white12, height: 20),
          Text(_status, style: const TextStyle(color: Colors.white54, fontSize: 11)),
        ],
      ),
    );
  }

  /// 左栏一行的状态文案。
  ///
  /// 三种情况必须**看得见地**不同（§E4）：精确 / 部分未定位 / 全丢。
  /// 多段时把段数写出来 —— 「5 段 · 其中 2 段未定位」比一个红点有用得多。
  String _placementLine(ExcerptPlacement p) {
    final int n = p.excerpt.runCount;
    final String head = n > 1 ? '$n 段' : '1 段';
    return switch (p.state) {
      // 未定位与「部分未定位」都必须写出**几段**，只有一个红点等于没说。
      PlacementState.unlocated => '$head · 未定位：${p.note ?? ''}',
      PlacementState.partial => '$head · 其中 ${p.lostCount} 段未定位',
      PlacementState.repaired => n > 1 ? '$head · 已自愈' : '${p.excerpt.firstRunStart}  已自愈',
      PlacementState.exact => n > 1 ? '$head · 精确' : '${p.excerpt.firstRunStart}  精确',
    };
  }

  Widget _row(String a, String b, Color c, VoidCallback onDelete) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(a, style: TextStyle(color: c, fontSize: 12)),
                  Text(b, style: const TextStyle(color: Colors.white30, fontSize: 10)),
                ],
              ),
            ),
            InkWell(
              onTap: onDelete,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Text('×', style: TextStyle(color: Colors.white38, fontSize: 14)),
              ),
            ),
          ],
        ),
      );

  /// 一个层标签。当前层高亮；标签上写的就是 `layerId`（原型期不去给它起名字）。
  Widget _layerChip(String label, {VoidCallback? onTap}) {
    final bool active = onTap == null || label == _layer;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onTap ?? () => setState(() => _layer = label),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF9A5B33) : const Color(0xFF3A322A),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? Colors.white : Colors.white54,
              fontSize: 11,
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeButton(EraserMode m) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: InkWell(
          onTap: () => setState(() => _eraserMode = m),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: _eraserMode == m ? const Color(0xFF9A5B33) : const Color(0xFF3A322A),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              m.label,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ),
        ),
      );

  Widget _sizeButton(String label) => InkWell(
        onTap: () => setState(() {
          _eraserDiameter = (_eraserDiameter + (label == '+' ? 4 : -4)).clamp(4, 64);
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
        ),
      );

  /// 翻页前先把 Ctrl 攒着的段落地。
  ///
  /// 不落地会留下一个跨页的「半条摘录」：那几段的 locator 还指向上一页，
  /// 下一次普通拖选会把这一页的一段拼进去，出来一条横跨两页的怪东西。
  void _goPage(int next) {
    if (_pendingRuns.isNotEmpty) unawaited(_commitPending());
    setState(() => _page = next.clamp(0, _pageTotal - 1));
  }

  void _selectTool(_Tool t) {
    if (_pendingRuns.isNotEmpty) unawaited(_commitPending());
    setState(() => _tool = t);
  }

  Widget _pageArea(ProtoDoc d) {
    return Column(
      children: <Widget>[
        // 原型期窗口宽度不定（测试里只有 800），工具条必须能横向滚，
        // 否则 RenderFlex 直接溢出 —— 那会让所有 widget 测试一起变红。
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      _toolButton('选择', _Tool.select),
                      _toolButton('钢笔', _Tool.pen),
                      _toolButton('荧光', _Tool.highlighter),
                      _toolButton('橡皮', _Tool.eraser),
                      if (_tool == _Tool.eraser) ...<Widget>[
                        const SizedBox(width: 8),
                        for (final EraserMode m in EraserMode.values)
                          _modeButton(m),
                        const SizedBox(width: 8),
                        _sizeButton('-'),
                        Text(
                          _eraserDiameter.toStringAsFixed(0),
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                        _sizeButton('+'),
                      ],
                      _navButton('撤销', _undoLast),
                      // 层条。放在最后是因为它**一直要用**，而且画之前就要选好。
                      const SizedBox(width: 10),
                      for (final String l in _layers) _layerChip(l),
                      _layerChip('＋', onTap: _addLayer),
                    ],
                  ),
                ),
              ),
              _navButton('<', _page > 0 ? () => _goPage(_page - 1) : null),
              Text('第 ${_page + 1} / $_pageTotal 页',
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
              _navButton(
                '>',
                _page < _pageTotal - 1 ? () => _goPage(_page + 1) : null,
              ),
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: kPageFrame.width / kPageFrame.height,
              child: ClipRect(key: const ValueKey<String>('proto-page'), child: _stack(d)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _stack(ProtoDoc d) {
    final InkPainter base = InkPainter(
      page: _inkPage,
      draft: null,
      revision: _revision,
      frame: kPageFrame,
      inkColor: const Color(0xFF17120C),
      highlightColor: const Color(0xFFFFD54F),
      extras: _freePaths,
    );

    // Builder 是为了拿到**画布自己那块 RenderBox** 的尺寸：拖选的 localPosition 是
    // 相对它的，换算成页框坐标必须用同一个盒子，不能拿外层窗口的尺寸凑。
    final Widget canvas = _tool == _Tool.select
        ? Builder(
            builder: (BuildContext canvasCtx) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (DragStartDetails e) =>
                  _beginSelection(_toFrame(e.localPosition, canvasCtx)),
              onPanUpdate: (DragUpdateDetails e) =>
                  _updateSelection(_toFrame(e.localPosition, canvasCtx)),
              onPanEnd: (DragEndDetails e) => _endSelection(),
              child: CustomPaint(painter: base, size: Size.infinite),
            ),
          )
        : _tool == _Tool.eraser
            ? InkEraserLayer(
                frame: kPageFrame,
                diameter: _eraserDiameter,
                onErase: _erase,
              )
            : InkInputLayer(
                brush: _brush,
                frame: kPageFrame,
                painter: base,
                onCommit: (InkStroke s) => unawaited(_commit(s)),
              );

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Container(color: _book.style.background),
        CustomPaint(painter: _BookPainter(_book, _page, kProtoFontFamily)),
        CustomPaint(painter: _ExcerptPainter(_placements, _markRects, _draftRects, _page)),
        canvas,
        if (_dragging && _selStart != null && _selEnd != null)
          CustomPaint(painter: _SelPainter(_selStart!, _selEnd!)),
      ],
    );
  }

  Offset _toFrame(Offset local, BuildContext c) {
    final RenderBox box = c.findRenderObject()! as RenderBox;
    final Size s = box.size;
    return Offset(
      local.dx / s.width * kPageFrame.width,
      local.dy / s.height * kPageFrame.height,
    );
  }

  /// 文字按钮而不是 IconButton：golden 测试环境不带 MaterialIcons 字体，
  /// 图标会渲成方块。原型期的控件一律用文字，图才看得懂。
  Widget _navButton(String label, VoidCallback? onTap) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            minimumSize: const Size(34, 30),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            foregroundColor: Colors.white,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: onTap == null ? Colors.white24 : Colors.white70,
            ),
          ),
        ),
      );

  Widget _toolButton(String label, _Tool t) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: TextButton(
          onPressed: () => _selectTool(t),
          style: TextButton.styleFrom(
            backgroundColor: _tool == t ? const Color(0xFF9A5B33) : const Color(0xFF3A322A),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
      );
}

/// 画假书的正文。真实阅读页这里是 WebView2 纹理 / pdfrx 渲染结果，
/// 但覆盖层的坐标系与它一致，所以原型换成自绘不影响上层的任何算法。
class _BookPainter extends CustomPainter {
  _BookPainter(this.book, this.page, this.fontFamily);

  /// 只依赖接口：接真引擎时这里不用改签名。
  final LocatableBook book;
  final int page;

  /// 由外面传进来。**不要在这里写 'monospace'**：那是系统族名，golden 测试与
  /// web 构建里都没有，整页会渲成方块。原型期统一用应用自带的中文字体。
  final String? fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    // 正文是**自绘的假书**才画。真引擎那侧正文来自网页/纹理，这一层不参与 ——
    // 于是「换真书」不需要改这个画家，只需要换一本实现 LocatableBook 的书。
    if (book is! FakeBook) return;
    final FakeBook fake = book as FakeBook;

    final double sx = size.width / kPageFrame.width;
    final double sy = size.height / kPageFrame.height;
    canvas.save();
    canvas.scale(sx, sy);

    final List<Rect> rects = fake.lineRects(page);
    final TextPainter tp = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    // 字号由**字符格宽度**反推，不由行高反推。
    // 用行高算会在「每页行数少」时算出巨大字号，20 个字横向溢出被 maxLines 裁成黑条。
    final double charW = rects.isEmpty ? 12 : rects.first.width / fake.charsPerLine;
    final double fontSize = math.min(charW * 0.86, rects.isEmpty ? 12 : rects.first.height * 0.6);

    for (int i = 0; i < rects.length; i++) {
      final Rect r = rects[i];
      tp.text = TextSpan(
        text: fake.lineAt(page * fake.linesPerPage + i),
        style: TextStyle(
          color: fake.style.text,
          fontSize: fontSize,
          fontFamily: fontFamily,
        ),
      );
      tp.layout(maxWidth: r.width);
      tp.paint(canvas, Offset(r.left, r.center.dy - tp.height / 2));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BookPainter old) => old.page != page;
}

/// 把摘录画成底色。矩形是**现算的**，不是从存储里读的快照 —— 这正是整条链条的意义。
class _ExcerptPainter extends CustomPainter {
  _ExcerptPainter(this.placements, this.markRects, this.draftRects, this.page);

  final List<ExcerptPlacement> placements;

  /// 每条摘录现算出来的矩形（页 -> 矩形），键是摘录 id。
  ///
  /// 画家**不认识书、也不认识锚**：它只拿现成的矩形画。这是「锚 → 矩形只有一份
  /// 实现」的前提 —— 画家自己算就得认识 FakeBook，接真引擎时又得改一遍。
  final Map<String, Map<int, List<Rect>>> markRects;

  /// Ctrl 多选时**已经攒下、还没落成摘录**的那几段的矩形。
  ///
  /// 必须画：用户按着 Ctrl 一段一段点，如果画面上什么都不出现，他没法知道自己攒了几段、
  /// 攒在哪 —— 而这正是多段摘录唯一容易出错的地方（选错范围、漏一段）。
  final Map<int, List<Rect>> draftRects;

  final int page;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / kPageFrame.width, size.height / kPageFrame.height);
    // 先画还没落地的草稿段：它们比已落盘的摘录「更当前」，压在上面才不会被盖住。
    final List<Rect> draft = draftRects[page] ?? const <Rect>[];
    if (draft.isNotEmpty) {
      _drawOne(canvas, ExcerptKind.highlight, const Color(0xFFBA68C8), draft);
    }
    // **逐段**画：矩形是 locator 按 run 现算好传进来的，这里绝不把它们并成包围盒
    // （并框会把两段之间没选中的正文也涂上色）。
    for (final ExcerptPlacement p in placements) {
      _drawOne(canvas, p.excerpt.kind, Color(p.excerpt.color),
          markRects[p.excerpt.id]?[page] ?? const <Rect>[]);
    }
    canvas.restore();
  }

  /// 四种样式各画各的。**样式不落盘成几何**，落盘的只有 kind 一个枚举 ——
  /// 换配色、换线粗、换波浪周期都只改这里，旧摘录自动跟着变。
  void _drawOne(Canvas canvas, ExcerptKind kind, Color c, List<Rect> rects) {
    final Paint fill = Paint()..color = c.withValues(alpha: 0.42);
    for (final Rect r in rects) {
      switch (kind) {
        case ExcerptKind.highlight:
          canvas.drawRect(r, fill);
        case ExcerptKind.underline:
          canvas.drawRect(r, fill);
          canvas.drawRect(
            Rect.fromLTWH(r.left, r.bottom - 1.1, r.width, 1.4),
            Paint()..color = c,
          );
        case ExcerptKind.strike:
          canvas.drawRect(
            Rect.fromLTWH(r.left, r.center.dy - 0.7, r.width, 1.4),
            Paint()..color = c,
          );
        case ExcerptKind.wavy:
          _wave(canvas, r, c);
        case ExcerptKind.note:
          canvas.drawRect(r, fill);
          canvas.drawRect(
            Rect.fromLTWH(r.left - 3.5, r.top, 2.2, r.height),
            Paint()..color = c,
          );
      }
    }
  }

  /// 波浪下划线。周期按 4px 固定 —— 与字号无关，因为它是「样式」不是「排版」。
  void _wave(Canvas canvas, Rect r, Color c) {
    final Path path = Path();
    final double baseY = r.bottom - 1.4;
    const double amp = 1.5;
    const double period = 5.0;
    bool up = true;
    path.moveTo(r.left, baseY);
    for (double x = r.left + period; x <= r.right; x += period) {
      path.quadraticBezierTo(
        x - period / 2,
        up ? baseY - amp * 2 : baseY + amp * 2,
        x,
        baseY,
      );
      up = !up;
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = c,
    );
  }

  @override
  bool shouldRepaint(_ExcerptPainter old) => true;
}

class _SelPainter extends CustomPainter {
  _SelPainter(this.a, this.b);
  final Offset a;
  final Offset b;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / kPageFrame.width, size.height / kPageFrame.height);
    final Rect r = Rect.fromPoints(a, b);
    canvas.drawRect(r, Paint()..color = const Color(0x339A5B33));
    canvas.drawRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0xFF9A5B33),
    );
  }

  @override
  bool shouldRepaint(_SelPainter old) => old.a != a || old.b != b;
}

/// 笔迹坐标的可用范围检查。原型期自带一个，等正式接入时删掉。
///
/// 存在的理由：这是唯一能在开发期抓到「往页框外写坐标」的地方，
/// 一旦写坏，用户的笔迹会在换设备后跑到页外。
bool inkInBounds(InkStroke s, InkPageFrame f) {
  for (final InkPoint p in s.points) {
    if (p.x < -1 || p.y < -1 || p.x > f.width + 1 || p.y > f.height + 1) return false;
  }
  return true;
}

/// 点集的外接矩形。缩略图、精确裁剪、命中测试都要它。
Rect inkBounds(InkStroke s) {
  double l = double.infinity, t = double.infinity;
  double r = -double.infinity, b = -double.infinity;
  for (final InkPoint p in s.points) {
    l = math.min(l, p.x);
    t = math.min(t, p.y);
    r = math.max(r, p.x);
    b = math.max(b, p.y);
  }
  final double pad = s.brush.maxWidth / 2 + s.brush.taper;
  return Rect.fromLTRB(l - pad, t - pad, r + pad, b + pad);
}