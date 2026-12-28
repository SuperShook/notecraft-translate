// 墨层：盖在书页之上的手写 / 批注层。
//
// 为什么墨层是 Flutter 画的、而不是交给书页内核：EPUB 走 WebView2 离屏纹理、
// PDF 走 pdfrx，两者对 Flutter 都只是一张图。批注若要两边一致（同一套工具、
// 同一条撤销栈），就只能画在自己这一层上 —— 否则得在浏览器里和 PDF 渲染器里
// 各写一套，工具状态也会分裂成两份。
//
// 坐标契约（与 ink_model.dart 一致，别改）：
//   * 笔迹点是**窗格局部坐标**；宿主的 paneRects 是**舞台坐标**下的窗格矩形。
//   * 本控件必须铺满整个舞台并位于舞台原点，这样指针的 localPosition 就是舞台
//     坐标，paneRects 不需要再做一次换算。
//
// 三条硬规则的落点：
//   * 工具全局唯一（InkController），指针落在哪个窗格由 paneRects 命中决定；
//   * 一笔锁一格 —— 落笔时定下窗格，抬笔前不再改，跨格的那一笔画不出来；
//   * 撤销栈只有一条（InkHistoryV2），谁也不知道「上一步」属于哪一格。

import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;

import '../../app/log.dart';
import '../history/undoable_step.dart';
import '../tools/ink_model.dart';
import 'ink_display_color.dart';
import '../tools/ink_history_v2.dart';

// ── 控制器 ──────────────────────────────────────────────────────────────────

/// 笔记工具的**全局单一状态**：当前工具、橡皮擦档位、两种颜色、笔模式开关，
/// 以及那一条全局撤销栈。
///
/// 为什么状态挂在控制器而不是每个窗格一份：拆分视图里一套工具要同时作用于两页，
/// 用户在左页选「手写」，右页也该是手写。窗格只是落点，不是状态的主人。
///
/// 它不持有 BuildContext、不认识 hybrid / pdfrx —— 所以能脱离控件跑单测。
int _eraseCallCount = 0;



/// 橡皮拖动的批量状态（一次拖动 = 一步撤销）。
final Map<Stroke, FreehandStroke> _eraseBatch = Map<Stroke, FreehandStroke>.identity();
bool _erasing = false;
int _batchSeq = 0;

/// 跨页/跨书撤销提示的开关（默认开）。设置面板以后挂到这个 ValueNotifier 上。
final ValueNotifier<bool> kUndoToastEnabled = ValueNotifier<bool>(true);

/// **高亮要不要进笔记栏**（默认开）。关掉 = 高亮只留在纸面上，笔记栏不生成行。
final ValueNotifier<bool> kHighlightsIntoNotes = ValueNotifier<bool>(true);

/// 一次撤销/重做动了什么：给跨页/跨书提示用（不影响栈本身）。
class UndoAction implements UndoableStep {
  const UndoAction({
    required this.verb,
    required this.what,
    required this.pages,
    required this.books,
    this.boardLabel,
    this.noteLabel,
    this.snippet,
  });

  /// 墨迹/笔记树/自由画布都走"栈 + 各自恢复"：墨迹靠重放，
  /// 所以这两个是空实现（栈不会调用它们）。
  @override
  void revert() {}

  @override
  void apply() {}

  /// '撤销' / '重做'
  final String verb;

  /// '笔画' / '橡皮' / '操作'
  final String what;

  /// 这一步涉及的页号（0 基）。
  final Set<int> pages;

  /// 这一步涉及的书键。
  final Set<String> books;

  /// 自由画布（freespace）等"非书容器"的名字；null = 按书+页描述。
  @override
  final String? boardLabel;

  /// 笔记类动作的对象名（笔记名）；null = 不是笔记动作。
  final String? noteLabel;

  /// 摘录/高亮类动作的正文前几个字（写在书名+页号后面，用来区分）。
  final String? snippet;

  /// 与"当前页/当前书"是否无关（无关时界面该给提示）。
  bool isElsewhere({required String bookKey, required int page}) =>
      (books.isNotEmpty && !books.contains(bookKey)) ||
      (pages.isNotEmpty && !pages.contains(page));

  /// 人看的描述。两种形态：
  ///   墨迹：撤销了《书名》第 100 页的笔画
  ///   笔记类（摘录 / 树关系）：撤销了笔记《行为三要素》的移动  ← **不带书和页**
  String describe({required String bookLabel}) {
    final String name = _clip(bookLabel);
    // 自由画布 / 非书容器：没有页码，也不该硬套书名。
    if (boardLabel != null) {
      return '$verb' + '了《' + _clip(boardLabel!) + '》上的' + what;
    }
    if (noteLabel != null) {
      // 笔记类动作：页码（有就带上）+ 正文前几个字，用来区分同名笔记。
      final String pageText = pages.isEmpty
          ? ''
          : '第 ' +
              ((pages.toList()..sort()).first + 1).toString() +
              ' 页';
      return '$verb' +
          '了笔记《' +
          _clip(noteLabel!) +
          '》' +
          pageText +
          '的' +
          what;
    }
    if (pages.isEmpty) {
      // 笔记类动作没有页码语义，硬凑"哪本书哪一页"只会让人困惑。
      return '$verb' + '了笔记《' + name + '》的' + what;
    }
    final List<int> ps = pages.toList()..sort();
    // 页号按"第 12、48 页"写（不要每个都带"第…页"，太啰嗦）。
    final String nums =
        ps.take(3).map((int p) => (p + 1).toString()).join('、');
    final String where = ps.length > 3
        ? '第 ' + nums + ' 等 ' + ps.length.toString() + ' 页'
        : '第 ' + nums + ' 页';
    final String tail =
        snippet == null ? '' : '「' + _clip(snippet!) + '」';
    return '$verb' + '了《' + name + '》' + where + '的' + what + tail;
  }

