// 插图交互的**纯逻辑**：命中 / 平移 / 缩放 + 剪贴板导入的编排（D1）。
//
// 几何三条见下面各函数；剪贴板那一条（importClipboardImage / imagePasteKeyFor）
// 放这里是为了「读剪贴板」这件外部世界的事能被注入替身测到（宿主只负责真的
// 跑 PowerShell 拿字节，编排逻辑一处不重复）。
//
// ══ 为什么单独一个文件 ═══════════════════════════════════════════════════
// 宿主（hybrid_main.dart）已经一万八千行，把「这一点落在哪张图上」「拖到这个
// 位置后框该是多大」这类可判定算术再塞进去，只有两个后果：测不到（要跑起整个
// State 才触得到那三行）与改一处崩两处。这三条函数不读 setState、不碰磁盘、
// 不认识 Flutter widget，所以能在 test/image_ops_test.dart 里逐个数值钉死。
//
// ══ 与 paged_capture_layer 的几何同源（重要：改动请两处同步）═══════════════
// 蓝框抓手（reader/paged/paged_capture_layer.dart 的 _edgeRect /
// _cornerFromAnchor / _oppositeCorner / _clampToPage）已经把「8 个抓手各自怎么
// 算」这套规则跑成熟过一次。本文件**刻意不复用**那几个私有成员：
//   · 那是 State 的私有方法，抽出来要动那个成熟文件（本任务禁止触碰）；
//   · 两边坐标系也不同 —— 那边抓手拿的是外层已 clampToPage 过的点，
//     这边 resizeRect 自己负责夹页；照抄会多一层或漏一层夹取。
// 同一语义允许两处实现的前提是**测试钉住同一套数值表**。两边共同的规矩：
//   grip 编号：0=左上角 1=右上角 2=左下角 3=右下角 4=上边 5=右边 6=下边 7=左边
//   角：对角固定，越过对角换位、不塌线；边：只动那一条边，另外三条取原值
//   最小 6pt（不许塌成一条线）；结果夹在页内（越界贴边，不许出页）
// 同样的写法在 paged_capture_layer.dart:505-574 与 :996-1049。
// **任何一处改了数值（例如最小 6pt），必须同步另一处并同步测试。**
//
// ══ 为什么三个函数都「宁稳不炸」════════════════════════════════════════════
// 它们跑在指针事件里：一次拖拽每帧调一次 resizeRect。NaN / 零尺寸页（PDF 版面
// 还没加载完、EPUB 排版中途、双书切格那一瞬间）进来如果抛异常，后果是这一帧
// build 崩掉、整个阅读器灰屏 —— 用户看到的是「我拖了一下图，软件坏了」。
// 返回原值的代价只是这一帧没跟上，下一帧输入合法就自己好了。
// 这与 ImageElement 构造器**相反**（那边坏数据当场 ArgumentError）：构造器接的
// 是「要写进存档的事实」，这里接的是「一帧的输入」，错了都不该留进档案。
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'image_stroke.dart' show ImageElement;

/// 抓手拖出矩形时的最小边长（pt）。与 paged_capture_layer 的 6pt 同一把尺子，
/// 改动要同步（见文件头「几何同源」）。
const double kImageResizeMinSide = 6.0;

/// 这一下点在哪张插图上？[all] 是**全表**（多本书混在一起没关系）：身份只有
/// (bookKey, page)，先按这两条过滤，**pane 不参与判据**。
///
/// 为什么不看 pane（已裁决）：窗格是显示期的槽位 —— 双书拆格、左右换书、单双
/// 页切换都会让同一张图换个 pane 显示，而它的存档身份没变。把 pane 写进命中
/// 判据就会出现「图明明在这页上，只因为它在另一格里显示过所以点不着」。
/// 落盘键语义同样只有 (bookKey, page)（ink_store 的 loadImages/saveImages）。
///
/// 重叠取**面积最小**的那张（用户裁定；与宿主 _rectHitOf 对留痕矩形的判据同源，
/// 见 hybrid_main.dart:6634 那条注释）：嵌套时小框必完整落在大框里、交叠时两者
/// 只有一块公共区，无论哪种，「包含该点 + 面积最小」都唯一。反过来取「最后画的」
/// 会毁掉救小图的机会 —— 大图盖住小图，那一角就永远点不到。
/// 面积相同（两张一模一样的叠着）取先扫到的：只要稳定就行。
ImageElement? hitImageAt(
  List<ImageElement> all, {
  required String bookKey,
  required int page,
  required Offset paperPoint,
}) {
  // 输入非法 ⟹ 什么都不命中（不是崩，也不是随手给「全表第一张」）。
  if (!paperPoint.dx.isFinite || !paperPoint.dy.isFinite) return null;
  if (bookKey.isEmpty) return null;
  ImageElement? best;
  double bestArea = double.infinity;
  for (final ImageElement e in all) {
    if (e.bookKey != bookKey || e.page != page) continue;
    final Rect r = e.rect;
    if (!r.isFinite || r.width <= 0 || r.height <= 0) continue; // 坏数据跳过
    if (!r.contains(paperPoint)) continue;
    final double area = r.width * r.height;
    if (area < bestArea) {
      bestArea = area;
      best = e;
    }
  }
  return best;
}