  /// 书名/笔记名最多 12 个字符，超出省略 —— 提示只有一行，宁可短。
  static String _clip(String s) =>
      s.length <= 12 ? s : s.substring(0, 12) + '…';
}

class InkController extends ChangeNotifier {
  InkController({InkHistoryV2? history}) : _history = history ?? InkHistoryV2();

  final InkHistoryV2 _history;

  /// 「不是墨」的笔画（宿主提供判据）：橡皮的任何一档都不许碰它们。
  /// 截图留痕框就是一个——它是笔记的几何，只是暂时还借墨层渲染。
  bool Function(Stroke stroke)? eraserSkip;

  /// 自上次落盘以来**改动过**的页号集合：页文件后端只写这几页。
  final Set<int> _dirtyPages = <int>{};

  Set<int> get dirtyPages => Set<int>.unmodifiable(_dirtyPages);

  /// 落盘成功后调用，清空脏页表。
  void markPagesSaved() => _dirtyPages.clear();

  UndoAction _describeStep(Object? step, {required bool undone}) {
    final Set<int> pages = <int>{};
    final Set<String> books = <String>{};
    String what = '操作';
    void add(Iterable<Stroke> ss) {
      for (final Stroke s in ss) {
        pages.add(s.page ?? 0);
        if (s.bookKey.isNotEmpty) books.add(s.bookKey);
      }
    }

    if (step is DrawStep) {
      what = '笔画';
      add(step.strokes);
    } else if (step is EraseStep) {
      what = '橡皮';
      add(step.replaced);
      add(step.replacement);
    }
    return UndoAction(
      verb: undone ? '撤销' : '重做',
      what: what,
      pages: pages,
      books: books,
    );
  }

  /// 一步会影响哪些页：画步 = 它的笔迹；擦除步 = 被替换者 + 替换品。
  void _markDirtyPagesOfStep(Object? step) {
    if (step is DrawStep) {
      _markDirty(step.strokes);
      return;
    }
    if (step is EraseStep) {
      _markDirty(step.replaced);
      _markDirty(step.replacement);
      return;
    }
    _markDirty(_history.strokes);
  }

  void _markDirty(Iterable<Stroke> strokes) {
    for (final Stroke s in strokes) {
      _dirtyPages.add(s.page ?? 0);
    }
  }

  /// 撤销栈本体。宿主做「导出 / 落盘」时直接用它的 [InkHistoryV2.strokes]。
  InkHistoryV2 get history => _history;

  InkTool _tool = InkTool.pen;
  EraserMode _eraserMode = EraserMode.stroke;
  // 默认关：宿主一挂上墨层就不该立刻把鼠标从书页手里抢走。
  bool _enabled = false;
  Color _inkColor = const Color(0xFF1F1F1F);
  Color _highlightColor = const Color(0xFFFFD54F);

  /// 变更计数。绘制层拿它做 shouldRepaint 的判断依据 ——
  /// 比逐条比笔迹便宜，也比「反正重画」克制。
  int _revision = 0;

  int get revision => _revision;

  InkTool get tool => _tool;

  /// 换工具**不清栈、不留墨**：撤销栈是编辑历史，换工具不是编辑动作。
  set tool(InkTool v) {
    if (v == _tool) return;
    _tool = v;
    _notify();
  }

  EraserMode get eraserMode => _eraserMode;

  set eraserMode(EraserMode v) {
    if (v == _eraserMode) return;
    _eraserMode = v;
    _notify();
  }

  /// 笔模式开关。false = 指针穿透给书页（选中文字、滚动、点链接都还是书页的）。
  bool get enabled => _enabled;

  set enabled(bool v) {
    if (v == _enabled) return;
    _enabled = v;
    _notify();
  }

  /// 普通墨色（手写、直线、矩形、圆、套索、下划线类批注的默认笔色）。
  Color get inkColor => _inkColor;

  set inkColor(Color v) {
    if (v == _inkColor) return;
    _inkColor = v;
    _notify();
  }

  /// 荧光笔色。绘制时再乘 alpha，所以这里存的是「正色」。
  Color get highlightColor => _highlightColor;

  set highlightColor(Color v) {
    if (v == _highlightColor) return;
    _highlightColor = v;
    _notify();
  }

  /// 每次**墨迹入栈**时回调（DocumentUndo 靠它把适配器放进全局栈）。
  void Function(UndoAction action)? onStep;

  /// **上一次撤销/重做动了什么**：给「跨页/跨书撤销提示」用。
  /// 只记录最近一次动作，撤销栈本身仍然是全局一条。
  UndoAction? lastAction;

  bool get canUndo => _history.canUndo;

  bool get canRedo => _history.canRedo;

  /// 撤销一步。撤到的是擦除时，会把被擦掉的笔迹原样放回去。
  void undo() {
    Log.instance.info('ink', 'UNDO-CALL canUndo=' + _history.canUndo.toString() + ' depth=' + _history.undoDepth.toString());
    final Object? step = _history.undo();
    if (step == null) return;
    // 非擦除的步在这个调用里是空操作，所以不需要先判断它是什么。
    _history.restoreErased(step);
    // **只标这一步真正碰到的页**：以前是"所有页都脏"，撤销一次就把整本书的
    // 页文件全重写一遍（保守、正确，但白写）。
    _markDirtyPagesOfStep(step);
    lastAction = _describeStep(step, undone: true);
    _notify();
    Log.instance.info('ink', 'UNDO-DONE depth=' + _history.undoDepth.toString() + ' redo=' + _history.redoDepth.toString() + ' strokes=' + _history.strokeCount.toString() + ' masks=' +
            _history.strokes
                .whereType<FreehandStroke>()
                .fold<int>(0, (a, s) => a + eraseCirclesOf(s).length)
                .toString() +
            ' traces=' +
            _history.strokes
                .whereType<FreehandStroke>()
                .fold<int>(0, (a, s) => a + s.traces.length)
                .toString());
  }