/// 把 [r] 按 [delta] 平移，结果**夹在页内**（用户裁定：图不许出页，与蓝框同一
/// 规矩）。尺寸一律不变，所以越界只能贴边，不许把图压扁。
///
/// 输入非法（delta 含 NaN/无穷、页尺寸 <= 0 或不有限、r 不有限）返回 [r] 原值，
/// 理由见文件头「宁稳不炸」。
Rect translateRect(Rect r, Offset delta, Size pageSize) {
  if (!_rectUsable(r) || !_offsetUsable(delta) || !_sizeUsable(pageSize)) {
    return r;
  }
  final double w = r.width;
  final double h = r.height;
  // 图比页还大时 left/top 落到 0（贴左上）：尺寸不许变，那就没法整张塞进页里，
  // 「越界贴边」在这种情况下唯一说得通的解就是贴起点。
  final double maxLeft = _maxStart(pageSize.width, w);
  final double maxTop = _maxStart(pageSize.height, h);
  final double left = (r.left + delta.dx).clamp(0.0, maxLeft).toDouble();
  final double top = (r.top + delta.dy).clamp(0.0, maxTop).toDouble();
  return Rect.fromLTWH(left, top, w, h);
}

/// 拖抓手改尺寸。[grip] 编号见文件头那张表：0..3 角（对角固定、越过对角换位、
/// 不塌线），4..7 边（只动那一条边）。[p] 与 [origin] 同在纸张坐标系（pt）。
///
/// 三步，顺序不能换：
///   1. 先把指针夹进页内（不夹指针而夹结果，角会「粘」在页边上跟着手指抖）；
///   2. 再按 grip 算新框，同时保证宽高各自 >= [kImageResizeMinSide]（塌成一条线
///      的框既画不出也选不中，那是「误删」而不是「缩到最小」）；
///   3. 最后整框夹回页内（第 2 步只在 origin 合法时保合法，越界 origin 得靠收尾）。
/// 输入非法（grip 不在 0..7、p / 页尺寸 / origin 含 NaN 或零尺寸）返回 [origin]。
Rect resizeRect(Rect origin, int grip, Offset p, Size pageSize) {
  if (grip < 0 || grip > 7) return origin;
  if (!_rectUsable(origin) || !_offsetUsable(p) || !_sizeUsable(pageSize)) {
    return origin;
  }
  final double W = pageSize.width;
  final double H = pageSize.height;
  final Offset q = Offset(
      p.dx.clamp(0.0, W).toDouble(), p.dy.clamp(0.0, H).toDouble());
  final Rect raw =
      grip >= 4 ? _edgeRect(origin, grip, q) : _cornerRect(origin, grip, q);
  return _fitToPage(raw, pageSize);
}

// ── 内部：grip 的具体算术 ──────────────────────────────────────────────────

/// 拖**边**：只动那一条边，另外三条取原值。与 paged_capture_layer.dart:524
/// 的 _edgeRect 逐字同构（含 min/max 的方向与 6pt 下限）。
Rect _edgeRect(Rect r, int grip, Offset p) {
  switch (grip) {
    case 4: // 上边：top 不许越过 bottom - 6
      return Rect.fromLTRB(
          r.left,
          p.dy.clamp(0.0, r.bottom - kImageResizeMinSide).toDouble(),
          r.right,
          r.bottom);
    case 5: // 右边：right 不许退到 left + 6 以内
      return Rect.fromLTRB(r.left, r.top,
          math.max(p.dx, r.left + kImageResizeMinSide), r.bottom);
    case 6: // 下边
      return Rect.fromLTRB(r.left, r.top, r.right,
          math.max(p.dy, r.top + kImageResizeMinSide));
    default: // 7 = 左边：left 不许越过 right - 6
      return Rect.fromLTRB(
          p.dx.clamp(0.0, r.right - kImageResizeMinSide).toDouble(),
          r.top,
          r.right,
          r.bottom);
  }
}