  /// 重做一步。无可重做时静默返回。
  void redo() {
    final Object? step = _history.redo();
    if (step == null) return;
    _markDirtyPagesOfStep(step);
    lastAction = _describeStep(step, undone: false);
    _notify();
  }

  /// 当前全部笔迹，按落笔先后（跨窗格混排）。
  List<Stroke> get strokes => _eraseBatch.isEmpty
      ? _history.strokes
      : List<Stroke>.unmodifiable(<Stroke>[
          for (final Stroke st in _history.strokes) _eraseBatch[st] ?? st,
        ]);

  /// 只看某一格（1 基）的笔迹。
  List<Stroke> strokesInPane(int pane) => _history.strokesInPane(pane);

  int get strokeCount => _history.strokeCount;

  /// 清空全部墨迹。**进栈可撤** —— 清空也是一次编辑，
  /// 所以它直接复用擦除那条路径：一次擦掉全部，撤销就全回来。
  void clear() {
    if (_history.strokeCount == 0) return;
    _history.erase(_history.strokes);
    _notify();
  }

  /// 换书 / 关书时把墨迹与两套栈一起丢掉。与 [clear] 的区别：
  /// clear 是一次可撤销的编辑，reset 是把这一本书的墨迹整个忘掉。
  void reset() {
    // 探针：reset 清空全部墨（_boot 里调用）—— 与 HYDRATE 配对看。
    Log.instance.info('ink', 'RESET before=${strokeCount}');
    _history.clear();
    _notify();
  }

  /// 整批载入一本书的墨迹（打开书时由宿主调，内容来自 InkStore.load）。
  ///
  /// 三个语义，别和 [clear] / [reset] 混：
  /// * **整批替换**：当前内存里的墨迹全部让位给 [strokes]，不是追加；
  /// * **两套栈一起清空**：载入不是一步编辑，打开一本书不该能一路撤销回「刚载入」
  ///   甚至「什么都没载入」—— 那些状态用户从没见过（[clear] 恰恰是可撤销的编辑，
  ///   [reset] 是忘掉这本书，三者各不相同）；
  /// * **可再次载入**：同一个控制器换书时直接再调一次即可，不必先 reset。
  ///
  /// 交进来的笔迹会作为历史的基线：它参与「当前可见笔迹」，但不进撤销栈，
  /// 也不占 200 步的上限额度 —— 否则画得够多之后基线会被挤掉，表现是「关掉书
  /// 再打开，以前存的墨没了」。载入之后画的一笔照旧可撤可重做。
  void hydrate(List<Stroke> strokes) {
    // **探针**：hydrate 整体替换历史 —— 笔迹「莫名消失」首先要怀疑这里。
    Log.instance.info('ink',
        'HYDRATE before=${strokeCount} after=${strokes.length}');
    _history.resetTo(strokes);
    _notify();
  }

  /// **笔尾橡皮的设备状态**（用户裁定：这个按键就是切到橡皮/切回来）。
  ///
  /// 为什么不直接写 [tool]：写 tool 会牵动工具栏、宿主签名、落盘调度，一次切换
  /// 等于让上层跟着动一遍 —— 用户实测「按键要等好一会才切过去、而且很卡」。
  /// 这里只翻一个布尔，代价是墨层重画一次。
  bool _deviceEraser = false;

  bool get deviceEraser => _deviceEraser;

  set deviceEraser(bool v) {
    if (_deviceEraser == v) return;
    _deviceEraser = v;
    _notify();
  }

  /// **实际生效的工具**：设备在橡皮态时一律按橡皮走，与工具栏选中的工具无关。
  /// 所有「要不要接指针 / 建什么草稿 / 画什么光标」的判定都必须读这一个。
  InkTool get effectiveTool => _deviceEraser ? InkTool.eraser : tool;

  /// 落笔时由 InkLayer 调：把一条笔迹推进全局栈。
  void commit(Stroke stroke) {
    _markDirty(<Stroke>[stroke]);
    _history.push(<Stroke>[stroke]);
    onStep?.call(_describeStep(DrawStep(<Stroke>[stroke]), undone: false));
    _notify();
  }

  /// 一次提交**一组**笔迹，整组只占一步撤销。
  ///
  /// 与逐条 [commit] 的唯一差别是 push 一次而不是 N 次：历史里是一个
  /// DrawStep 带多条笔迹（InkHistoryV2.push 本来就收 Iterable，见
  /// tools/ink_history_v2.dart:74），撤销/重做、脏页标记、onStep 都按整组走。
  /// 用在「一次交互产出多条笔迹」的入口（目前是：看图窗里涂的一组字缩放
  /// 回书页 —— 用户眼里那是**一次**动作，撤一次该整组消失）。
  void commitGroup(Iterable<Stroke> strokes) {
    final List<Stroke> list = <Stroke>[
      for (final Stroke s in strokes) s,
    ];
    if (list.isEmpty) return;
    _markDirty(list);
    _history.push(list);
    onStep?.call(_describeStep(DrawStep(list), undone: false));
    _notify();
  }

  /// 用新笔画**替换**旧笔画（选中矩形调整大小后落痕：旧痕不叠加）。
  /// erase(旧,[新]) 一步撤销 ⟹ Ctrl+Z 回调整前、Ctrl+Y 到调整后。
  void replaceStroke(Stroke old, Stroke next) {
    _history.erase(<Stroke>[old], <Stroke>[next]);
    _notify();
  }

  /// 橡皮擦扫过之后由 InkLayer 调。命中判定整个交给模型的 [eraserTargets]，
  /// 三种擦法（按笔划 / 按块 / 穿透）的差别都在那里。返回擦掉了几条。
  /// 删掉指定笔迹（**一步撤销**）：判空删除用，走与擦除同一条历史路径。
  void eraseStrokes(Iterable<Stroke> hits) {
    _markDirty(hits);
    final List<Stroke> list = hits.toList();
    if (list.isEmpty) return;
    _history.erase(list);
    onStep?.call(
        _describeStep(EraseStep(list, const <Stroke>[]), undone: false));
    _notify();
  }

  int eraseAlong(EraserSweep sweep, {double tolerance = 6}) {
    final Stopwatch swHit = Stopwatch()..start();
    final int histBefore = _history.strokes.length;
    final List<Stroke> hits = eraserTargets(
      sweep: sweep,
      candidates: _history.strokes,
      mode: _eraserMode,
      tolerance: tolerance,
      skip: eraserSkip,
    );
    swHit.stop();
    if (hits.isEmpty) return 0;
    final Stopwatch swRep = Stopwatch()..start();
    _history.erase(hits);
    swRep.stop();
    final Stopwatch swNotify = Stopwatch()..start();
    _notify();
    swNotify.stop();
    _eraseCallCount++;
    if (_eraseCallCount % 10 == 0) {
      Log.instance.info('ink', 'ERASE-COST via=along n=' + _eraseCallCount.toString() +
          ' hist=' + histBefore.toString() +
          ' matched=' + hits.length.toString() +
          ' hitUs=' + swHit.elapsedMicroseconds.toString() +
          ' repUs=' + swRep.elapsedMicroseconds.toString() +
          ' notifyUs=' + swNotify.elapsedMicroseconds.toString());
    }
    return hits.length;
  }

  /// **按块擦 = 布尔差**：把扫掠圆扫到的段落从笔迹里挖掉，剩下的段留下。
  ///
  /// 与 [eraseAlong] 的区别只有一点：eraseAlong 是「命中就整条删」，这里是
  /// 「挖掉被扫到的部分」。用户的原话是「从笔迹中除去这个橡皮光标所走过的
  /// 轨迹」—— 所以半径 = 当前笔刷尺寸，与笔迹自己的压力无关。
  ///
  /// 撤销粒度：一次拖动 = 删除一步 + 片段新增一步（两步）。片段必须重新入栈
  /// 才能参与「当前可见笔迹」，而历史的步只能表达「加」或「删」，
  /// 表达不了「替换」—— 这是模型的现状，先如实记录，不在这里偷偷改成两步.
  int erasePartialAlong(EraserSweep sweep, {double tolerance = 6}) {
    final Stopwatch eraseSw = Stopwatch()..start();

    final List<Stroke> touching = eraserTargets(
      sweep: sweep,
      candidates: _history.strokes,
      mode: EraserMode.stroke,
      tolerance: tolerance,
      skip: eraserSkip,
    );
    if (touching.isEmpty) return 0;
    final List<Stroke> pieces = <Stroke>[];
    for (final Stroke s in touching) {
      if (s is! FreehandStroke) continue;
      pieces.addAll(subtractSweep(s, sweep: sweep.points, radius: tolerance));
    }
    _history.erase(touching);
    if (pieces.isNotEmpty) _history.pushAll(pieces);
    eraseSw.stop();
    _eraseCallCount++;
    if (_eraseCallCount % 10 == 0) {
      Log.instance.info('ink', 'ERASE-COST n=' + _eraseCallCount.toString() +
          ' us=' + eraseSw.elapsedMicroseconds.toString() +
          ' hit=' + touching.length.toString());
    }
    _notify();
    return touching.length;
  }

  /// **遮罩擦除**：命中哪几条，就往它们身上追加一批擦除圆。
  ///
  /// 与 [erasePartialAlong] 的区别是本质的：那边切点重建几何（形状会变、
  /// 边缘跟着采样走），这里**原始点列一个都不动**，只在渲染时按圆剪掉 ——
  /// 形状绝对保真、切口等于笔刷圆弧。
  ///
  /// 投递方式是 [InkHistoryV2.eraseWithReplacement]：**删旧 + 放新在同一步里**，
  /// 撤销一次就回到擦除前（不是「删旧」「推新」两步）。
  /// [blotAt] 是**形状工厂**：分页层把 `PagedEraserSettings.blotAt` 递进来，
  /// 遮罩才可能与光标同形（方橡皮/长宽比）。不传 = 老语义（圆心 + tolerance
  /// 半径的圆）。为什么是回调而不是直接 import 分页层：本文件是连续流、PDF、
  /// 分页三处共用的下层，反过来依赖上层会把两层缠死，也没法在纯单测里跑。
  /// 一次橡皮拖动开始：拖动期间只记「谁被换成了什么」，不落历史。
  /// 还能撤几步（测试与调试用；真值在历史里）。
  int get undoDepth => _history.undoDepth;

  void beginEraseBatch() {
    _erasing = true;
    Log.instance.info('ink', 'ERASE-BEGIN n=' + _batchSeq.toString());
    _batchSeq++;
    _eraseBatch.clear();
  }

  /// 拖动结束：整段合成一步；没擦到任何笔迹 ⟹ 什么都不做（不占撤销步）。
  /// 结束一次橡皮拖动并**合成一步**。
  ///
  /// [drop] 里的笔迹（已被判空 ＝ 看不见了）不再写入替换品 ⟹ 它们在同一步里
  /// 一起消失；撤销这一步会把它们连同擦痕一起还原。**不额外多一步**，
  /// 否则那一步的内容在屏幕上看不出来（用户看到的就是「撤销要按两下」）。
  /// 本次橡皮拖动里"被改写后的那条笔迹"（判定谁被擦到看不见，就看这批）。
  List<FreehandStroke> get eraseBatchStrokes =>
      _eraseBatch.values.toList(growable: false);