/// 拖**角**：对角固定；指针越过对角 ⟹ 被拖的角自然换位（不塌线）。
/// grip 编号与 paged_capture_layer.dart:554 的 _oppositeCorner、:562 的
/// _cornerFromAnchor 同一张表：0=左上 1=右上 2=左下 3=右下。
Rect _cornerRect(Rect r, int grip, Offset p) {
  final Offset fix = _oppositeCorner(r, grip);
  // Rect.fromPoints 自己归一化，所以「换位」在这里天然成立：拖过对角之后左上与
  // 右下自动对调，框始终有正宽高，不会塌成一条线。
  final Rect raw = Rect.fromPoints(fix, p);
  // 换位后真正在动的是哪个角（判据同 _cornerFromAnchor）：不足 6pt 时要朝**离开
  // 固定角**的方向补，补反了会变成「往手指那边长」，手感是错的。
  final bool draggedRight = p.dx >= fix.dx;
  final bool draggedBottom = p.dy >= fix.dy;
  return _clampMinSide(raw, draggedRight, draggedBottom);
}

/// 固定角定了 ⟹ 宽高不足 6pt 时从那条**动边**补够。
Rect _clampMinSide(Rect r, bool draggedRight, bool draggedBottom) {
  double left = r.left, top = r.top, right = r.right, bottom = r.bottom;
  if (right - left < kImageResizeMinSide) {
    if (draggedRight) {
      right = left + kImageResizeMinSide;
    } else {
      left = right - kImageResizeMinSide;
    }
  }
  if (bottom - top < kImageResizeMinSide) {
    if (draggedBottom) {
      bottom = top + kImageResizeMinSide;
    } else {
      top = bottom - kImageResizeMinSide;
    }
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

/// 对角（拖角时钉住不动的那个）。
Offset _oppositeCorner(Rect r, int grip) => grip == 0
    ? r.bottomRight
    : grip == 1
        ? r.bottomLeft
        : grip == 2
            ? r.topRight
            : r.topLeft;

/// 整框挪回页内：**先平移贴边，平移救不了的（比页还大）才裁边**。
/// 顺序如此是因为正常输入下 resizeRect 的结果本来就在页内，这里只兜「origin
/// 本来就出页」这种不该发生的情况，不许顺手改用户刚拖出来的尺寸。
Rect _fitToPage(Rect r, Size pageSize) {
  final double W = pageSize.width;
  final double H = pageSize.height;
  double w = r.width;
  double h = r.height;
  double left = r.left;
  double top = r.top;
  if (w > W) {
    left = 0.0;
    w = W;
  } else {
    left = left.clamp(0.0, W - w).toDouble();
  }
  if (h > H) {
    top = 0.0;
    h = H;
  } else {
    top = top.clamp(0.0, H - h).toDouble();
  }
  return Rect.fromLTWH(left, top, w, h);
}

/// 平移时 left（或 top）能取的最大值：页边长减图边长，负数一律当 0。
double _maxStart(double pageSide, double rectSide) =>
    (pageSide - rectSide) < 0 ? 0.0 : pageSide - rectSide;

bool _offsetUsable(Offset o) => o.dx.isFinite && o.dy.isFinite;

bool _sizeUsable(Size s) =>
    s.width.isFinite &&
    s.height.isFinite &&
    s.width > 0 &&
    s.height > 0;

/// rect 可用 = 四边有限 **且**宽高 > 0（Rect.fromLTWH 允许负宽高，那会算出
/// 「负面积」的框，命中判据与最小尺寸判据双双跑偏，所以按坏数据处理）。
bool _rectUsable(Rect r) => r.isFinite && r.width > 0 && r.height > 0;

// ── 剪贴板粘贴导入（D2 的可测半边）───────────────────────────────────────

/// 一次 Ctrl+V 的结果：[inserted] 成功入表；否则 [miss] 说明卡在哪一步。
class ImagePasteOutcome {
  const ImagePasteOutcome._(this.inserted, this.miss);

  const ImagePasteOutcome.ok() : this._(true, null);
  const ImagePasteOutcome.failed(String why) : this._(false, why);

  final bool inserted;
  final String? miss;

  @override
  String toString() => inserted ? 'ImagePasteOutcome(ok)' : 'ImagePasteOutcome($miss)';
}

/// Ctrl+V 该不该被宿主拿去做「粘贴插图」？四把锁缺一条都不许动（纯函数，
/// 好让「AGENTS §8 让位」这条硬规则被测住而不是靠读代码相信）。
///
/// · [toolIsImageBox]：没选插图工具时 Ctrl+V 不属于我们，别抢别人的键位；
/// · [focusInsideEditableText]：**硬规则** —— 焦点在可编辑控件里时 Ctrl+V 是
///   控件自己的粘贴（打字/输入法的内容），宿主一步都不许动（AGENTS §8）。
/// Ctrl+V 能不能归我们：**只管组合键与焦点**。
///
/// 早先还要求「先选中插入图片工具」，结果是用户直接按 Ctrl+V 什么都没发生、
/// 日志里连一条 IMG-PASTE 都没有（2026-11-06 实证）—— 剪贴板里有没有图本来
/// 就要真读一次才知道，不该拿工具状态当门票。真没有图时下游只打一行 miss。
bool imagePasteKeyFor({
  required bool ctrlPressed,
  required bool keyIsV,
  required bool focusInsideEditableText,
}) =>
    ctrlPressed && keyIsV && !focusInsideEditableText;

/// 从剪贴板取图并交给 [insertBytes]（宿主传的是「与 _insertImageAt 同一条落盘
/// /入表/撤销的路」）。整条编排**不抛**：任何一步失败都收成 miss。
///
/// 三个回调都是注入点，所以这条测试不需要真剪贴板、也不需要起 widget：
///   · [ready]：存档是否就绪（宿主 = _dataKey != null）；先问再动剪贴板，
///     读不到头的情况下连 PowerShell 都不必起（省一次进程，也不给用户假希望）；
///   · [bytesFromClipboard]：宿主里是真的 PowerShell + 临时文件，返回 PNG/JPEG
///     字节或 null（没图 / 读失败）；
///   · [insertBytes]：拿到合法字节后的入库动作，[ext] 按**魔数**判（不看后缀、
///     不看剪贴板格式名：解码端认的是字节，而 Windows 剪贴板里的位图存成什么
///     后缀根本不由我们定）。
Future<ImagePasteOutcome> importClipboardImage({
  required bool Function() ready,
  required Future<Uint8List?> Function() bytesFromClipboard,
  required Future<void> Function(Uint8List bytes, String ext) insertBytes,
}) async {
  try {
    // 三步各自兜异常：miss 要分得清是「剪贴板读坏了」还是「图入不了库」，
    // 这两种情况用户能做的事完全不同（前者等一下再试 / 后者换一张图）。
    final Uint8List? bytes;
    try {
      if (!ready()) return const ImagePasteOutcome.failed('not-ready');
      bytes = await bytesFromClipboard();
    } catch (e) {
      return ImagePasteOutcome.failed('read-failed: $e');
    }
    if (bytes == null) return const ImagePasteOutcome.failed('no-image');
    if (bytes.isEmpty) return const ImagePasteOutcome.failed('empty');
    final String? ext = imageMagicExt(bytes);
    if (ext == null) return const ImagePasteOutcome.failed('not-decodable');
    try {
      await insertBytes(bytes, ext);
    } catch (e) {
      return ImagePasteOutcome.failed('insert-failed: $e');
    }
    return const ImagePasteOutcome.ok();
  } catch (e) {
    // 最后一道：编排自己出意外也不许抛出去。一次 Ctrl+V 按下去崩掉整个阅读器
    // 是最难看的失败（AGENTS §6 同源的道理）。
    return ImagePasteOutcome.failed('failed: $e');
  }
}

/// 字节 → 该用的后缀（png / jpg），认不出来返回 null。
///
/// 只看头部魔数，不解码整张：与 [_insertedImagePixelSize] 那边「认字节不认后缀」
/// 同一条口径。
///
/// 认哪些格式？**引擎能解的都认**：绘图层走 ui.instantiateImageCodec，
/// PNG/JPEG/GIF/BMP/WEBP 它都吃（GIF 取第一帧）。早先这里只认 PNG/JPEG，
/// 于是「剪贴板里明明是张 GIF」被我们自己判成未知格式 —— 文件选择器那条
/// 也顺手只放了 png/jpg，两处一起把 GIF 挡在门外（用户 2026-11-06 问起）。
String? imageMagicExt(Uint8List b) {
  // 认头 4 个字节就够：'\x89PNG' 这四连在其他格式里不会出现；真是不是完整 PNG
  // 由解码端（_insertedImagePixelSize）判，这里只管「该给它挂哪个后缀」。
  if (b.length >= 4 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47) {
    return 'png';
  }
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return 'jpg';
  }
  // GIF87a / GIF89a
  if (b.length >= 4 &&
      b[0] == 0x47 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x38) {
    return 'gif';
  }
  // BMP：头两字节 'BM' 太弱，再要求一个像样的长度（位图起码几十字节）。
  if (b.length >= 18 && b[0] == 0x42 && b[1] == 0x4D) {
    return 'bmp';
  }
  // RIFF....WEBP
  if (b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50) {
    return 'webp';
  }
  return null;
}