  void endEraseBatch({Set<Stroke>? drop}) {
    _erasing = false;
    final int cm = _eraseBatch.values.fold<int>(0, (x, v) => x + v.trim.length);
    final int lm = _history.strokes.whereType<FreehandStroke>().fold<int>(0, (x, v) => x + v.trim.length);
    Log.instance.info('ink', 'ERASE-END n=' + _batchSeq.toString() + ' keys=' + _eraseBatch.length.toString() + ' commitMasks=' + cm.toString() + ' liveMasks=' + lm.toString());
    if (_eraseBatch.isNotEmpty) {
      final List<Stroke> gone = <Stroke>[];
      final List<Stroke> repl = <Stroke>[];
      for (final MapEntry<Stroke, FreehandStroke> e in _eraseBatch.entries) {
        gone.add(e.key);
        if (drop != null && drop.contains(e.value)) continue;
        repl.add(e.value);
      }
      _history.eraseWithReplacement(gone, repl);
      _markDirty(gone);
      _markDirty(repl);
      onStep?.call(_describeStep(EraseStep(gone, repl), undone: false));
      _eraseBatch.clear();
      _notify();
    }
  }

  int eraseMaskAlong(
    EraserSweep sweep, {
    double tolerance = 6,
    EraseCircle Function(Offset center)? blotAt,
  }) {
    final List<Stroke> touching = eraserTargets(
      sweep: sweep,
      candidates: _history.strokes,
      mode: EraserMode.stroke,
      tolerance: tolerance,
      skip: eraserSkip,
    );
    if (touching.isEmpty) return 0;
    final EraseCircle Function(Offset center) makeBlot =
        blotAt ?? (Offset c) => EraseCircle(c, tolerance);
    final List<EraseCircle> circles = <EraseCircle>[
      for (final Offset c in sweep.points) makeBlot(c),
    ];
    // **同一端重复擦只留最后一次的净结果**（[FreehandStroke.withErasedMerged]）：
    // 拖一次橡皮会挂上几十个形状，被后来那几刀完全盖住的旧形状留着只会让每次
    // 绘制多做几十个顶点的差集，屏幕上却一个像素都不变。
    final List<Stroke> replaced = <Stroke>[];
    for (final Stroke s in touching) {
      if (s is! FreehandStroke) continue;
      // 输入归一化：同义形状先合并，再交给唯一改动入口 withCuts。
      // **批量期要在上一刀的结果上累加**：受害者来自历史（仍是原件），
      // 直接用 s.trim 会把前几刀的遮罩丢掉 —— 用户看到的就是「只留一个跟着光标的小洞」。
      final FreehandStroke src = _eraseBatch[s] ?? s;
      // **存轨迹，不存圆**：一次拖动一条（点列 + 直径），渲染/判空时展开成圆
      // （[eraseCirclesOf]）。这样一次拖动只多一条记录，而不是几十~几百个圆。
      final List<EraseTrace> nextTraces = <EraseTrace>[
        ...src.traces,
        EraseTrace(sweep.points, circles.first.halfW * 2),
      ];
      final List<EraseCircle> nextCuts =
          <EraseCircle>[...src.trim, ...circles];
      // **惰性压缩**：平时只追加（增量合成的判据是"数量只增"），
      // 超过阈值才整体规范化一次（那次会让数量倒退，代价是这一帧整条重算）。
      final List<EraseCircle> merged = nextCuts.length > kCutsCompactAt
          ? normalizeCuts(nextCuts)
          : nextCuts;
      final Stopwatch oneSw = Stopwatch()..start();
      final FreehandStroke cutPiece = src.withTraces(nextTraces);
      oneSw.stop();
      _eraseCallCount++;
      if (_eraseCallCount % 10 == 0) {
        Log.instance.info('ink', 'ERASE-WRITE n=' + _eraseCallCount.toString() +
            ' cuts=' + cutPiece.trim.length.toString() +
            ' shareUs=' + oneSw.elapsedMicroseconds.toString() +
            ' touched=' + touching.length.toString());
      }
      replaced.add(cutPiece);
    }
    if (replaced.isEmpty) return 0;
    // **一步入栈**（撤销一次回到擦除前）：替换结果挂在擦除步自己身上，而不是
    // 先 erase 再 pushAll —— 那是两步，且第一次撤销屏幕会直接空白。
    if (_erasing) {
      // 拖动期：只记替换关系，不落历史（一次拖动结束时合成一步）。
      for (int i = 0; i < touching.length && i < replaced.length; i++) {
        final Stroke r = replaced[i];
        if (r is FreehandStroke) _eraseBatch[touching[i]] = r;
      }
      _notify();
      return touching.length;
    }
    Log.instance.info('ink', 'ERASE-PUSH erasing=' + _erasing.toString() + ' touching=' + touching.length.toString() + ' batch=' + _eraseBatch.length.toString());
    _history.eraseWithReplacement(touching, replaced);
    _notify();
    return touching.length;
  }

  /// **烘焙入口**：把掉出撤销窗口的擦除遮罩合并进几何（烘焙那一轮再设计，当前恒为空）。
  ///
  /// 为什么等下一帧再算，而不是调用时立刻算：烘焙要把笔迹的点列重算一遍，落在
  /// 落笔 / 拖动 / 绘制的路径上会直接卡住这一帧。等帧结束（画布已经画完）再算，
  /// 算完通知一次重画即可，用户看不到中间态。
  ///
  /// 为什么不丢进 isolate：撤销栈是按**对象身份**认笔迹的（擦除的受害者集合、
  /// 槽位里的原始笔迹），跨 isolate 搬回来的是副本，身份一换，撤销就会还原到
  /// 一条谁也不认识的笔迹上。
  ///
  /// 同一时刻只排一次：连点几次只会在下一帧烘焙一次。
  Future<int> bakeErased({required int keepDepth}) {
    final Future<int>? pending = _bakePending;
    if (pending != null) return pending;
    final Future<int> job = _bakeAfterFrame(keepDepth);
    _bakePending = job;
    return job;
  }

  Future<int>? _bakePending;

  Future<int> _bakeAfterFrame(int keepDepth) async {
    try {
      await SchedulerBinding.instance.endOfFrame;
      final int baked = _history.bakeErased(keepDepth: keepDepth);
      if (baked > 0) _notify();
      return baked;
    } finally {
      _bakePending = null;
    }
  }

  void _notify() {
    _revision++;
    notifyListeners();
  }
}

// ── 墨层 ────────────────────────────────────────────────────────────────────

/// 盖在书页之上的墨层。
///
/// 它只管三件事：把指针的舞台坐标翻成窗格局部坐标、攒出一条 [Stroke]、把栈里的
/// 笔迹画出来。工具语义（谁产墨、谁是两点形状）全部读模型，自己不另外判断一套。
class InkLayer extends StatefulWidget {
  const InkLayer({
    super.key,
    required this.controller,
    required this.paneRects,
    required this.inkColor,
    required this.accent,
    this.onNeedTextTool,
  });

  /// 宿主拥有并释放它，本控件只监听。
  final InkController controller;

  /// 舞台坐标下的窗格矩形，index 0 对应 pane 1。
  final List<Rect> paneRects;

  /// 普通墨色（笔迹上没覆盖颜色时用它）。
  final Color inkColor;

  /// 橡皮擦与「正在画」的提示色。
  final Color accent;

  /// 文本类工具被启用时的通知口（宿主据此弹输入框 / 提示）。
  final ValueChanged<InkTool>? onNeedTextTool;

  @override
  State<InkLayer> createState() => _InkLayerState();
}

/// 正在画 / 正在擦的草稿。它不进撤销栈 —— 抬笔才成了编辑。
class _Draft {
  _Draft({
    required this.tool,
    required this.pane,
    required this.origin,
    required this.points,
    required this.isEraser,
    required this.eraserMode,
  });

  final InkTool tool;

  /// 落笔时就锁定的窗格（1 基）：一笔不许跨两格。
  final int pane;

  /// 该窗格左上角在舞台坐标里的位置，画草稿时用来还原成舞台坐标。
  final Offset origin;

  final List<Offset> points;

  final bool isEraser;

  final EraserMode eraserMode;
}

class _InkLayerState extends State<InkLayer> {
  _Draft? _draft;

  /// 草稿的变更计数。草稿是**原地改**点的（每帧新建一个 List 太亏），
  /// 所以对象身份不变，绘制层只能靠这个计数知道「该重画了」。
  int _draftTick = 0;

  /// 上一次已经知会过宿主的工具，避免同一个文本工具反复通知。
  InkTool? _notifiedTool;

  @override
  void initState() {
    super.initState();
    _notifiedTool = widget.controller.tool;
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(InkLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _notifiedTool = widget.controller.tool;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    // 控制器归宿主所有，这里绝不能 dispose 它。
    super.dispose();
  }

  /// 文本类工具（文本高亮 / 下划线 / 插入文字 / 插入图片 / 超链接）不产墨迹，
  /// 墨层对它们只能是「让开并喊一声」。
  static bool _isTextTool(InkTool t) =>
      t != InkTool.select && t != InkTool.eraser && !t.drawsInk;

  void _onControllerChanged() {
    final InkTool t = widget.controller.tool;
    if (t == _notifiedTool) return;
    _notifiedTool = t;
    final ValueChanged<InkTool>? notify = widget.onNeedTextTool;
    // 不看 enabled：工具是被宿主选中的，用户点「文本高亮」就是在要那个框，
    // 笔模式开关管的是指针归谁，不该顺手把这个请求吞掉。
    if (notify == null || !_isTextTool(t)) return;
    // 换工具往往发生在宿主 setState 的过程里，回调里再改状态会撞上
    // 「build 期间不能 setState」—— 所以推到本帧之后。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      notify(t);
    });
  }

  /// true = 整层不接指针，书页自己收走选中 / 滚动 / 链接。
  bool get _passThrough {
    final InkTool t = widget.controller.tool;
    return !widget.controller.enabled ||
        t == InkTool.select ||
        _isTextTool(t);
  }

  /// 指针所在窗格（1 基）。窗口外 / 还没有窗格时返回 0。
  /// 落在任何格子之外时按契约归到第 1 格 —— 边距上落笔也别丢。
  int _paneAt(Offset stagePoint) {
    if (widget.paneRects.isEmpty) return 0;
    for (int i = 0; i < widget.paneRects.length; i++) {
      if (widget.paneRects[i].contains(stagePoint)) return i + 1;
    }
    return 1;
  }

  void _onPanStart(DragStartDetails d) {
    final InkTool tool = widget.controller.tool;
    final int pane = _paneAt(d.localPosition);
    if (pane == 0) return;
    final Offset origin = widget.paneRects[pane - 1].topLeft;
    final Offset local = d.localPosition - origin;
    setState(() {
      _draft = _Draft(
        tool: tool,
        pane: pane,
        origin: origin,
        points: <Offset>[local],
        isEraser: tool == InkTool.eraser,
        eraserMode: widget.controller.eraserMode,
      );
      _draftTick++;
    });
  }

  void _onPanUpdate(DragUpdateDetails d) {
    final _Draft? draft = _draft;
    if (draft == null) return;
    final Offset local = d.localPosition - draft.origin;
    setState(() {
      if (draft.tool.isTwoPointShape) {
        // 两点形状只关心终点：起点在落笔那一刻就定了。
        if (draft.points.length < 2) {
          draft.points.add(local);
        } else {
          draft.points[1] = local;
        }
      } else {
        draft.points.add(local);
      }
      _draftTick++;
    });
  }

  void _onPanEnd(DragEndDetails d) {
    final _Draft? draft = _draft;
    if (draft == null) return;
    setState(() {
      _draft = null;
      _draftTick++;
    });
    _settle(draft);
  }

  void _onPanCancel() {
    // 手势被抢走（书页滚动 / 窗口失焦）时丢弃草稿：半条笔迹不该留墨。
    if (_draft == null) return;
    setState(() {
      _draft = null;
      _draftTick++;
    });
  }

  void _settle(_Draft draft) {
    final InkController c = widget.controller;
    if (draft.isEraser) {
      _settleErase(draft, c);
      return;
    }
    if (draft.tool.isTwoPointShape) {
      final Offset start = draft.points.first;
      final Offset end = draft.points.length > 1 ? draft.points[1] : start;
      // 点一下不留一个零面积框：那既看不见，又白占一步撤销。
      if (start == end) return;
      c.commit(ShapeStroke(
        tool: draft.tool,
        pane: draft.pane,
        start: start,
        end: end,
      ));
      return;
    }
    // 单点丢弃：否则「点一下」会在纸上留一个看不见的点，还占一步撤销。
    if (draft.points.length < 2) return;
    c.commit(FreehandStroke(
      tool: draft.tool,
      pane: draft.pane,
      points: draft.points,
    ));
  }

  void _settleErase(_Draft draft, InkController c) {
    final bool block = draft.eraserMode == EraserMode.block;
    // 按块擦要的是「拖出来的矩形」：两点就够，取终点和起点当对角。
    final List<Offset> points = block
        ? <Offset>[
            draft.points.first,
            draft.points.length > 1 ? draft.points.last : draft.points.first,
          ]
        : draft.points;
    if (points.isEmpty) return;
    // 一次拖动 = 一步撤销：擦多擦少都在 controller.eraseAlong 里合成一步。
    c.eraseAlong(EraserSweep(pane: draft.pane, points: points));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, Widget? child) {
        final InkController c = widget.controller;
        return IgnorePointer(
          ignoring: _passThrough,
          child: RepaintBoundary(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: _onPanStart,
              onPanUpdate: _onPanUpdate,
              onPanEnd: _onPanEnd,
              onPanCancel: _onPanCancel,
              child: CustomPaint(
                painter: _InkPainter(
                  strokes: c.strokes,
                  paneRects: widget.paneRects,
                  inkColor: widget.inkColor,
                  highlightColor: c.highlightColor,
                  accent: widget.accent,
                  draft: _draft,
                  draftTick: _draftTick,
                  revision: c.revision,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── 绘制 ────────────────────────────────────────────────────────────────────

/// 把笔迹画到画布上。窗格越界一律跳过 —— 宁可少画，也不画到错的位置。
class _InkPainter extends CustomPainter {
  _InkPainter({
    required this.strokes,
    required this.paneRects,
    required this.inkColor,
    required this.highlightColor,
    required this.accent,
    required this.draft,
    required this.draftTick,
    required this.revision,
  });

  final List<Stroke> strokes;
  final List<Rect> paneRects;
  final Color inkColor;
  final Color highlightColor;
  final Color accent;
  final _Draft? draft;

  /// 草稿改动计数（草稿对象原地变，身份比较不可靠）。
  final int draftTick;

  /// 控制器变更计数：它变了就一定有新笔迹 / 新颜色，必须重画。
  final int revision;

  @override
  void paint(Canvas canvas, Size size) {
    for (final Stroke s in strokes) {
      _paintInPane(canvas, s.pane, (Canvas c) => _paintStroke(c, s));
    }
    final _Draft? d = draft;
    if (d != null) {
      _paintInPane(canvas, d.pane, (Canvas c) => _paintDraft(c, d));
    }
  }

  /// 把画布平移到窗格原点再画：笔迹点存的是窗格局部坐标。
  void _paintInPane(Canvas canvas, int pane, void Function(Canvas) body) {
    if (pane < 1 || pane > paneRects.length) return;
    canvas.save();
    canvas.translate(paneRects[pane - 1].left, paneRects[pane - 1].top);
    body(canvas);
    canvas.restore();
  }

  void _paintStroke(Canvas canvas, Stroke s) => paintInkStroke(
        canvas,
        s,
        inkColor: inkColor,
        highlightColor: highlightColor,
      );

  void _paintDraft(Canvas canvas, _Draft d) {
    if (d.isEraser) {
      final Paint p = Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = kInkShapeWidth;
      if (d.eraserMode == EraserMode.block && d.points.length > 1) {
        canvas.drawRect(Rect.fromPoints(d.points.first, d.points.last), p);
      } else {
        _polyline(canvas, d.points, p);
      }
      return;
    }
    if (d.tool.isTwoPointShape && d.points.length > 1) {
      _paintStroke(
        canvas,
        ShapeStroke(
          tool: d.tool,
          pane: d.pane,
          start: d.points.first,
          end: d.points[1],
        ),
      );
      return;
    }
    _polyline(
      canvas,
      d.points,
      Paint()
        ..color = d.tool == InkTool.highlighter
            ? highlightColor.withValues(alpha: 0.45)
            : inkColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = d.tool == InkTool.highlighter
            ? kInkHighlighterWidth
            : kInkFreehandWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _polyline(Canvas canvas, List<Offset> points, Paint paint) =>
      paintInkPolyline(canvas, points, paint);

  @override
  bool shouldRepaint(_InkPainter old) =>
      old.revision != revision ||
      old.draftTick != draftTick ||
      old.draft != draft ||
      old.paneRects != paneRects ||
      old.inkColor != inkColor ||
      old.highlightColor != highlightColor ||
      old.accent != accent;
}

// ── 绘制原语（连续流的墨层与分页舞台共用）──────────────────────────────────
//
// 为什么搬出来：连续流按窗格平移、分页舞台按纸平移再乘倍率，但「手写多粗、
// 荧光笔怎么透出字、套索是虚线」是**同一支笔**的语义。各写一份，迟早一边改了
// 另一边没跟上 —— 那两支笔会连颜色规则都开始不同。

/// 手写线宽（逻辑像素）。
const double kInkFreehandWidth = 2.0;

/// 荧光笔线宽。
const double kInkHighlighterWidth = 12.0;

/// 形状（直线 / 矩形 / 椭圆 / 套索 / 橡皮框）线宽。
const double kInkShapeWidth = 1.6;

/// 虚线段的实长与空隙（dart:ui 没有 dash，自己切）。
const double kInkDashLength = 6.0;
const double kInkDashGap = 4.0;

/// 折线。只有一个点时画成圆点（草稿看起来才跟「笔尖落下去了」对得上）。
void paintInkPolyline(Canvas canvas, List<Offset> points, Paint paint) {
  if (points.isEmpty) return;
  if (points.length == 1) {
    // **单点 = 直径等于线宽的实心圆。**
    //
    // 这条共享分支服务**无压感**工具（荧光笔、套索之外的落单点）：它们的
    // 线宽就是 strokeWidth，所以点的直径也取 strokeWidth（半径一半）——
    // 「戳出来的点」与「画出来的线」同粗，与主流手写软件一致。
    // （有压感的笔（pen）不走这里：见 paged_ink_layer.dart 里
    //  paintPagedPressureStroke 的单点分支 —— 那边按 nominal × 压力取半径，
    // 与 perfect_freehand 的笔画宽度公式同口径。）
    final Paint dot = Paint()
      ..color = paint.color
      ..style = PaintingStyle.fill
      ..blendMode = paint.blendMode;
    canvas.drawCircle(points.first, paint.strokeWidth / 2, dot);
    return;
  }
  final Path path = Path()..moveTo(points.first.dx, points.first.dy);
  for (int i = 1; i < points.length; i++) {
    path.lineTo(points[i].dx, points[i].dy);
  }
  canvas.drawPath(path, paint);
}

/// 虚线折线。dart:ui 没有 dash 支持，自己按段长切。
void paintInkDashedPolyline(Canvas canvas, List<Offset> points, Paint paint) {
  for (int i = 0; i + 1 < points.length; i++) {
    final Offset a = points[i];
    final Offset b = points[i + 1];
    final double len = (b - a).distance;
    if (len == 0) continue;
    final Offset dir = (b - a) / len;
    double t = 0;
    while (t < len) {
      final double end = t + kInkDashLength > len ? len : t + kInkDashLength;
      canvas.drawLine(a + dir * t, a + dir * end, paint);
      t = end + kInkDashGap;
    }
  }
}

/// 把一条笔迹画到画布上。点的坐标系就是当前画布的坐标系 —— 调用方负责先把
/// 画布平移到那一格 / 那一页的原点，需要的话再乘显示倍率。
void paintInkStroke(
  Canvas canvas,
  Stroke s, {
  required Color inkColor,
  required Color highlightColor,
  /// 深色主题的黑白互换（见 [invertBlackWhiteColor]）：只碰黑白灰，彩色原样。
  bool invertBlackWhite = false,
}) {
  // 颜色优先级：笔迹自带的覆盖色 > 宿主给的默认色；再过一道显示映射。
  final Color raw = s.color ?? inkColor;
  final Color base = invertBlackWhite ? invertBlackWhiteColor(raw) : raw;
  final double? width = s.width;
  switch (s.tool) {
    case InkTool.pen:
      paintInkPolyline(
        canvas,
        s.points,
        Paint()
          ..color = base
          ..style = PaintingStyle.stroke
          ..strokeWidth = width ?? kInkFreehandWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    case InkTool.highlighter:
      // multiply：荧光笔压在字上要透出字，不是盖住字。
      paintInkPolyline(
        canvas,
        s.points,
        Paint()
          ..color = (s.color ?? highlightColor).withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = width ?? kInkHighlighterWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..blendMode = BlendMode.multiply,
      );
    case InkTool.lasso:
      paintInkDashedPolyline(
        canvas,
        s.points,
        Paint()
          ..color = base
          ..style = PaintingStyle.stroke
          ..strokeWidth = width ?? kInkShapeWidth,
      );
    case InkTool.line:
      canvas.drawLine(
        s.start,
        s.end,
        Paint()
          ..color = base
          ..style = PaintingStyle.stroke
          ..strokeWidth = width ?? kInkShapeWidth
          ..strokeCap = StrokeCap.round,
      );
    case InkTool.rect:
      canvas.drawRect(
        Rect.fromPoints(s.start, s.end),
        Paint()
          ..color = base
          ..style = PaintingStyle.stroke
          ..strokeWidth = width ?? kInkShapeWidth,
      );
    case InkTool.oval:
      canvas.drawOval(
        Rect.fromPoints(s.start, s.end),
        Paint()
          ..color = base
          ..style = PaintingStyle.stroke
          ..strokeWidth = width ?? kInkShapeWidth,
      );
    // 文本类 / 内容类工具不产墨迹；真出现在栈里也说明有 bug，
    // 默默跳过比画个莫名其妙的东西好。
    case InkTool.select:
    case InkTool.textHighlight:
    case InkTool.underline:
    case InkTool.textBox:
    case InkTool.imageBox:
    case InkTool.link:
    case InkTool.eraser:
      break;
  }
}
