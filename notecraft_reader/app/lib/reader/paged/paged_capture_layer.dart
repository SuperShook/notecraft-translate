// 页内空白的「矩形截图」层（用户裁定 2026-11-04；样式按用户图1 = 就地浮卡）。
//
// · **touch 一类** —— 完全不参与，手指拖页内空白照常滚动（安卓/平板安全）；
// · **mouse + stylus 一类** —— 页内空白按下拖拽 = 拉矩形（四个方向都行），抬手
//   就地浮卡：缩略图 + 加入笔记栏 / 复制此图片 / 本地 OCR。不是对话框。
//
// 三条硬规矩（每条对应一次实测事故）：
// 1. 设备过滤在**注册处**（supportedDevices），不在回调里判断；
// 2. 覆盖层会吃掉 pdfrx 的滚轮 ⟹ 在**本层内部**包 Listener 转发 onSignal；
// 3. 挂载时 Positioned.fill 的直接父级必须仍是 Stack（再套一层 = 整页变灰）。
//
// 判据纪律：空白 = 「在纸内」且「离所有文字行都远」。纸外（页缝/留白）归滚动；
// 字上归拖选。EPUB 侧的「离文字行多远」与选择层共用 pagedNearTextLine 同一条
// （AGENTS §3：同一语义只写一处判据）。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../app/log.dart';
import '../capture_box.dart';
import 'middle_pan.dart';
import 'paged_stage_pointer_owner.dart';

/// 停留计时的**纯推进**（用户裁定 2026-11-05）：30ms 一格，每格增量
/// = 30 / dwellMs，封顶 1.0；dwellMs <= 0 = 关闭，永不推进。
/// 笔记栏嵌套圈与蓝框自动成图圈**共用**这一份 —— 步长不许再各写各的
/// （旧版硬编码 0.05 = 只有 600ms 一档能走满，就是没抽这层的原因）。
double dwellProgressAfterTick(double progress, int dwellMs) {
  if (dwellMs <= 0) return progress;
  return (progress + 30.0 / dwellMs).clamp(0.0, 1.0);
}

/// 一次「点中留痕矩形」的结果：显示像素矩形 + 该笔画本体（宿主回传，
/// 选中态据此**替换**旧笔画/旧笔记，而不是再留一条新的）。stroke 用
/// Object 承载（本层不认识 Stroke 类型）。
class CapturedRect {
  const CapturedRect(this.rect, {this.stroke});
  final Rect rect;
  final Object? stroke;
}

/// 选中态来源的**图片标记**（用户裁定 2026-11-07：插图与高亮/框同范畴，
/// 选中逻辑也走这同一套蓝框抓手）。本层不认识 ImageElement，token 对它是
/// 不透明对象；宿主用 `token is ImageElement` 分派移动/缩放/字节读取。
class ImageRectSource {
  const ImageRectSource(this.token);
  final Object token;
}

/// 截图动作由宿主提供（本层不认识 pdfium，也不认识笔记树）。
class CaptureActions {
  const CaptureActions({
    required this.crop,
    required this.addNote,
    required this.copyImage,
    required this.ocr,
    this.leaveRect,
    this.pickRect,
    this.pickImage,
    this.pickAnyAt,
    this.lockedAt,
    this.locked = false,
    this.onImageSelect,
    this.onNoteSelect,
    this.pinAt,
    this.pinTop,
    this.popTop,
    this.deleteImage,
    this.deleteBox,
    this.isFrozenBox,
    this.codeCopyAt,
    this.deleteNote,
    this.openImage,
    this.imageBytes,
    this.imageMovePreview,
    this.imageResizePreview,
    this.rectPreview,
    this.updateBoxRect,
    this.commitImageMove,
    this.commitImageResize,
    this.onBoxShown,
  });

  /// 矩形（本层局部坐标）→ PNG 字节；null = 这一页还没好（静默不弹卡）。
  final Future<Uint8List?> Function(Rect local) crop;
  /// addNote/ocr 的第二参 = 被调整的旧笔画（选中态松手再执行 = **替换**：
  /// 更新原笔记图片 + 原笔画几何，不再新增一条）；新截图时是 null。
  final void Function(Uint8List png, Object? replaced) addNote;
  final void Function(Uint8List png, Object? replaced) copyImage;
  final void Function(Uint8List png, Object? replaced) ocr;

  /// 按下点（本层显示像素）落在哪条**留痕 rect 笔画**里（整框命中，重叠取
  /// 最后画的）。命中返回显示像素矩形（宿主换算），否则 null。选中判定在
  /// **抬起**做（位移 <6px = 点击）：按下立刻选中会毁掉框内拖新截图与滚动。
  final CapturedRect? Function(Offset local, Object? owned)? pickRect;

  /// 插图命中（与 pickRect 同形状；owned 传当前选中源，命中自己返回 null）。
  final CapturedRect? Function(Offset local, Object? owned)? pickImage;

  /// 删除选中的插图（一步撤销在宿主端）。
  final void Function(Object source)? deleteImage;

  /// **唯一的「这一点上是哪张图」判据**（宿主给，层内局部坐标）。
  ///
  /// 以前这件事有三个答案：宿主 _imageCandidatesAt（含书内图）、层内 gateUp 的
  /// hit（只认笔记图）、anyImageAt（只认笔记图）。三者不一致时「有没有图」与
  /// 「命中了谁」互相打架 ⟹ 锁定退不掉、选中态被抢（用户 2026-11-10）。
  final CapturedRect? Function(Offset local)? pickAnyAt;

  /// **锁定那张**（宿主唯一判据的锁定项）。层内任何一次重新挑选都先问它：
  /// 按住、抬手、选中、双击 —— 锁定期间不许被别的图抢走（用户 2026-11-10）。
  final CapturedRect? Function(Offset local)? lockedAt;

  /// 锁定中 = 锁定那张独占它范围内的点击：层的**所有**重新挑选都只问
  /// [lockedAt]，下面的图一律不接（用户 2026-11-10 一句话定的规矩）。
  final bool locked;

  /// 选中了一张**插入图**：宿主把它的显示顺序提到表尾（最后画 = 最上层）。
  /// 选中这件事只在这个回调里报一次，命中判定里不报 —— 否则拖拽时会反复重排。
  final void Function(Object token, Rect local)? onImageSelect;

  /// 选中的是**一条笔记图**（截图/框选）：宿主据此把笔记栏那一行也置为选中。
  /// 图片笔记以前不联动（用户 2026-11-11：文字会联动、图片没反应）。
  final void Function(String noteId, Rect local)? onNoteSelect;

  /// **按下是否落在 pin 徽标上**（本层局部坐标）。true = 这一下归 pin，别选别拖。
  /// 走这里而不是铺 Widget：页面栈里的 Widget 会被上面的层吃掉（用户实测）。
  final bool Function(Offset local)? pinAt;

  /// **置顶**（卡片里那颗针）：参数是当前选中的源（ImageRectSource / CaptureBoxRef）。
  ///
  /// 用户 2026-11-11：这两个动作的入口是**选中卡片**（OCR 那颗后面），不是候选菜单。
  final void Function(Object? source)? pinTop;

  /// **弹出置顶**：同上，参数是当前选中的源。
  final void Function(Object? source)? popTop;

  /// 删除选中的截图框（= 删掉那条截图笔记；一步撤销由宿主记）。
  final void Function(Object source)? deleteBox;

  /// 这一框是不是**书内图**（书里排版的那张图，只显示、不许动）。
  ///
  /// 用户 2026-11-25：「直接弄成书内图的选中态手柄和拖动都是禁用的不就好了」。
  ///
  /// 为什么不看 `CaptureBoxRef.movable`：那个字段有两条建框路径，实测有一条
  /// 给的是 `true`（日志 `DEL-SEL movable=true`），靠它挡不住。这里问宿主
  /// 笔记 body 的**唯一判据**（`isNativeImageBody`）。
  final bool Function(CaptureBoxRef box)? isFrozenBox;


  /// 删除一条**书内图笔记**（笔记栏那条 + 缩略图缓存）。
  ///
  /// 用户 2026-11-25：「给我在图片选中的浮窗按钮的最右边加一个删除此图片笔记的
  /// 功能（笔记栏和这个图片文件都删除）」。
  final void Function(String noteId)? deleteNote;

  /// **代码块右上角复制按钮**：这一点命中就返回那段代码的原文，否则 null。
  ///
  /// 用户 2026-11-27：「代码块复制啥时候加上来？」—— 按钮是自绘的
  ///（`epub_layout` 在代码块背景右上角画两个错位小方框），命中几何由宿主按
  /// `TextItem` 复算。与 `pinAt` 同一条纪律：**按下这一下就判**，不让指针
  /// 继续走到选字/拖动。
  /// 代码块右上角复制按钮：命中并**已经处理完**返回 true。
  ///
  /// 为什么不是「返回要复制的文本」：代码块要写**富文本**（HTML Format），
  /// 那件事只有宿主能做（它知道 CSS 与 toast）。返回文本反而会让本层再用
  /// `Clipboard.setData` 覆盖一遍纯文本 —— 实测就是提示「0 字符」且富文本被冲掉。
  final bool Function(Offset local)? codeCopyAt;

  /// 连点两下选中的插图 = 开看图窗（涂鸦/复制那条同款窗）。
  final void Function(Object source)? openImage;

  /// 选中图片时的卡图字节（原图，不重截页面）；null = 回退 crop。
  final Uint8List? Function(Object token)? imageBytes;

  /// 缩放**过程中**每帧回调（局部矩形）：宿主换算成纸坐标递给墨层，
  /// 图就跟着手走。没有这条时只有蓝框在动、图停在原处（用户：'不是实时的'）。
  final void Function(Object token, Rect local)? imageResizePreview;

  /// 拖拽中的**留痕框**（ShapeStroke）实时几何：(笔画, 新矩形) —— 第二个参数
  /// 为 null = 清掉预览。蓝框是这一层画的、纸上的框是绘图层画的：不递过去，
  /// 拖的时候框就「一只手在动、另一只手钉在原地」，松手才跳到新位置。
  final void Function(Object? stroke, Rect? box)? rectPreview;

  /// 松手即刻把**框的新几何写回笔记**（局部矩形）：宿主同步 setState，纸上的
  /// 框下一帧就在新位置。顺序上必须在撤预览之前 —— 先撤预览再写笔记，中间
  /// 那一帧画的是笔记里旧的 rect，就是用户 2026-11-07 报的『松手闪一个错误尺寸』。
  final void Function(Object src, Rect local)? updateBoxRect;

  /// 拖动预览：按下点/当前点（本层局部坐标）→ 新矩形；null = 不动。
  final Rect? Function(Object token, Offset originLocal, Offset nowLocal)?
      imageMovePreview;

  /// 松手提交（局部矩形）；宿主换算纸坐标、记一步撤销。
  /// 提交一次图片移动（token, **拖动起点**, 松手位置）。
  ///
  /// 为什么必须带起点：to 是「e.rect + delta」算出来的，而 e 是按下时
  /// 从表里取的当前元素 ⇩ 宿主拿表里那个 rect 一判就是「没动」直接 return
  /// （日志实证：只有 move-commit、没有 [img] MOVE）。起点只有这一层知道。
  final void Function(Object token, Rect from, Rect local)? commitImageMove;
  final void Function(Object token, Rect local)? commitImageResize;

  /// 截图动作落地后，在纸上留一个矩形框（宿主 commit 一条 rect 笔画）。
  /// 用户裁定 2026-11-04：蓝框不是画完就消失的临时物 —— 它**就是**矩形工具
  /// 画的那种框，操作过后要留痕。
  /// src = 当前蓝框的来源笔画（选中留痕框调整时非 null）：宿主据此**替换**
  /// 旧笔画而不是新增一条。返回本次落下的笔画（供笔记↔笔画配对），或 null。
  final Object? Function(Rect local, Object? src)? leaveRect;

  /// 惰性蓝框**出现的那一刻**通知宿主（用户裁定 2026-11-04：蓝框与文本选中
  /// 同时只能存在一个）。宿主据此清掉文本选区 / 摘录累积。
  final void Function()? onBoxShown;
}

/// 按住门槛（用户裁定 2026-11-05 二次修正）：**按住不动 = 起框，直接拖 = 选字**。
///
/// 病因：空白处一拉就起框，落点在行间/页边距时文本选中根本起不来。于是把「进入
/// 蓝框模式」的入口改成一个计时门槛：截图层在空白按下时起表，走满才置 [armed]；
/// 没走满就拖动，整串手势让给选择层。截图层与选择层看**同一份**状态，各存一份
/// 必然出现「这边上膛了那边还在抢」。
class PagedHoldGate {
  /// 是否已进入蓝框模式（按住走满 holdMs）。
  bool armed = false;

  /// 按下点（页/纸局部坐标）：计时圈画在这里，判让位的位移也从这里量。
  Offset origin = Offset.zero;

  /// 按下的**屏幕坐标**：圈的最终位置以它为准（页层可能是回收/重复的那一份，
  /// 只靠 owner 会把圈画到别的页的坐标系里 —— 用户 2026-11-10）。
  Offset? originGlobal;

  /// 谁在看这一轮按住（每页一个截图层，只有一个能画圈）。
  /// 以前圈的条件只看 progress，于是 N 个页面同时画 N 个圈（用户 2026-11-10）。
  Object? owner;

  /// 0..1 进度，驱动计时圈（浮层旁听它，值变了才重画）。
  final ValueNotifier<double> progress = ValueNotifier<double>(0);

  /// 这个按下已经被选择层赢走（从最近一行起选了）：截图层那一侧的按住表必须
  /// 停表收摊，圈不许再长（用户裁定 2026-11-05 三次修正）。
  bool taken = false;

  void reset() {
    armed = false;
    originGlobal = null;
    if (progress.value != 0) progress.value = 0;
  }

  /// 选择层宣告「这个按下归我」：立刻清进度（圈消失），截图层下一次 tick 收表。
  void takenByOther() {
    taken = true;
    reset();
  }
}

class PagedCaptureLayer extends StatefulWidget {
  const PagedCaptureLayer({
    super.key,
    required this.blankAt,
    required this.actions,
    this.blankIn,
    this.direct = false,
    this.onSignal,
    this.paperScale = 1,
    this.pageTag = -999,
    this.enabled = true,
    this.tapKey,
    this.cardPanel = const Color(0xFFFFFFFF),
    this.cardLine = const Color(0xFFDDDDDD),
    this.cardInk = const Color(0xFF222222),
    this.borderColor = const Color(0xFF8DA3BE),
    this.fillColor = const Color(0x148DA3BE),
    this.holdMs = 0,
    this.holdRingColor = const Color(0xFF2F6FEB),
    this.holdGate,
    this.lockedNoteId,
    this.onSelectStart,
    this.onSelectUpdate,
    this.onSelectEnd,
    this.selectBlocked,
    this.holdBlockedAt,
    this.snapSelectAt,
    this.debugSlot,
    this.stagePointerOwner,
    this.stagePaperId,
    this.stageColumn = 0,
});

  /// 诊断用：这一层属于哪个 slot（pane,row,col）。
  ///
  /// 用户 2026-11-27：「现在选中文本有的时候鼠标要动很大距离才能选中几行」——
  /// 日志 GATE-DOWN 的 probe 一次列出多个 layer，却看不出哪个属于哪一页，
  /// 于是无法判断是谁在抢事件。加上这个标识后那一行就能直接读出归属。
  final String? debugSlot;

  /// 所属独立 PagedScrollStage 的唯一 pointer owner。
  final PagedStagePointerOwner? stagePointerOwner;

  /// 当前纸在 owner 中的稳定身份。
  final String? stagePaperId;

  final int stageColumn;

  /// 按下点是不是页内空白（宿主判据：字表/行表说了算）。
  final bool Function(Offset localDown)? blankAt;

  /// 纸的本层局部矩形。**只有纸内才谈截图**：纸外（页缝/舞台留白）连命中
  /// 都不算，拖拽原样归滚动 —— 上一版「忽拦忽不拦」的另一半根因就是没有
  /// 这道门，纸外按下也去问字表，答案随加载时机漂移。
  final Rect? blankIn;

  /// 矩形工具激活 = 直接截图模式：页内**任意点**起框（不再要求空白），
  /// 抬手**不弹浮窗**，直接走「加入笔记栏」并留矩形框（用户裁定）。
  /// 这是显式工作模式，手指也按截图处理（默认阅读态手指仍一律滚动）。
  final bool direct;

  final CaptureActions actions;

  final void Function(PointerSignalEvent event)? onSignal;

  /// 纸张点 → 本层局部像素的倍率（宿主传 kToPaper）。恢复选中态用。
  final double paperScale;

  /// 这一层挂在哪一页（页号）。恢复选中态按它找层。
  final int pageTag;
  final bool enabled;

  /// 本格标识（静态表键：tapHandlers / rectAtHandlers 用它注册/摘除）。
  final String? tapKey;

  /// slot → 活跃截图层的「外部单击」转发器（**全局坐标**入，返回是否消费）。
  /// 字上按下时本层不在命中路径（claims=false），Listener 的 _onUp 收不到
  /// 那一指 —— 「点击选中留痕矩形」在字上的那一半必须由下层（pdfrx
  /// onGeneralTap / EPUB 选择层）经 dispatchTap 喂回来。注册=enabled build，
  /// 摘除=dispose。
  static final Map<String, bool Function(Offset global)> tapHandlers =
      <String, bool Function(Offset global)>{};

  /// slot → 「全局点是否压在留痕矩形上」纯查询（不改任何状态）。光标样式
  /// 由**本来就拥有光标注解的那一层**问它（vendor 补丁③ 的工字形区域、EPUB
  /// 选择层的 _overTextAt）——样式与行为解耦：独立覆盖控件进命中路径会
  /// **切断**下层手势（Stack 兄弟排他），绝不能用盾层做光标；问一句换个样式，
  /// 手势路径原封不动。
  /// 抓手/把手/选中图在这一点的**归属**查询（全局坐标）。
  ///
  /// 为什么需要它：选字层的 `_claims` 在命中链里更深、先于本层 Listener 跑，
  /// 它靠 `holdGate.armed` 判空白拖选 —— 而 armed 由本层在 _onDown 里置，
  /// **已经晚了**。于是拖把手的同时会起一段文本选中（日志实证：
  /// DOWN inHandle=true → 170ms 后 [sel] START blank=true）。这里给选字层一个
  /// 纯几何的同步判据，两边都不必猜时序。
  static final Map<String, bool Function(Offset global)> gripHandlers =
      <String, bool Function(Offset)>{};

  /// 这一点上有没有「归截图层管的手势区」：把手、已选中框的边框、选中图内部。
  /// 有没有哪一层正选中着**一张图**（插入图 / 截图框）。
  ///
  /// 用途：选字层的多击判定在清框之前先问它——图已经被截图层认领时不许清框
  /// （否则选中态没了，宿主那条链读不到它就又开一次看图窗）。
  ///
  /// 读的是各层已有的 `_pendingSrc`，不新增任何状态字段。
  // 已删 anyPendingImage：判据统一到 anyImageAt（EPUB 与 PDF 同一条）。

  /// 这一点是否命中**插入图**（ImageRectSource）。
  ///
  /// 用途：宿主那几条开窗链（_captureTap / _epubImageTap 等）
  /// 在开窗前先问它，命中就让路 —— 插入图只有本层手里有 token。
  ///
  /// 为什么必须在这里分家（用户 2026-11-10：「当插入图片、框选图片、
  /// 原书图片任意部分重叠，点击这部分，都会弹窗」）：
  /// 重叠区里两条链各命中一个候选，各开一次窗 ⇩ 两层弹窗叠着，
  /// 看起来就是「弹窗闪一下又退出」。
  static bool anyInsertedImageAt(Offset global) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      final RenderBox? b = s.context.findRenderObject() as RenderBox?;
      if (b == null || !b.hasSize) continue;
      final Offset local = b.globalToLocal(global);
      final CapturedRect? r = s.widget.actions.pickImage?.call(local, null);
      if (r != null && r.rect.contains(local)) return true;
    }
    return false;
  }

  /// 这一点是否压在**任意一张图**上（不要求已选中）。
  ///
  /// 与 [anyGripAt] 的分工：那个要求「已选中」（给光标/抓手用）；
  /// 这个回答「按下就被图片层接住吗」—— PDF 的选字要按它让路，
  /// 否则双击图片的第一下会把底下的正文选中（用户 2026-11-10）。
  static bool anyImageAt(Offset global) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      final RenderBox? b = s.context.findRenderObject() as RenderBox?;
      if (b == null || !b.hasSize) continue;
      final Offset local = b.globalToLocal(global);
      // 只问宿主那一个判据（笔记图 + 书内图都在里面），不在这里另立一套。
      if (s.widget.actions.pickAnyAt?.call(local) != null) return true;
    }
    return false;
  }

  static bool anyGripAt(Offset global) {
    for (final bool Function(Offset) h in gripHandlers.values.toList()) {
      if (h(global)) return true;
    }
    return false;
  }

  /// 全局点命中的**那一层**（把手/边框/选中图内部）。
  ///
  /// 用途：把手恒定画在框下方，框贴纸底时它落在纸外 —— 纸外没有 RenderBox
  /// 接 PointerDown，事件进不了本层。宿主的看门 Listener 是祖先，一定收得到，
  /// 由它问一句「这一点归哪一层」，命中就把后续 move/up 转发过去。
  ///
  /// 复用已有的 [_live] 与 [_gripClaimLocal]，**不新增任何状态**。
  static Object? gripOwnerAt(Offset global) {
    for (final _PagedCaptureLayerState s in _live.toList(growable: false)) {
      final RenderBox? b = s.context.findRenderObject() as RenderBox?;
      if (b == null || !b.hasSize) continue;
      if (s._gripClaimLocal(b.globalToLocal(global))) return s;
    }
    return null;
  }

  /// 把全局坐标的按下/移动/抬手转给 [gripOwnerAt] 找到的那一层。
  ///
  /// 只做「坐标换算 + 调既有方法」，不引入新的手势通道：层内
  /// [_onDownGlobal] / [_onMoveGlobal] / [_onUpGlobal] 与它自己的
  /// Listener 路径共用同一份状态机。
  static void forwardDown(Object owner, Offset global) {
    if (owner is! _PagedCaptureLayerState) return;
    final RenderBox? b = owner.context.findRenderObject() as RenderBox?;
    if (b == null || !b.hasSize) return;
    owner._onDownGlobal(b.globalToLocal(global));
  }

  static void forwardMove(Object owner, Offset global) {
    if (owner is! _PagedCaptureLayerState || !owner.mounted) return;
    final RenderBox? b = owner.context.findRenderObject() as RenderBox?;
    if (b == null || !b.hasSize) return;
    owner._onMoveGlobal(b.globalToLocal(global));
  }

  static void forwardUp(Object owner) {
    if (owner is! _PagedCaptureLayerState || !owner.mounted) return;
    owner._onUpGlobal();
  }

  static final Map<String, bool Function(Offset global)> rectAtHandlers =
      <String, bool Function(Offset global)>{};

  /// 宿主看门抬起时的点击入口。[pointer] 带上就按「一次按下只判一次」
  /// 去重（与层内 _onUp 那条路共用同一记账）；不带则退化为旧行为。
  static bool dispatchTap(Offset global, {int? pointer}) {
    // **按几何派发**：只交给「纸包含这一点」的层。
    //
    // 早先按注册顺序问一圈、第一个返回 true 就停 —— PDF 一屏多页、好几层同时
    // 活着，于是一次点击可能被「别的页那层」先消费掉（它判 dismiss 也返回 true），
    // 真正该收这一击的层根本没被问到。EPUB 之所以没暴露，是因为它纸上通常只有
    // 两三层且顺序恰好合适。
    for (final _PagedCaptureLayerState s in _live.toList()) {
      final RenderBox? b = s.context.findRenderObject() as RenderBox?;
      final Rect? r = s.widget.blankIn;
      if (b == null || r == null || !b.hasSize) continue;
      final Offset local = b.globalToLocal(global);
      if (!r.contains(local)) continue;
      if (s.gateUp(local, pointer: pointer)) return true;
    }
    // 不在任何纸内（或纸内那层没消费）：退回旧的注册顺序，保证兼容。
    for (final bool Function(Offset) h in tapHandlers.values.toList()) {
      if (h(global)) return true;
    }
    return false;
  }

  /// 下层「双击选词」触发时调用：把第一次点击刚选中的蓝框**退掉**
  /// （单点=选中、双点=选词的共存：第二下来到之前框已选中，这里补退场）。
  /// 活跃实例（initState 注册 / dispose 摘除）。dropPendings 走它。
  static final List<_PagedCaptureLayerState> _live = <_PagedCaptureLayerState>[];
  /// 任一层有活动蓝框且该全局点落在框内 = true：选择层此刻**什么都不该做**
  /// （不清惰性摘录、不起新拖选）—— 框内语义归拖选/截图本身。
  /// **书内图选中时禁止页面滚动**（用户 2026-11-25：「拖不动了，但是为什么会
  /// 滚动页面？」）。
  ///
  /// 冻结只挡住了本层的拖动分支，但指针继续往下传 ⟹ `Scrollable` 接管 ⟹
  /// 页面跟着滚。这里用一个全局开关让滚动层让路。
  ///
  /// 为什么用静态：滚动层（`PagedScrollStage`）在截图层**外面**，拿不到本层
  /// 状态；而「书内图选中」是全局唯一的（同一时刻只有一个选中框）。
  static final ValueNotifier<bool> frozenSelected =
      ValueNotifier<bool>(false);

  static bool pendingAt(Offset global) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      if (s._pendingContains(global)) return true;
    }
    return false;
  }

  /// **探针**（AGENTS §6）：给出「全局点在各活跃层里怎么判的」一行摘要。
  /// 用户报的「某些位置仍触发滚动」= 这一下没被任何层认领；有这个就能指着
  /// 日志说清是 inPaper=false、blank=false（判成字），还是 enabled=false。
  static String probeAt(Offset global) {
    final List<String> out = <String>[];
    for (final _PagedCaptureLayerState s in _live.toList()) {
      out.add(s._probeLine(global));
    }
    return out.isEmpty ? 'none' : out.join(' | ');
  }

  /// 按下点不在某个蓝框（含角点容差）里 → 那个框收起。
  /// 用户裁定 2026-11-04：蓝框要像文本选中一样，**点或拖别处就消失**。
  /// 无条件清掉所有页的选中态（蓝框 + 浮卡）。用于"改去选文字笔记"这类
  /// 场景：图片选中态必须退场（用户 2026-11-11）。
  static void dismissSelection() {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      if (s._pending != null) s._dropPending();
    }
  }

  static void dismissOutside(Offset global) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      s._dismissIfOutside(global);
    }
  }

  /// 全局点是否落在**任一张纸**里（含角点容差）。
  ///
  /// 用途：把「纸内不许拖动滚动」做成硬规则，而不是指望判据覆盖不漏。
  /// 日志实证（20:54）：有文本选中时 blankAt 被置 null ⟹ 纸内没人认领 ⟹
  /// 拖拽落到 pdfrx 的 InteractiveViewer ⟹ 页面被拖走。
  /// 全局点是否落在某个蓝框的**角点/边框**上（→ 光标应变抓取手形）。
  ///
  /// 为什么由宿主统一改：本层自己的 MouseRegion 必须 opaque:false（否则吞掉
  /// 命中、下层选择层失效），而它只在「本层命中」时参与 —— 压在文字上的那一段
  /// 边框永远问不到。宿主看门是祖先 Listener，hover 一定收得到。
  static bool _lastGrabLogged = false;
  static bool grabAt(Offset global) {
    final bool r = _grabAt(global);
    if (r != _lastGrabLogged) {
      _lastGrabLogged = r;
      Log.instance.info('cap',
          'GRAB v=$r layers=${_live.length} g=${global.dx.toStringAsFixed(0)},${global.dy.toStringAsFixed(0)}');
    }
    return r;
  }

  static bool _grabAt(Offset global) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      final RenderBox? b = s.context.findRenderObject() as RenderBox?;
      final Rect? pend = s._pending;
      if (b == null || pend == null || !b.hasSize) continue;
      final Offset local = b.globalToLocal(global);
      if (s._cornerAt(local) != null) return true;
      if (_PagedCaptureLayerState._borderHit(pend, local)) return true;
    }
    return false;
  }

  /// **恢复蓝框选中态**（用户裁定 2026-11-04：点笔记栏的截图 = 跳转 + 选中）。
  ///
  /// 按「页号 + 纸张矩形」找层：pageTag 相同、矩形中心（×paperScale 后）落在
  /// 该层纸内 ⟹ 就是它。src 传回原笔画 ⟹ 拖角点还能更新原笔记。
  static bool restoreBoxAt(int page, Rect paper, {Object? src}) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      final double k = s.widget.paperScale;
      if (s.widget.pageTag != page || k <= 0) continue;
      final Rect local = Rect.fromLTWH(
          paper.left * k, paper.top * k, paper.width * k, paper.height * k);
      final Rect? inRect = s.widget.blankIn;
      if (inRect != null && !inRect.contains(local.center)) continue;
      s._showCard(local, src: src);
      return true;
    }
    return false;
  }

  /// **浮窗挂起/恢复**（用户裁定 2026-11-04：编辑对话框打开时，截图浮窗
  /// 不许压在编辑框之上）。挂起 = 撤掉 OverlayEntry 但保留选中态与图；
  /// 恢复 = 各层把卡片重新钉回原位。
  static bool _cardsSuspended = false;
  /// 浮窗此刻的屏幕矩形（没有就 null）——候选列表据此**真正避让**，
  /// 不是简单下移（用户 2026-11-11）。
  static Rect? visibleCardRect() {
    for (final _PagedCaptureLayerState s in _live) {
      final Rect? r = s._cardRectGlobal;
      if (s._card != null && r != null) return r;
    }
    return null;
  }

  /// 当前有没有截图浮窗挂在屏幕上（候选列表要据此错开位置）。
  static bool anyCardVisible() {
    for (final _PagedCaptureLayerState s in _live) {
      if (s._card != null) return true;
    }
    return false;
  }

  static void suspendCards() {
    _cardsSuspended = true;
    for (final _PagedCaptureLayerState s in _live.toList()) {
      if (s._card != null) {
        s._card!.remove();
        s._card = null;
      }
    }
  }

  static void resumeCards() {
    _cardsSuspended = false;
    for (final _PagedCaptureLayerState s in _live.toList()) {
      final Rect? p = s._pending;
      if (p != null && s._pendingPng != null) s._showCardFor(p, s._pendingPng);
    }
  }

  static bool insideAnyPaper(Offset global) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      // **已卸载 / 还没布局的层直接跳过**。
      // 日志实证（2026-11-13 02:23）：双书重建时 pdfrx 在 build 里调到这里，
      // 某一层的 RenderBox 已经 detach ⟹ globalToLocal 抛
      // "Null check operator used on a null value" ⟹ 该 PDF 格整块变灰。
      if (!s.mounted) continue;
      final RenderBox? b = s.context.findRenderObject() as RenderBox?;
      final Rect? r = s.widget.blankIn;
      if (b == null || r == null || !b.hasSize || !b.attached) continue;
      try {
        final Offset local = b.globalToLocal(global);
        if (r.inflate(2.0).contains(local)) return true;
      } catch (_) {
        continue;
      }
    }
    return false;
  }

  /// 笔记树整体换了之后（撤销 / 重做 / 删除）：选中的框若那条笔记已经不在了，
  /// 选中态一并收起 —— 否则纸上框没了、蓝框还挂在那儿。
  static void pruneBoxes(bool Function(String noteId) exists) {
    for (final _PagedCaptureLayerState s in _live) {
      if (!s.mounted) continue;
      final Object? src = s._pendingSrc;
      if (src is CaptureBoxRef && src.noteId != null && !exists(src.noteId!)) {
        s._dropPending();
      }
    }
  }

  /// 撤销 / 重做把框的几何写回笔记之后，**正在选中的蓝框**要跟着走（用户
  /// 2026-11-07 第 2 点：框被撤销回去了，蓝框还停在原尺寸）。paper 是纸张点；
  /// 传 null = 那条笔记没了，选中态收掉。
  static void syncBoxRect(String noteId, Rect? paper) {
    for (final _PagedCaptureLayerState s in _live) {
      if (!s.mounted) continue;
      final Object? src = s._pendingSrc;
      if (src is! CaptureBoxRef || src.noteId != noteId) continue;
      if (paper == null) {
        s._dropPending();
        continue;
      }
      final double k = s.widget.paperScale;
      if (k <= 0) continue;
      s.setState(() {
        src.rect = paper;
        s._pending = Rect.fromLTWH(
            paper.left * k, paper.top * k, paper.width * k, paper.height * k);
      });
    }
  }

  /// Delete 键：删掉**当前选中的元素**（插图 / 截图框），认领了返回 true
  /// （用户 2026-11-07 第 3 点：Delete 要删纸上的选中物，不只是笔记栏那条）。
  static bool deleteSelected() {
    for (final _PagedCaptureLayerState s in _live) {
      if (!s.mounted) continue;
      final Object? src = s._pendingSrc;
      if (src == null || s._pending == null) continue;
      Log.instance.info('cap',
          'DEL-SEL src=' + src.runtimeType.toString() +
              ' movable=' +
              (src is CaptureBoxRef ? src.movable.toString() : '-'));
      if (src is ImageRectSource) {
        s.widget.actions.deleteImage?.call(src.token);
      } else if (src is CaptureBoxRef && src.noteId != null) {
        // **书内图不许删**（用户 2026-11-25：「直接弄成书内图的选中态手柄和拖动
        // 都是禁用的不就好了」）。
        //
        // 它是书里排版的那张图，删掉笔记也删不掉图 —— 只会留下孤儿记录。
        // 日志实证：`PEND-DROP ... src=CaptureBoxRef ... deleteSelected` ⟹ 选中态
        // 刚建起来就被 Delete 清掉。
        //
        // **判据问宿主**（`isFrozenBox`），不看 `movable` 字段：那个字段有两条
        // 建框路径，实测有一条给的是 true（`DEL-SEL movable=true`）。
        // **书内图：按 Delete 删的是「这条笔记」**（用户 2026-11-25：「我发现怎么
        // 选中后没法删除这个笔记？」）。
        //
        // 早先这里 `if (frozen) { _dropPending(); return true; }` ⟹ 只清选中态、
        // 不删笔记 ⟹ 用户按 Delete 什么都没发生（日志 `DEL-SEL` 有、`DEL-NOTE` 无）。
        //
        // 现在：书内图走 `deleteNote`（删笔记栏那条 + 缩略图缓存），
        // 其余框仍走 `deleteBox`。
        final bool frozen = s.widget.actions.isFrozenBox?.call(src) ?? false;
        if (frozen) {
          final String? nid = src.noteId;
          if (nid != null) s.widget.actions.deleteNote?.call(nid);
          s._dropPending();
          return true;
        }
        if (!src.movable) {
          s._dropPending();
          return true;
        }
        s.widget.actions.deleteBox?.call(src);
      } else {
        continue; // 老存档的 rect 笔画：本层没有删除通道，交给上层
      }
      s._dropPending();
      return true;
    }
    return false;
  }

  static void dropPendings([String why = '']) {
    for (final _PagedCaptureLayerState s in _live.toList()) {
      // **正在被手拖着的框不许被别处清掉**（用户 2026-11-06：蓝框模式下拖把手，
      // 框当场消失、再呼出还是原尺寸）。文字选择层会在连击/选词时调这里，
      // 宿主也会在切工具/翻页时调 —— 一清就把进行中的拖拽打断成「没动过」。
      if (s._handleMove || s._moveImage || s._manualDrag) {
        Log.instance.info('cap', 'DROP-ALL skip(拖拽中) why=' + why);
        continue;
      }
      if (s._pending != null || s._pendingSrc != null) {
        Log.instance.info('cap',
            'DROP-ALL why=' + why + ' ' +
                StackTrace.current.toString().split('\n').skip(1).take(2).join(' | '));
      }
      s._dropPending();
    }
  }

  static bool anyRectAt(Offset global) {
    for (final bool Function(Offset) h in rectAtHandlers.values.toList()) {
      if (h(global)) return true;
    }
    return false;
  }

  /// 浮卡配色（跟主题；图1 是浅色，深色主题下必须换色）。
  final Color cardPanel;
  final Color cardLine;
  final Color cardInk;
  final Color borderColor;
  final Color fillColor;

  /// 空白「按住不动」多久才进入蓝框模式（毫秒；用户裁定 2026-11-05 二次修正）。
  ///
  /// 语义只有一条：**按住不动 = 起框；直接拖 = 选字**。此前空白处一拉就起框，
  /// 落点在行间/页边距时选字根本起不来。0 = 关闭（按下即可起框，回到旧行为）。
  final int holdMs;

  /// 重叠处被用户锁定的那条笔记图（noteId）。非 null 时这一框的选中态不许被
  /// 清掉或换走（用户 2026-11-10：「锁定后鼠标操作只会被这一层图片劫持住」）。
  final String? lockedNoteId;



  /// 按住计时圈颜色（与笔记栏嵌套圈一致：宿主传主题 accent）。
  final Color holdRingColor;

  /// 按住门槛的共享对象：本层推进它，选择层读它决定让不让位。
  final PagedHoldGate? holdGate;

  /// **没上膛时的拖拽去向**（用户裁定 2026-11-05 三次修正）：蓝框未开就拖 =
  /// 选字，像 EPUB 那样从最近的文本起选。参数是**全局坐标**（本层替宿主做
  /// localToGlobal，宿主只懂 pdfrx 要的全局坐标）。
  ///
  /// 传了这三个回调 = 本层在没上膛时也接管手势（PDF 路）：否则这一串事件
  /// 谁也不认（pdfrx 的页层 pan 不在命中链里 ⟹ 不在竞技场），拖拽等于白发
  /// 生 —— 那正是「PDF 还是没法选中文本」的真身。不传（EPUB）则维持旧语义：
  /// 没上膛就让位给选择层。
  final void Function(Offset globalDown)? onSelectStart;
  final void Function(Offset global)? onSelectUpdate;
  final void Function(Offset global)? onSelectEnd;

  /// 返回 true = 这一次不许进入自由拖选（PDF 拖手柄时宿主置位）。
  final bool Function()? selectBlocked;

  /// 返回 true = 这一点不许起「按住截图」的表（PDF 假手柄上按下时宿主认位）。
  final bool Function(Offset localDown)? holdBlockedAt;

  /// 选字起点吸附（局部坐标进、局部坐标出）：空白/行间按下时，把起点吸到
  /// 最近的字符上（宿主按字表算）。null = 不吸附，原样递出去。
  final Offset Function(Offset local)? snapSelectAt;

  /// 鼠标与触控笔 = 截图类；touch 不在其中（用户裁定的归属）。
  static const Set<PointerDeviceKind> captureDevices = <PointerDeviceKind>{
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };

  @override
  State<PagedCaptureLayer> createState() => _PagedCaptureLayerState();
}

class _PagedCaptureLayerState extends State<PagedCaptureLayer> {
  Offset? _anchor;
  Rect? _live;
  /// 惰性蓝框（用户裁定 2026-11-04）：抬手后**保持**，像文本选中一样，
  /// 直到点框外收起 / 执行动作（转成留痕笔画）/ 开新框。png 缓存着，
  /// 点边框重开浮窗不必再裁一次。
  Rect? _pending;
  Uint8List? _pendingPng;
  OverlayEntry? _card;

  /// 浮窗此刻在屏幕上的矩形（候选列表要用它做避让，不许叠在一起）。
  Rect? _cardRectGlobal;
  /// 正在拖哪个抓手微调（0..3 角、4..7 边；null = 不在微调）。
  int? _resizeCorner;
  /// 按下那一刻命中的抓手：_start 用它，不信识别器给的位置（可能已移动）。
  int? _pendingGrip;
  /// 拖角时**固定不动的那个角**（按下那一刻算定，全程不重算）。
  /// 曾经每帧都从「当前框」反推对角 —— 框一翻面固定点就跟着指针跑，
  /// 用户看到的「两边汇合后不换位、挤成一条线、还能被推出页面」正是它。
  Offset? _resizeAnchor;
  /// 拖角之前的框：拖到退化（两边重合）时还原，绝不留一条线。
  Rect? _resizeOrigin;
  /// 当前蓝框的来源笔画（选中留痕框时 = 它；新截图 = null）。
  Object? _pendingSrcField;

  /// 当前选中的源。
  ///
  /// **setter 统一同步 `frozenSelected`**（用户 2026-11-25：「我发现某些情况下这个
  /// 冻结把手会传染到其他图片窗口」）。
  ///
  /// 早先 `frozenSelected` 只在 `_onDown` 的 frozen 分支置 true、只在 `_dropPending`
  /// 里置 false ⟹ 任何**不走 `_dropPending` 的取消**（`_dismissIfOutside`、换页、
  /// 换书…）都会残留 true ⟹ 所有图都被冻结 ⟹ 传染。
  ///
  /// 现在：`_pendingSrc` 一变就重算，`frozenSelected` 永远等于「当前选中是不是
  /// 书内图」。11 处赋值点不用逐个改。
  Object? get _pendingSrc => _pendingSrcField;
  set _pendingSrc(Object? v) {
    _pendingSrcField = v;
    PagedCaptureLayer.frozenSelected.value = _isFrozenSrc(v);
  }
  /// 选中流程互斥：crop 异步，抬起 + pdfrx tap 双路会重入。
  bool _selectInflight = false;
  /// 悬停在蓝框角点/边框上（光标换抓取手形）。
  bool _grabCursor = false;
  /// 悬停命中的抓手编号（画光标用；null = 不在抓手上）。
  int? _hoverGrip;
  int _hoverCount = 0; // 取证计数

  /// 空白按住的推进表（用户裁定 2026-11-05 二次修正）：30ms 一格，走满 ⟹
  /// 置 [PagedHoldGate.armed] = 进入蓝框模式；未走满就拖动 ⟹ 取消按住，
  /// 这一手势整个归选择层（直接拖 = 选字）。
  Timer? _holdTick;

  /// 按下记录点（Listener 旁听，所有设备都有）：抬起位移 < _tapSlop 算「点击」。
  Offset? _downPos;
  /// 按下指针号（手动拖框通道要用它认事件）。
  int? _downPointer;
  /// 本轮按下是否已经判过「点击留痕框」。
  ///
  /// 为什么要这道闸：同一次抬起有两条路都会走到 gateUp —— 宿主看门
  /// （_captureGate 的 onPointerUp → dispatchTap）与本层自己的 _onUp。日志
  /// 实证一次按下 DECIDE 打 2~3 遍（00:12:31.930/932/933）。以前只靠
  /// _pending/_selectInflight 互斥硬挡，那是巧合不是设计：两条路的先后
  /// 顺序由命中链决定，一旦顺序变了就会双弹卡/双裁图。现在按「一次按下
  /// 只判一次」显式记账，谁先到谁判，后到的直接让路。
  /// 同一次抬手的去重不能用指针号（鼠标 pointer id 恒定），用时间窗。
  /// 判定去重必须**跨层共享**：一屏多页时 dispatchTap 只问到第一个返回 true
  /// 的层，第二层根本没被问到 —— 它自己没有记号，于是同一次抬手被它再判一遍
  /// （实测：第二次派发返回 true、重弹卡/重裁图）。
  /// 判据 = 「30ms 内、同一点」；**不用指针号**
  /// （桌面鼠标 pointer id 恒定，按号去重会把之后每次点击都挡掉）。
  static DateTime? _tapJudgedAt;
  static Offset? _tapJudgedPoint;

  /// 本轮按下的指针号（_onDown 记，_onUp 传给 gateUp）。
  int? _curPointer;
  /// 正在拖**选中的插图**（用户裁定 2026-11-07：插图与框同范畴、选中一致；
  /// 框内按下=整体平移，走 Listener 旁听通道——竞技场靠不住的老账）。
  bool _moveImage = false;

  /// 通用拖拽把手（用户 2026-11-06 第 3 点）：框底边中央的小柄。拖它整体平移。
  /// 与抓角/抓边分工：框小的时候角点会互相抢，把手永远只有一个含义。
  bool _handleMove = false;
  /// 无源框纯平移后的「等手停下再重裁」定时器（见 _showResizeCommit）。
  Timer? _translateCrop;

  /// 拖动结束后的「吞掉下一击」开关（**不是时间窗**：时间窗会把之后的
  /// 正常空白点击一起吃掉，EPUB 选完字点空白就退不出惰性态）。
  /// **真因**：手柄在框外，抬手后宿主看门还会拿同一个点做点击判定，那一点不在
  /// 框内 ⟹ 判 dismiss ⟹ 刚拖完的框当场消失（用户报『拖把手框就没了』）。
  bool _swallowNextGate = false;
  Offset? _handleFrom;
  Rect? _handleStart;
  /// 把手：宽度随框宽自适应（小图保底 44，大图变宽到 120），离框 14pt。
  /// 用户 2026-11-06：『难选中、容易碰到底边』——碰到底边是因为离框只有 3pt，
  /// 与底边抓手的容差（8pt）叠在一起，两个手势抢同一片像素。
  static const double _handleMinW = 44.0;
  static const double _handleMaxW = 120.0;
  static const double _handleH = 14.0;
  static const double _handleGap = 14.0;

  /// 「预览为 null」只记前三次：一次拖动每帧都会走到，不限流就淹掉日志。
  int _moveNullN = 0;
  /// 平移起点（本层局部坐标）与开始时的矩形（提交比较用）。
  Offset? _moveFrom;
  Rect? _moveStartRect;
  /// **手动拖框通道**（用户 2026-11-05：按住上膛后拖，蓝框**随机**呼不出来）。
  ///
  /// 日志实证：HOLD arm ms=300 之后 171ms 出现 HOLD rejected by-other
  /// armed=true progress=1.00 —— 上膛成功了，但同一串移动里 pdfrx 页层的 pan
  /// 先 accept，竞技场判我们输，于是没人拿这些移动画框。谁先 accept 取决于
  /// 竞技场里的条目顺序与用户手速，所以现象随机。
  ///
  /// 解法不再和竞技场抢：上膛那一刻起，本层直接用 Listener 的 move 事件画框
  /// （Listener 旁听所有指针事件，不参与竞技）。识别器若随后赢下竞技，
  /// _start/_update/_finish 见 _manualDrag 为真就让路，绝不画第二个框。
  bool _manualDrag = false;
  /// 点击 vs 拖动门槛（先按 6px 试手感，用户可再定；Flutter 惯例区间 4~18）。
  static const double _tapSlop = 6.0;

  @override
  void didUpdateWidget(covariant PagedCaptureLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // **缩放时惰性蓝框必须按比例留在原地**：_pending 存的是「页内 pt × 当时的
    // paperScale」，换缩放不换算就会被甩出页面（用户 2026-11-10 截图实证）。
    final double a = oldWidget.paperScale;
    final double b = widget.paperScale;
    if (a > 0 && b > 0 && (a - b).abs() > 1e-9) {
      final double k = b / a;
      final Rect? p = _pending;
      if (p != null) {
        final Rect np = Rect.fromLTWH(
            p.left * k, p.top * k, p.width * k, p.height * k);
        _pending = np;
        final Uint8List? png = _pendingPng;
        if (png != null) _showCardFor(np, png);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    PagedCaptureLayer._live.add(this);
  }

  @override
  void dispose() {
    PagedCaptureLayer._live.remove(this);
    // **清掉全局冻结开关**（台账 §A5「一次性状态不清」）。
    //
    // `frozenSelected` 是静态的：这一层带着「书内图选中」状态被销毁（换书、
    // 换页、关窗）时，如果不清，滚动层会读到残留的 true ⟹ 页面永久不能滚。
    // 只在 `_pendingSrc` 的 setter 里同步是不够的 —— 销毁时 setter 不会被调。
    if (_isFrozenSrc(_pendingSrc)) {
      PagedCaptureLayer.frozenSelected.value = false;
    }
    _translateCrop?.cancel();
    _holdTick?.cancel();
    _holdTick = null;
    widget.holdGate?.reset();
    _card?.remove();
    _card = null;
    final String? key = widget.tapKey;
    if (key != null) {
      PagedCaptureLayer.tapHandlers.remove(key);
      PagedCaptureLayer.rectAtHandlers.remove(key);
      PagedCaptureLayer.gripHandlers.remove(key);
    }
    super.dispose();
  }

  /// 纸内门 + 空白判据，合成一个函数（painter 与识别器共用，别写两遍）。
  /// 本层在 [p]（局部）上是不是「抓手区」：把手 / 已选中框的边框 / 选中图内部。
  /// 只这几处认领，其余一律不认 —— 纸面空白的拖选必须还给选字层。
  /// 全局转发进来的按下：只处理「拖把手」这一种（纸外把手）。
  ///
  /// **不调 _cancelHold**：它会 `g.armed = false`（见 :1259），而这里刚把
  /// armed 置真 —— 一调就互相抵消，选字层随即又能认领空白。
  void _onDownGlobal(Offset p) {
    final Rect? pend = _pending;
    if (pend == null) return;
    if (_handleHit(p) == null) return;
    // **书内图：底部把手也不许拖**（用户 2026-11-25：「底下那个拖拽把手你没禁用。
    // 拖拽位移了」）。
    //
    // 日志实证：`BOX handle-move 496x288 d=-1,95 src=CaptureBoxRef` —— 这条走的是
    // `_onDownGlobal`（Listener 旁听通道），而我只在 `_onDown` 里挡了 frozen。
    if (_frozenGlobal) return;
    _handleMove = true;
    _handleFrom = p;
    _handleStart = pend;
    _downPos = p;
    _dismissCard();
    widget.holdGate?.armed = true;
    Log.instance.info('cap',
        'HANDLE down p=' + p.dx.toStringAsFixed(0) + ',' +
            p.dy.toStringAsFixed(0));
  }

  /// 全局转发进来的移动（与 _onPointerMoveListen 的 _handleMove 分支同构）。
  void _onMoveGlobal(Offset p) {
    if (_pinSwallow) return;
    if (!_handleMove) return;
    final Offset? f = _handleFrom;
    final Rect? st = _handleStart;
    if (f == null || st == null) return;
    if ((p - f).distance < 0.5) return;
    final Rect nr = _translateIn(st, p - f);
    setState(() => _pending = nr);
    _previewLive();
  }

  /// 全局转发进来的抬手（与 _onUp 的 _handleMove 分支同构）。
  void _onUpGlobal() {
    if (_pinSwallow) {
      _pinSwallow = false;
      return;
    }
    if (!_handleMove) return;
    final Rect? st = _handleStart;
    final Rect? nr = _pending;
    setState(() {
      _handleMove = false;
      _handleFrom = null;
      _handleStart = null;
      _downPos = null;
      _downPointer = null;
    });
    _swallowNextGate = true;
    if (nr != null && st != null && nr != st) {
      unawaited(_showResizeCommit(nr, translate: true, from: st));
    } else if (nr != null) {
      _showCardFor(nr, _pendingPng);
    }
  }

  /// 这一点是不是「归截图层管的手势区」。
  ///
  /// **图优先于一切**（用户 2026-11-10：「你只需要在图片层上动手脚就好了：双击选中
  /// 图片或者框都会发生文字选中事件」）。
  ///
  /// 以前这里要求 `_pending != null`（已选中）才认领，于是：
  ///   · 未选中时点在图上 ⇩ 本层不认领 ⇩ 选字层接手⇩ 文字被选中
  /// 现在：**只要点在图上（不论选没选中）就归本层**，选字层通过 [anyGripAt]
  /// 问到就彻底不认领 ⇩ 不会发生文字选中。
  bool _gripClaimLocal(Offset p) {
    final Rect? pend = _pending;
    if (pend == null) return false;
    if (_handleHit(p) != null) return true;
    if (_pendingSrc is ImageRectSource && pend.contains(p)) return true;
    return _borderHit(pend, p);
  }

  /// 这一层这一轮是否**参与截图**：矩形工具（direct）或宿主给了空白判据
  /// （blankAt）。出墨工具（笔 / 荧光笔 / 橡皮）下宿主把 blankAt 传 null ⟹
  /// 本层彻底让路（用户 2026-11-07 第 1 点：笔模式下蓝框倒计时抢走按下，
  /// 墨根本出不来）。判据只写这一处，_claims / _onDown / _startHold 共用。
  bool get _captureActive => widget.direct || widget.blankAt != null;

  bool _claims(Offset p) {
    if (!_captureActive) return false;
    if (!widget.enabled) return false;
    final Rect? inRect = widget.blankIn;
    if (inRect != null && !inRect.contains(p)) return false;
    if (_gripAt(p) != null) return true; // 角/边微调：先于一切（压在字上也要归它）
    if (widget.direct) return true; // 显式模式：整页都能起框
    // 有按住门槛时，纸内**先认领**（否则按下点不在空白处，识别器根本不进
    // 竞技场，后面就算上膛了也没人接着往下拖）。
    final PagedHoldGate? gate = widget.holdGate;
    if (gate != null && widget.holdMs > 0) {
      final Rect? pr = widget.blankIn;
      if (pr == null || pr.contains(p)) return true;
    }
    // 惰性蓝框的**边框**归「重开浮窗」（_onDown 处理），不起新拖拽 ——
    // 用户裁定：点框判定，不是整框判定（框内部照常：空白=新截图，字=拖选）。
    final Rect? pend = _pending;
    if (pend != null && _borderHit(pend, p)) return false;
    return widget.blankAt?.call(p) ?? false;
  }

  /// 边中点拖拽容差（比角小：边太长，宽了会抢「框内拖选」的地方）。
  static const double _edgeTol = 8.0;
  static const double _borderTol = 4.0;
  static const double _cornerTol = 12.0;

  /// 惰性蓝框四角的圆点命中（用户裁定 2026-11-04：角点拖拽做细微调整）。
  int? _cornerAt(Offset p) {
    final Rect? r = _pending;
    if (r == null) return null;
    final List<Offset> cs = <Offset>[r.topLeft, r.topRight, r.bottomLeft, r.bottomRight];
    for (int i = 0; i < 4; i++) {
      if ((cs[i] - p).distance <= _cornerTol) return i;
    }
    return null;
  }

  /// 抓手命中：0..3 = 四角（优先），4 = 上边、5 = 右边、6 = 下边、7 = 左边。
  /// 用户裁定 2026-11-06：抓住蓝框/矩形的任意一边都能拖。角先判 —— 角附近
  /// 既属于角也属于两条边，归角（对角固定）比归边更可预期。
  int? _gripAt(Offset p) {
    final int? corner = _cornerAt(p);
    if (corner != null) return corner;
    final Rect? r = _pending;
    if (r == null) return null;
    if ((p.dy - r.top).abs() <= _edgeTol && p.dx >= r.left && p.dx <= r.right) {
      return 4;
    }
    if ((p.dx - r.right).abs() <= _edgeTol && p.dy >= r.top && p.dy <= r.bottom) {
      return 5;
    }
    if ((p.dy - r.bottom).abs() <= _edgeTol && p.dx >= r.left && p.dx <= r.right) {
      return 6;
    }
    if ((p.dx - r.left).abs() <= _edgeTol && p.dy >= r.top && p.dy <= r.bottom) {
      return 7;
    }
    return null;
  }

  /// 拖**边**的新矩形：只动那一条边，另外三条取原值。最小 6pt：不许塌成一条线。
  static Rect _edgeRect(Rect r, int grip, Offset p) {
    switch (grip) {
      case 4: // 上边
        return Rect.fromLTRB(r.left, math.min(p.dy, r.bottom - 6), r.right, r.bottom);
      case 5: // 右边
        return Rect.fromLTRB(r.left, r.top, math.max(p.dx, r.left + 6), r.bottom);
      case 6: // 下边
        return Rect.fromLTRB(r.left, r.top, r.right, math.max(p.dy, r.top + 6));
      default: // 7 = 左边
        return Rect.fromLTRB(math.min(p.dx, r.right - 6), r.top, r.right, r.bottom);
    }
  }

  /// 抓手 → 光标：角按对角线给双向箭头，边给单向箭头。
  static MouseCursor _gripCursor(int grip) {
    switch (grip) {
      case 0:
      case 3:
        return SystemMouseCursors.resizeUpLeftDownRight;
      case 1:
      case 2:
        return SystemMouseCursors.resizeUpRightDownLeft;
      case 4:
      case 6:
        return SystemMouseCursors.resizeUpDown;
      default:
        return SystemMouseCursors.resizeLeftRight;
    }
  }
  /// 拖角时**对角固定**（与拖选手柄同一手感）。
  Offset _oppositeCorner(Rect r, int i) => i == 0
      ? r.bottomRight
      : i == 1
          ? r.bottomLeft
          : i == 2
              ? r.topRight
              : r.topLeft;
  /// 固定角在 [fix]、指针在 [p] ⟹ 被拖的是哪个角（越过固定角就自然交替）。
  int _cornerFromAnchor(Offset fix, Offset p) {
    final bool right = p.dx >= fix.dx;
    final bool bottom = p.dy >= fix.dy;
    if (right) return bottom ? 3 : 1;
    return bottom ? 2 : 0;
  }

  /// 角点拖拽必须留在纸内（用户裁定：不许把框拖到页面外）。
  Offset _clampToPage(Offset p) {
    final Rect? inRect = widget.blankIn;
    if (inRect == null) return p;
    return Offset(p.dx.clamp(inRect.left, inRect.right), p.dy.clamp(inRect.top, inRect.bottom));
  }

  /// 拖拽中的实时几何：把蓝框这一刻的矩形递给宿主，让**图/纸上的框**同一帧
  /// 跟着手走（用户 2026-11-06 第 4 点）。图与框走两个出口，判据只写一次。
  /// 把当前几何递给绘图层（让图/框同一帧跟手）。
  ///
  /// [translate] = 这一次是**移动**还是**缩放**：
  ///   · 移动 -> imageMovePreview（宿主按页夹取，返回真正落下的矩形）
  ///   · 缩放 -> imageResizePreview（不夹取，直接用传入的几何）
  void _previewLive({bool translate = false}) {
    final Object? src = _pendingSrc;
    final Rect? box = _pending;
    if (src == null || box == null) return;
    if (src is ImageRectSource) {
      if (translate) {
        final Offset? f = _handleFrom;
        final Rect? st = _handleStart;
        if (f != null && st != null) {
          // 宿主要的是「从哪拖到哪」两个局部坐标。
          final Offset now = f + (box.topLeft - st.topLeft);
          widget.actions.imageMovePreview?.call(src.token, f, now);
          return;
        }
      }
      widget.actions.imageResizePreview?.call(src.token, box);
    } else {
      widget.actions.rectPreview?.call(src, box);
    }
  }

  static bool _borderHit(Rect r, Offset p) =>
      r.inflate(_borderTol).contains(p) && !r.deflate(_borderTol).contains(p);

  /// 按下统一处置（Listener 旁听，不进竞技场）：点框外 → 收起；点边框 →
  /// 重开浮窗（用缓存 png）；点框内 → 不碰蓝框，让新拖选/新截图照常走。
  /// 空白按下同时给「按住计时」起表（用户裁定 2026-11-05 二次修正）。
  void _onDown(PointerDownEvent e) {
    // 同一 stage 的纸张先经过唯一 owner；截图层不能绕过选择层单独抢 pointer。
    final PagedStagePointerOwner? owner = widget.stagePointerOwner;
    final String? paperId = widget.stagePaperId;
    if (owner != null && paperId != null) {
      final RenderBox? render = context.findRenderObject() as RenderBox?;
      if (render == null || !render.hasSize) return;
      final Offset global = render.localToGlobal(e.localPosition);
      owner.updateTarget(PagedStagePaperHitTarget(
        id: paperId,
        page: widget.pageTag,
        column: widget.stageColumn,
        rect: render.localToGlobal(Offset.zero) & render.size,
        measureRect: () => render.attached && render.hasSize
            ? render.localToGlobal(Offset.zero) & render.size
            : null,
      ));
      final PagedStagePaperHitTarget? hit = owner.hitTest(global);
      if (hit == null || hit.id != paperId) return;
    }
    // **代码块复制按钮最先问**（用户 2026-11-27：「代码块复制啥时候加上来？」）：
    // 它是页面上最小的目标，命中就吞掉这一下 —— 不进入选字、不起框、不拖图。
    if (widget.actions.codeCopyAt?.call(e.localPosition) == true) {
      Log.instance.info('cap',
          'CODE-COPY local=' + e.localPosition.dx.toStringAsFixed(1) + ',' +
              e.localPosition.dy.toStringAsFixed(1));
      return;
    }
    // pin 优先于一切：它是最小的目标，先问它（命中就吞掉这一下）。
    if (widget.actions.pinAt?.call(e.localPosition) == true) {
      _pinSwallow = true;
      Log.instance.info('pin', 'PIN-SWALLOW local=' +
          e.localPosition.dx.toStringAsFixed(1) + ',' +
          e.localPosition.dy.toStringAsFixed(1));
      return;
    }
    _pinSwallow = false;
    // 中键 = 平移页面（用户裁定 2026-11-07）：这一层从按下起就不存在 ——
    // 不记 _curPointer/_downPos、不起按住计时、不碰插图与把手、不画蓝框。
    // 判据与 MiddlePan 同源（AGENTS §3）。
    if (middlePanEvent(e)) return;
    // 出墨模式：这一层从按下起就不该存在（不判选中、不起表、不弹卡）。
    if (!_captureActive) return;
    _curPointer = e.pointer;
    _swallowNextGate = false; // 上一次抬手遗留的「吞掉」只对那一次有效
    widget.actions.rectPreview?.call(null, null); // 新按下 = 上一轮预览作废
    // **探针**（用户 2026-11-06 第三轮：「柄还是很难选中，不行就加个探针」）：
    // 只要有一次按下没落进柄，这一行就能看出是「根本没到本层」（没有 DOWN）
    // 还是「到了但算在别的分支」（down=… 那串会显示实际命中的是什么）。
    {
      final Rect? res = _pending;
      final Rect? probe = _handleRect();
      final Rect? hit = _handleHit(e.localPosition);
      Log.instance.info('cap',
          'DOWN p=' + e.localPosition.dx.toStringAsFixed(0) + ',' +
              e.localPosition.dy.toStringAsFixed(0) +
              ' pend=' + (res == null
                  ? '-'
                  : res.width.round().toString() + 'x' +
                      res.height.round().toString()) +
              ' src=' + (_pendingSrc?.runtimeType.toString() ?? '-') +
              ' hb=' + (probe == null
                  ? '-'
                  : probe.left.toStringAsFixed(0) + ',' +
                      probe.top.toStringAsFixed(0) + '-' +
                      probe.right.toStringAsFixed(0) + ',' +
                      probe.bottom.toStringAsFixed(0)) +
              ' inHandle=' + (hit != null).toString() +
              ' inBox=' + (res != null && res.contains(e.localPosition)).toString());
    }

    _pendingGrip = null; // 新的按下：本轮判定归这个指针（见 _tapJudgedAt）
    // 插图豁免（用户裁定 2026-11-07 第 2 点）：在图上按下 = 直接拖着走 ——
    // 不用先选中、不画蓝框、不吃把手。蓝框只在「纯点击」时出现（缩放/删除）。
    // 唯一例外：已选中框的四角/四边仍归缩放（按在框边 = 明确的缩放意图）。
    {
      final Rect? pend0 = _pending;
      // **把手也要豁免插图**（用户 2026-11-09：「把手被挤到图片上面去后，我
      // 再次尝试拖拽把手，整个蓝框包括把手消失了 —— 但是确实是能拖拽的」）。
      //
      // 根因：把手被挤进图片后，按下点落在**图片**上 ⟹ 走到下面的
      // _moveImage 分支，把 _pending 重设成**图片矩形**（框位置变了 = 看起来
      // 消失），同时 armed 被 _cancelHold 清掉。日志实证 mi=true。
      //
      // 把手归「移动框」，优先级高于「移动图」。
      final bool nearGrip = pend0 != null &&
          (_gripAt(e.localPosition) != null ||
              _handleHit(e.localPosition) != null);
      final CapturedRect? under =
          nearGrip ? null : _imageUnder(e.localPosition);
      if (under != null) {
        final Rect r0 = under.rect;
        if (!identical(_pending, r0) || _pendingSrc == null) {
          setState(() {
            _pending = r0;
            _pendingSrc = under.stroke;
          });
        }
        // **走和框选截图完全相同的那条通道**。
        //
        // _moveImage 是「插图 = 墨层里的 ImageElement」时代的写法：预览靠
        // imageMovePreview、提交靠 commitImageMove。宿主侧一变（token 类型、比较基）
        // 就整段失效 —— 日志实证：只有 move-commit、没有 [img] MOVE、图松手弹回。
        //
        // 框选截图走 _handleMove：_translateIn(_moveStartRect, delta) 算几何，
        // _previewLive() 每帧递给宿主，松手 _showResizeCommit(translate: true)
        // 一次落账 —— 这条路一直是好的。插入图直接复用。
        // **框选截图不能直接拖**：它只有「拽把手」才动（用户 2026-11-10：
        // 「框选图片不在重叠区的是不能随意拖动的，必须拽那个把手才能动」）。
        // 插入图仍可直接拖。注意：这里只挡「拖动」，选中态照样设好了。
        if (under.stroke is CaptureBoxRef) {
          _downPos = e.localPosition;
          _downPointer = e.pointer;
          widget.holdGate?.armed = true;
          return;
        }
        _handleMove = true;
        _handleFrom = e.localPosition;
        _handleStart = r0;
        _downPos = e.localPosition;
        _downPointer = e.pointer;
        _moveNullN = 0;
        Log.instance.info(
            'cap',
            'IMG move-down p=' +
                e.localPosition.dx.toStringAsFixed(0) +
                ',' +
                e.localPosition.dy.toStringAsFixed(0) +
                ' rect=' +
                r0.width.round().toString() +
                'x' +
                r0.height.round().toString());
        _dismissCard(); // 拖动中不挂浮窗
        // **顺序要紧**：_cancelHold 内部会 g.armed = false，
        // 所以必须先 cancel、再置 armed —— 反过来就是「置完立刻被清」，
        // 滚动层读到 armed 恒 false ⇩ 拖图时页面跟着滚。
        _cancelHold();
        widget.holdGate?.armed = true; // 拖图期间不许选字、不许拖页
        return;
      }
    }
    final Rect? pend = _pending;
    if (pend == null) {
      // **书内图：按下就建立选中态，不走空白起框**（用户 2026-11-25：「选中就
      // 他妈一个状态，你他妈的加判据都加不明白啊？」）。
      //
      // 判据只有一条：**这一点命中的是不是书内图**（`_imageUnder` 走 `pickRect`，
      // 那是画框的同一份数据）。命中就建立选中态 + 弹卡片 + return，
      // 不走 `_startHold`（那会让识别器起新框）。
      final CapturedRect? u0 = _imageUnder(e.localPosition);
      final bool nullFrozen = _isFrozenSrc(u0?.stroke);
      if (nullFrozen && u0 != null) {
        setState(() {
          _pending = u0.rect;
          _pendingSrc = u0.stroke;
        });
        unawaited(_showCard(u0.rect, src: u0.stroke));
        _downPos = e.localPosition;
        _downPointer = e.pointer;
        widget.holdGate?.armed = true;
        return;
      }
      // 只记按下点；「点击选中留痕矩形」在抬起时判（位移门槛）。
      // 立即在按下时选中会毁掉「框内拖出新截图」和 touch 滚动 ——
      // 它们都以同一个按下开头。
      _downPos = e.localPosition;
      _downPointer = e.pointer;
      _startHold(e);
      return;
    }
    final Offset p = e.localPosition;
    // **书内图 = 冻结：只显示、不许动**（用户 2026-11-25：「选中就他妈一个状态，
    // 你他妈的加判据都加不明白啊？」）。
    //
    // 判据只有一条：**当前选中的这个框是不是书内图**（`_pendingSrc` 问宿主）。
    // 不再看命中、不再看 movable、不再看坐标 —— 那些都试过，全在打架。
    //
    // 冻结时：抓手照画（`_PendingPainter` 不判它），但这里直接 return，
    // 不进入任何拖动/缩放/起框分支。
    final bool frozen = _frozenGlobal;
    Log.instance.info('cap',
        'FROZEN frozen=' + frozen.toString() +
            ' pend=' + (pend == null ? 'NULL' : 'ok') +
            ' src=' + (_pendingSrc?.runtimeType.toString() ?? '-') +
            ' p=' + p.dx.toStringAsFixed(0) + ',' + p.dy.toStringAsFixed(0));
    if (frozen) {
      // **双击开看图窗**（用户 2026-11-25：「EPUB 双击书内图(已经做过笔记的)
      // 竟然不弹窗了」）。
      //
      // 本层**不判节律、不开窗** —— 照 PDF 那条已验证正常的链：
      // 弹窗只由宿主 `_captureGate` 的 `tapFirst` → `_captureTap` 开
      // （走 `_imgSecondTap`）。本层只负责「不弹浮卡」。
      //
      // 早先这里直接 `_showCardFor` ⟹ 双击时浮卡盖住看图窗 ⟹ 看起来「不弹窗」。
      _showCardFor(pend, _pendingPng);
      _downPos = p;
      _downPointer = e.pointer;
      widget.holdGate?.armed = true;
      // 滚动开关由 `_pendingSrc` 的 setter 统一同步（见 `_frozenGlobal`），
      // 这里不再直写 `frozenSelected` —— 绕过 setter 就是第二处判据。
      _cancelHold();
      return;
    }
    final CapturedRect? under = _imageUnder(p);
    final Rect? hr = _handleHit(p);
    // 命中区只往左右/下扩，**绝不往框内扩**：把手在框外，扩进框里就会
    // 抢掉底边/右下角的抓手（实测把角拖当成了整体平移）。
    if (hr != null) {
      // 通用把手：整框平移。走 Listener 旁听通道，与插图平移同一条理由
      // （识别器可能被页层抢走）。图片与框共用这一个入口。
      _handleMove = true;
      _handleFrom = p;
      _handleStart = pend;
      _downPos = p;
      _downPointer = e.pointer;
      _dismissCard();
      _cancelHold();
      // **必须把共享门槛置成 armed**：选字层 [PagedPaperSelectionLayer._claims]
      // 的空白拖选判据是 `gesture && !gate.armed`，不置位就会在拖柄的同时
      // 起一段文本选中（日志实证：DOWN inHandle=true → [sel] START blank=true）。
      widget.holdGate?.armed = true;
      return;
    }
    // 角或边都算「抓手按下」：先记抓手、再上膛。旧代码只认角，
    // 按在边上会掉进下面的「点边框=重开浮窗」分支，边就永远拖不动。
    // **书内图（frozen）：抓手照画，但按下去不响应**（用户 2026-11-25：
    // 「你就不能出现抓手但是不能拖动吗？这很难吗？」）。
    //
    // 抓手由 `_PendingPainter` 画（它不判 frozen），这里只挡命中 ——
    // 所以视觉上有抓手、拖不动。
    if (!frozen && _gripAt(p) != null) {
      // 角点：微调由识别器接手。按下即停表（互动 = 计时复位；拖完
      // _showResizeCommit 对新框重新上弦），不许拖拽途中走满误提交。
      // 只点不拖（poke）也得回来：_onUp 据 _dwellPausedByCorner 重新上弦。
      _downPos = p;
      _pendingGrip = _gripAt(p);
      if (_pendingSrc is ImageRectSource) {
        Log.instance.info('cap',
            'IMG grip=' + _pendingGrip.toString() + ' p=' +
                p.dx.toStringAsFixed(0) + ',' + p.dy.toStringAsFixed(0) +
                ' rect=' + pend.width.round().toString() + 'x' +
                pend.height.round().toString());
      }
      _armNow(p); // 角/边：先上膛，否则识别器不进场，抓手拖不动
      return;
    }
    if (_pendingSrc is ImageRectSource && pend.contains(p)) {
      // 选中插图内部按下 = 整体平移。走 Listener 旁听通道（_moveImage），
      // 不进竞技场 —— 老账：识别器在字/图上可能被页层抢走，现象随机。
      _moveImage = true;
      _moveFrom = p;
      _moveStartRect = pend;
      _downPos = p;
      _downPointer = e.pointer;
      _moveNullN = 0;
      // 同上：拖图期间不许选字层起文本选中。
      widget.holdGate?.armed = true;
      Log.instance.info('cap',
          'IMG move-down p=' + p.dx.toStringAsFixed(0) + ',' +
              p.dy.toStringAsFixed(0) + ' rect=' + pend.width.round().toString() +
              'x' + pend.height.round().toString());
      _dismissCard(); // 拖动中不挂浮窗
      _cancelHold(); // 与图互动：计时归零
      return;
    }
    if (_borderHit(pend, p)) {
      _showCardFor(pend, _pendingPng);
      _cancelHold(); // 与框互动（点边框重开浮窗）：计时归零
      widget.holdGate?.armed = true; // 边框归我们：这一下别让选字层起选
      return;
    }
    // 不可动的框：框内按下只保留「点开浮窗」这一种交互（上面边框那条已覆盖），
    // 不进入下面的空白起框/拖框分支 —— 否则拖一下就把不可动的框挪走了。
    if (frozen && pend.contains(p)) {
      // **frozen 也要进选中态**（用户 2026-11-24：「我想让那个框也出现选中态。
      // 貌似书内图的框从来就不显示选中态」）。
      //
      // 早先这里直接 `_showCardFor` + return，**没设 `_pendingSrc`** ⟹ 选中态
      // 从来没建立 ⟹ 框永远不显示选中。
      //
      // 现在：先建立选中态（`_pendingSrc`），再弹卡片。抓手仍然不给（`frozen`
      // 在 `_handleHit` / `_gripAt` 那两处已经挡死），所以「能选中、不能拖缩」
      // 这条裁定不变。
      // **建立选中态**：`_imageUnder` 拿这一框的 stroke（它带 noteId）。
      //
      // 早先这里直接 return，`_pendingSrc` 从来没被设过 ⟹ 选中态画不出来。
      // 上面那段 `_imageUnder` 只在 `nearGrip == false` 时跑，而 frozen 框的
      // `_handleHit` 恒 null、`_gripAt` 可能命中 ⟹ `nearGrip` 为 true ⟹ 跳过。
      // 复用上面已经算好的 `under`（同一次按下、同一个点，不重复问）。
      if (_pendingSrc == null && under != null) {
        setState(() {
          _pending = under.rect;
          _pendingSrc = under.stroke;
        });
      }
      _showCardFor(pend, _pendingPng);
      _cancelHold();
      widget.holdGate?.armed = true;
      return;
    }
    if (!pend.contains(p)) _dropPending();
    _downPos = p;
    _downPointer = e.pointer;
    _startHold(e); // 空白按住起框：框内/框外都走这一条
  }

  /// 空白按下即起表（用户裁定 2026-11-05 二次修正）：按住不动 holdMs 走满 ⟹
  /// 置 [PagedHoldGate.armed] = 进入蓝框模式，之后拖拽才是起框；没走满就拖动
  /// 由识别器让位（直接拖 = 选字）。只有「空白 + 截图设备 + 非矩形工具」起表。
  void _startHold(PointerDownEvent e) {
    _cancelHold('restart');
    if (!_captureActive) return;
    final PagedHoldGate? g = widget.holdGate;
    if (g == null) return;
    // 按在（真/假）手柄上：这一串手势归拖手柄，不许起「按住截图」的表
    // （日志实证：按假手柄 0.48s 后 HOLD arm → 松手变成 BOX/SHOT/CROP + 清选区）。
    if (widget.selectBlocked?.call() == true ||
        widget.holdBlockedAt?.call(e.localPosition) == true) {
      Log.instance.info('cap', 'HOLD skip why=handle');
      return;
    }
    g.taken = false; // 新的按下重新开赛：上一轮谁赢过不影响这一轮
    if (!PagedCaptureLayer.captureDevices.contains(e.kind)) {
      // 探针：这一按**根本没起表**（呼不出蓝框的第一类原因）。
      Log.instance.info('cap', 'HOLD skip why=kind-' + e.kind.name +
          ' p=' + e.localPosition.dx.toStringAsFixed(0) + ',' +
          e.localPosition.dy.toStringAsFixed(0));
      return;
    }
    g.origin = e.localPosition;
    g.originGlobal = e.position;
    // 门槛关闭 / 矩形工具（本来就是「拖出框」）：按下即上至 = 旧行为，且**不问空白** ——
    // direct 时宿主根本没传 blankAt（null），先问就永远上不了至（用户报「矩形工具不能截图」）。
    if (widget.direct || widget.holdMs <= 0) {
      _armNow(e.localPosition);
      return;
    }
    // 只在**纸内**起表：按住是「我要起框」的明确意图，压在字上/图上也算
    // （用户报「有时候呼不出蓝框」—— 旧判据要求按下点必须是空白，
    // 字缝、行间、图边这类地方按多久都不会上膛）。
    final Rect? inRect = widget.blankIn;
    if (inRect != null && !inRect.contains(e.localPosition)) {
      Log.instance.info('cap', 'HOLD skip why=off-paper p=' +
          e.localPosition.dx.toStringAsFixed(0) + ',' +
          e.localPosition.dy.toStringAsFixed(0));
      return;
    }
    _holdTick = Timer.periodic(const Duration(milliseconds: 30), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (g.taken) {
        // 选择层已经从这个按下起选了：停表收摊，圈不许继续长。
        t.cancel();
        _holdTick = null;
        return;
      }
      if (widget.selectBlocked?.call() == true ||
          widget.holdBlockedAt?.call(g.origin) == true) {
        t.cancel();
        _holdTick = null;
        return;
      }
      final double v = dwellProgressAfterTick(g.progress.value, widget.holdMs);
      g.progress.value = v;
      if (v < 1.0) return;
      t.cancel();
      _holdTick = null;
      g.armed = true;
      _beginManualDrag(g.origin);
      Log.instance.info('cap', 'HOLD arm ms=' + widget.holdMs.toString() +
          ' p=' + g.origin.dx.toStringAsFixed(0) + ',' +
          g.origin.dy.toStringAsFixed(0));
    });
  }

  /// 撤表：抬手 / 换手势 / 让位给选择层都走这里（armed 一并归零）。
  /// 立刻上至（progress=1、armed=true）：等价于门槛关闭时的旧行为。角点按下与 direct 工具都走它
  /// —— 识别器只在 armed 后进场，漏了这一步整串事件就没人接。
  void _armNow(Offset p) {
    final PagedHoldGate? g = widget.holdGate;
    if (g == null) return;
    _holdTick?.cancel();
    _holdTick = null;
    g.origin = p;
    g.progress.value = 1;
    g.armed = true;
    _beginManualDrag(p);
  }

  /// 上膛 = 用户已经明确要起框。此后移动由本层自己画（不等竞技场许可）。
  /// 角点微调（_pending 非空）与矩形工具（direct）不开这条道：前者要的是
  /// 「对角固定」的语义、后者抬手就直接落账，都不需要实时蓝框。
  void _beginManualDrag(Offset p) {
    final Offset? origin = _downPos;
    final int? ptr = _downPointer;
    if (widget.direct || origin == null || ptr == null) return;
    if (_pending != null || _manualDrag) return;
    setState(() {
      PagedCaptureLayer.dropPendings();
      // dropPendings 会连自己的一起清（含 _downPointer），这里必须补回来：
      // 手动通道后面全靠它认事件，漏了就是「上了膛也画不出框」。
      _downPointer = ptr;
      _manualDrag = true;
      _anchor = _clampToPage(origin);
      // _live 先留空：只按住不动时不该在按下点画出一个零面积的小方块，
      // 第一次 move 才真正开始画框（_onPointerMoveListen）。
      _live = null;
      _dismissCard();
    });
    widget.actions.onBoxShown?.call();
  }

  /// Listener 旁听移动：手动通道开着就跟着画框（竞技场的输赢与它无关）。
  void _onPointerMoveListen(PointerMoveEvent e) {
    // 中键拖动归平移（MiddlePan），本层的三条通道（把手/移图/手动起框）
    // 一律不跟 —— 否则「拖页面的同时把蓝框或插图拖走了」。
    if (middlePanButtons(e.buttons) && MiddlePan.isMiddlePointer(e.pointer)) return;
    if (_handleMove) {
      final Offset? f = _handleFrom;
      final Rect? st = _handleStart;
      if (f == null || st == null) return;
      if ((e.localPosition - f).distance < 0.5) return;
      final Rect nr = _translateIn(st, e.localPosition - f);
      setState(() => _pending = nr);
      // **插图必须同一帧跟上**：蓝框是这一层画的，图是绘图层画的 ——
      // 只挪蓝框就成了「框跟着手、图钉在原地，松手才跳过去」（用户
      // 2026-11-06 第 4 点：『为什么图片和框不能实时跟着拖拽』）。
      // 缩放手柄同一个出口：imageResizePreview 就是「按这批坐标先画着」。
      _previewLive(translate: true);
      return;
    }
    if (_moveImage) {
      final Object? src = _pendingSrc;
      final Offset? f = _moveFrom;
      if (src == null || f == null) return;
      // 宿主没接这条通道（或这一刻算不出页面尺寸）时，本地按纸坐标平移兜底：
      // 图照样跟手，不因为一个空回调整段拖动失效（测试替身也靠这条）。
      final Rect? live = widget.actions.imageMovePreview?.call(src, f, e.localPosition);
      final Rect? local = _moveStartRect == null
          ? null
          : _translateIn(_moveStartRect!, e.localPosition - f);
      final Rect? nr = live ?? local;
      if (nr == null) {
        if (_moveNullN < 3) {
          _moveNullN++;
          Log.instance.info('cap', 'IMG move-preview null page-src');
        }
        return;
      }
      setState(() => _pending = nr);
      return;
    }
    if (!_manualDrag || e.pointer != _downPointer) return;
    final Offset? a = _anchor;
    if (a == null) return;
    final Offset q = _clampToPage(e.localPosition);
    if ((q.dx - a.dx).abs() < 0.5 && (q.dy - a.dy).abs() < 0.5) return;
    setState(() => _live = Rect.fromPoints(a, q));
  }

  /// 按下点落在哪张插图上：已选中的框优先，未选中时问宿主（pickImage）。
  /// 返回 null = 这一点不是插图（框/空白/文字）。
  /// 按下点落在哪张**可拖的图**上。
  ///
  /// 两类图都必须问（用户 2026-11-09：「插入图片这样，图和框分开的；
  /// 框选图片不会这样」）：
  ///   · 插入图片 ImageElement -> CaptureActions.pickImage
  ///   · 截图框 CaptureBox     -> CaptureActions.pickRect（**仅已选中时**）
  ///
  /// 以前这里只问 pickImage ⇩ 截图框从来不算「图」⇩ 按住它不进平移通道。
  /// 未选中时不算：那一下的意图是「选中它」（弹浮窗），当图会讠掉选中语义。
  /// 锁定那张图压在这一点的命中结果（null = 不在锁定图上 / 没锁定）。
  ///
  /// **判据只有这一处**：它只回答「该选中谁」，不动「这一点有没有图」——
  /// 后者是 anyImageAt / _gripClaimLocal 的事，动了就会连文字劫持和拖拽一起废掉
  /// （用户 2026-11-10：「锁定状态怎么又能选中底下的文字了？而且怎么不支持拖拽」）。
  CapturedRect? _lockHit(Offset p) {
    final String? lock = widget.lockedNoteId;
    if (lock == null) return null;
    final CapturedRect? lb = widget.actions.pickRect?.call(p, null);
    final Object? lst = lb?.stroke;
    if (lst is CaptureBoxRef && lst.noteId == lock && lb!.rect.contains(p)) {
      return lb;
    }
    return null;
  }

  CapturedRect? _imageUnder(Offset p) {
    if (widget.actions.locked) return widget.actions.lockedAt?.call(p);
    final CapturedRect? locked = _lockHit(p);
    if (locked != null) return locked;
    // **已选中的那张优先**：点在它矩形内就直接归它，不再往下问别的候选。
    // 否则两张插入图重叠时，pickAnyAt 按张量表顺序返回「第一个命中的」，
    // 点在自己选中的那张上也会被换成另一张（用户 2026-11-10：
    // 「插入图片之间还是会互相抢选中状态」）。
    final Rect? cur = _pending;
    if (cur != null && _pendingSrc != null && cur.contains(p)) {
      return CapturedRect(cur, stroke: _pendingSrc);
    }
    final Rect? pend = _pending;
    if (_pendingSrc is ImageRectSource && pend != null && pend.contains(p)) {
      return CapturedRect(pend, stroke: _pendingSrc);
    }
    final CapturedRect? img = widget.actions.pickImage?.call(p, null);
    if (img != null && img.rect.contains(p)) return img;
    // **`pickRect` 必须无条件问**（用户 2026-11-25：「书内图还是他妈的老样子，
    // 你他妈别瞎改了，给我好好看日志」）。
    //
    // 早先只在 `_pendingSrc is CaptureBoxRef` 时才问 ⟹ **第一次按下时
    // `_pendingSrc` 是 null ⟹ 不问 ⟹ `under = null` ⟹ `frozen = false`**
    // ⟹ 走空白起框 ⟹ 拖出新框变成截图笔记。
    //
    // 这是个死循环：要先选中才能判 frozen，但判 frozen 才能选中。
    // 现在无条件问，`owned` 传当前选中（宿主用它做「同一框」短路）。
    final CapturedRect? box = widget.actions.pickRect?.call(p, _pendingSrc);
    if (box != null && box.rect.contains(p)) return box;
    return null;
  }

  /// 把手矩形：框底边中央、框外 3pt 处（画与命中都用这一处，别写两份）。
  /// 当前选中的是不是**书内图**（书里排版的那张图）。
  ///
  /// 用户 2026-11-25：「你就不能出现抓手但是不能拖动吗？这很难吗？」
  /// —— 抓手照画（`_handleRect` 不判它），只是拖动入口在这里挡掉。
  ///
  /// 判据问宿主（`isFrozenBox`），不看 `CaptureBoxRef.movable` —— 那个字段
  /// 有两条建框路径，实测有一条给的是 `true`。
  /// 删除选中的**书内图笔记**（笔记栏那条 + 缩略图缓存）。
  ///
  /// 用户 2026-11-25：「给我在图片选中的浮窗按钮的最右边加一个删除此图片笔记的
  /// 功能（笔记栏和这个图片文件都删除）」。
  void _deleteSelectedNote() {
    final Object? src = _pendingSrc;
    if (src is! CaptureBoxRef) return;
    final String? nid = src.noteId;
    if (nid == null) return;
    widget.actions.deleteNote?.call(nid);
    _dropPending();
  }

  /// **全局冻结**：任一层的书内图被选中 ⟹ 所有层都不许拖
  /// （用户 2026-11-25：「PDF 拖选中框 ⟹ 还跟着走。为什么？epub 和 PDF 区别在
  /// 哪里？」）。
  ///
  /// 根因：PDF 一屏多页 ⟹ 每页一个 `PagedCaptureLayer` 实例 ⟹ 冻结只挡了
  /// 「选中那一层」，别的层照样能拖 ⟹ 框跟着走。EPUB 一屏一页 ⟹ 只有一个实例
  /// ⟹ 看不出这个问题。
  /// 当前选中的是不是书内图（只显示、不许动）。
  ///
  /// **只看 `_pendingSrc`**：它的 setter 已经同步了 `frozenSelected`（滚动层用），
  /// 这里不再 `||` 那个全局值 —— 否则残留的 true 会传染到别的图
  /// （用户 2026-11-25：「我发现某些情况下这个冻结把手会传染到其他图片窗口」）。
  bool get _frozenGlobal => _isFrozenSrc(_pendingSrc);

  /// 这个源是不是**书内图**（书里排版的那张图）。
  ///
  /// 判据问宿主（`isFrozenBox`），不看 `CaptureBoxRef.movable` —— 那个字段
  /// 有两条建框路径，实测有一条给的是 `true`。
  bool _isFrozenSrc(Object? src) {
    if (src is! CaptureBoxRef) return false;
    // **只问宿主**（用户 2026-11-25：「选中就他妈一个状态，你他妈的加判据都加不
    // 明白啊？」）。
    //
    // 不看 `movable` 字段：它有两条建框路径，实测有一条给的是 `true`
    // （日志 `CARD-SEL src=CaptureBoxRef movable=true`）。
    return widget.actions.isFrozenBox?.call(src) ?? false;
  }

  Rect? _handleRect([Rect? pend]) {
    // 插图同样有把手（用户 2026-11-07 追加裁定：『插入图片的把手给我加回来』）。
    // 图与框共用这一处几何；按在图体上直接拖也一样能用（两条路都指向平移）。
    final Rect? r = pend ?? _pending;
    if (r == null) return null;
    final double w =
        (r.width * 0.30).clamp(_handleMinW, _handleMaxW).toDouble();
    double cy = r.bottom + _handleGap + _handleH / 2;
    final Rect? page = widget.blankIn;
    if (page != null && cy + _handleH / 2 > page.bottom) {
      // 框贴着纸底：先收进纸内，仍与框重叠的话就压到框里底边（都是『移动』）。
      cy = page.bottom - _handleH / 2 - 2;
      if (cy - _handleH / 2 < r.bottom) cy = r.bottom - _handleH / 2 - 4;
    }
    return Rect.fromCenter(
        center: Offset(r.center.dx, cy), width: w, height: _handleH);
  }

  /// 角拖的结果：**等比缩放**（origin 的形状不变），锚在固定角 [fix]。
  ///
  /// 用户裁定 2026-11-06：四角圆点只负责等比，边线才负责不规则缩放。
  /// 取宽/高两个方向里变化大的那个比例，另一个方向按原比例跟随；下限 0.05
  /// 保证永远拖不成一条线（这比「退化就还原」更符合手感：不会突然弹回去）。
  Rect _cornerRect(Rect origin, Offset fix, Offset q) {
    final double sx = (q.dx - fix.dx).abs() / origin.width;
    final double sy = (q.dy - fix.dy).abs() / origin.height;
    double k = math.max(sx, sy).clamp(0.05, 8.0).toDouble();
    // 放大不许出纸：等比缩放只能**缩**到「从固定角出发装得下」的那个比例
    // （平移不能解决出纸，挪回来比例就破、还会把框推到纸外）。
    final Rect? page = widget.blankIn;
    if (page != null && origin.width > 0 && origin.height > 0) {
      final double roomW =
          q.dx >= fix.dx ? page.right - fix.dx : fix.dx - page.left;
      final double roomH =
          q.dy >= fix.dy ? page.bottom - fix.dy : fix.dy - page.top;
      final double kFit = math.min(roomW / origin.width, roomH / origin.height);
      if (kFit > 0) k = math.min(k, kFit);
    }
    final double w = origin.width * k;
    final double h = origin.height * k;
    final double left = q.dx >= fix.dx ? fix.dx : fix.dx - w;
    final double top = q.dy >= fix.dy ? fix.dy : fix.dy - h;
    return _fitInPage(Rect.fromLTWH(left, top, w, h));
  }

  /// 等比放大到越过纸边界时，把矩形整体挪回纸内（**不改尺寸**，否则比例就破）
  Rect _fitInPage(Rect r) {
    final Rect? page = widget.blankIn;
    if (page == null) return r;
    double l = r.left;
    double t = r.top;
    if (r.width <= page.width) {
      l = l.clamp(page.left, page.right - r.width);
    } else {
      l = page.left;
    }
    if (r.height <= page.height) {
      t = t.clamp(page.top, page.bottom - r.height);
    } else {
      t = page.top;
    }
    return Rect.fromLTWH(l, t, r.width, r.height);
  }

  /// 把手的**实际命中区**：柄左右各多给 10pt、下垂 10pt（宁可宽容一点，
  /// 用户报「很难选中」三次了），上沿只到柄顶 -2（绝不伸进框内抢边框抓手）。
  /// 画与命中仍以 [_handleRect] 为准，这里只是它的「可点外扩」。
  Rect? _handleHit(Offset p) {
    final Rect? hr = _handleRect();
    if (hr == null) return null;
    final Rect hit =
        Rect.fromLTRB(hr.left - 10, hr.top - 2, hr.right + 10, hr.bottom + 10);
    return hit.contains(p) ? hr : null;
  }

  /// 把手拖动 → 新矩形（平移 + 夹页，尺寸不变）。
  Rect _translateIn(Rect start, Offset delta) {
    double l = start.left + delta.dx;
    double t = start.top + delta.dy;
    final Rect? page = widget.blankIn;
    if (page != null) {
      l = l.clamp(page.left, math.max(page.left, page.right - start.width));
      t = t.clamp(page.top, math.max(page.top, page.bottom - start.height));
    }
    return Rect.fromLTWH(l, t, start.width, start.height);
  }

  /// 取消本轮按住。why 只用于日志 —— 用户报「有时候呼不出蓝框」，而取消的
  /// 四个入口（抬手/重按/让位/关闭）从日志里分不出来，就只能一直在这里猜。
  void _cancelHold([String why = '']) {
    final Timer? t = _holdTick;
    _holdTick = null;
    t?.cancel();
    final PagedHoldGate? g = widget.holdGate;
    if (g == null) return;
    // 只记「真的在计时且还没走满」的中断：否则每次点击都一条噪声。
    final double was = g.progress.value;
    if (why.isNotEmpty && was > 0 && was < 1) {
      Log.instance.info('cap', 'HOLD cancel why=' + why +
          ' at=' + was.toStringAsFixed(2) +
          ' p=' + g.origin.dx.toStringAsFixed(0) + ',' +
          g.origin.dy.toStringAsFixed(0));
    }
    g.progress.value = 0;
    g.armed = false;
  }

  /// 抬起：位移 < _tapSlop 的「点击」→ 若整框命中某条留痕 rect 笔画 → 选中
  /// （恢复蓝框 + 浮窗，png 现裁）。鼠标与**手指同一条路**（用户裁定 touch
  /// 也要能选中）：识别器是 mouse-only，touch 从不进 _anchor，正好只走这里。
  void _onUp(PointerUpEvent e) {
    if (_pinSwallow) {
      // 这一下是点 pin：到此为止，不选、不拖、不开卡。
      _pinSwallow = false;
      return;
    }
    // 中键抬手：这一支从头到尾没进过本层（见 _onDown 的同一条中键早退），
    // 所以既不该撤表也不该喂 gateUp（点击判定唯一入口）——「不触发点击判定、
    // 浮窗/双击节律都不喂」的落点就在这。
    //
    // 为什么问 isMiddlePointer 而不是 e.buttons：PointerUpEvent.buttons 是
    // 「抬起之后还剩哪些键」= 0，只看按键等于没判（AGENTS §6 的同源判据）。
    if (MiddlePan.isMiddlePointer(e.pointer)) return;
    // 角点轻点（识别器没接管、没真拖）：_downPos 在角点分支没记，
    // 早退会吞掉重新上弦——所以这段必须在 d==null 判断之前。
    // 真拖时 _start 已清掉本记号，改由 _showResizeCommit 重新上弦。
    _cancelHold(); // 抬手即撤「按住」：下一次按下重新计
    if (_handleMove) {
      final Rect? st = _handleStart;
      final Rect? nr = _pending;
      setState(() {
        _handleMove = false;
        _handleFrom = null;
        _handleStart = null;
        _downPos = null;
        _downPointer = null;
      });
      // 这一下已经交给把手了：抬手后宿主还会拿同一点做点击判定，
      // 而那个点在框外 ⟹ 会判 dismiss 把刚拖好的框清掉。先登记「吞掉」。
      // **只有真拖了才登记**（用户 2026-11-10：「epub 仍旧在点击选中态时再双击，
      // 会短暂进入弹窗再退出」）。单击（位移 0）也登记，接下来那一击就被 gateUp
      // 吃掉 ⇢ 看图窗刚开就被关。
      if (nr != null &&
          st != null &&
          (nr.topLeft - st.topLeft).distance >= _tapSlop) {
        _swallowNextGate = true;
      }
      if (nr != null && st != null && nr != st) {
        final Object? hsrc = _pendingSrc;
        Log.instance.info('cap',
            'BOX handle-move ' + nr.width.round().toString() + 'x' +
                nr.height.round().toString() +
                ' d=' + (nr.topLeft - st.topLeft).dx.toStringAsFixed(0) + ',' +
                (nr.topLeft - st.topLeft).dy.toStringAsFixed(0) +
                ' src=' +
                (hsrc == null
                    ? '-'
                    : hsrc is ImageRectSource
                        ? 'image'
                        : hsrc.runtimeType.toString()));
        unawaited(_showResizeCommit(nr, translate: true, from: st));
      } else if (nr != null) {
        // **没拖动 = 一次点击**：这一下要选中它（弹浮窗）。
        //
        // 图源走 _showCard（现裁 png）：首次点击时 _pendingPng 还是 null，
        // 直接 _showCardFor 会被它的 png == null 早退吃掉 ⇩ 点了图什么都没有。
        final Object? hsrc2 = _pendingSrc;
        // **双击先判**：两次点击落在同一张图上 = 开看图窗，不弹浮窗
        // （与旧 _moveImage 分支同一个节律，见 _imageTapRhythm）。
        final bool dbl = hsrc2 is ImageRectSource &&
            _imageTapRhythm(nr.topLeft, e.pointer);
        if (dbl) {
          // 弹窗开不开由宿主那条链决定（与 PDF 完全同构）：
          // _captureTap / _epubImageTap 走 _imgSecondTap，命中第二击才 showImgViewer。
          // 本层只把「已算过节律」交回去，**自己不开窗**（两条路都开 = 双重弹窗）。
          //
          // **不设 _swallowNextGate**：那个标记是给拖拽的（抬手后那一点不许判
          // dismiss），设了会被紧接着的 gateUp 消费 ⇢ 弹窗闪一下又退。
        } else {
          if (hsrc2 is ImageRectSource || hsrc2 is CaptureBoxRef) {
            unawaited(_showCard(nr, src: hsrc2, keepPng: _pendingPng));
          } else {
            _showCardFor(nr, _pendingPng);
          }
        }
      }
      return;
    }
    if (_moveImage) {
      final Rect? start = _moveStartRect;
      final Rect? now = _pending;
      final Object? src = _pendingSrc;
      setState(() {
        _moveImage = false;
        _moveFrom = null;
        _moveStartRect = null;
        _downPos = null;
        _downPointer = null;
      });
      _swallowNextGate = true;
      if (src != null && start != null && now != null && now != start) {
        Log.instance.info('cap',
            'IMG move-commit ' + now.width.round().toString() +
                'x' + now.height.round().toString());
        widget.actions.commitImageMove?.call(src, start, now);
        _dropPending(); // 图不吃蓝框：落位后不留选中框（用户裁定 2026-11-07）
      } else if (now != null) {
        Log.instance.info('cap', 'IMG move-up moved=false');
        // 纯点击：先判双击节律（命中 = 开看图窗、不再叫卡），没命中才叫回浮窗。
        // 卡图必须走 _showCard：首次点击时 _pendingPng 还是 null，直接 _showCardFor
        // 会被 `png == null` 早退吃掉 ⟹ 点了图什么都没有（用户 2026-11-07 复现）。
        if (!_imageTapRhythm(e.localPosition, e.pointer)) {
          unawaited(_showCard(now, src: src, keepPng: _pendingPng));
        }
      }
      return;
    }
    if (_manualDrag && e.pointer == _downPointer) {
      final Offset? a = _anchor;
      final Rect? r = _live;
      setState(() {
        _manualDrag = false;
        _downPointer = null;
        _anchor = null;
        _live = null;
      });
      if (a != null && r != null && (r.width >= 6 || r.height >= 6)) {
        Log.instance.info('cap', 'BOX manual=' + r.width.round().toString() +
            'x' + r.height.round().toString());
        unawaited(_showCard(r));
        return;
      }
      // 没拖出面积 = 这一下还是「点击」：继续走下面的统一 gateUp
      // （按住已落成的留痕框不动 ⟹ 选中它，旧语义不许丢）。
    }
    final Offset? d = _downPos;
    // **无条件清**：按下归本层 Listener，抬起可能被竞技场赢家消费 —— 不清
    // 的话悬空旧点会吞掉下一次「先按下后抬起」的选中判定。
    _downPos = null;
    if (d == null) return;
    if ((e.localPosition - d).distance >= _tapSlop) return; // 这是拖动
    if (_anchor != null || _resizeCorner != null) return;    // 手势路径自己收尾
    // **走统一规则**（与宿主看门同一条 gateUp）。
    //
    // 早先这里是「已有蓝框就 return；否则直接 _trySelectAt」——于是：
    //   · 已有框时点别的框 → 被 return 吞掉（用户报「大的不能点小的」）；
    //   · 而不经过 gateUp，切换/收起/保持三种语义在这条路上根本不存在。
    // EPUB 没有这个毛病，只是因为它所有点击都从宿主看门进来。现在两边同一份。
    gateUp(e.localPosition, pointer: _curPointer);
  }

  /// 祖先 Listener 看门（宿主挂）：本层不在命中路径时的**唯一**即时入口。
  /// 进入 = 点在留痕框上；退出 = 已有蓝框且点在其外（边框上=重开浮窗）。
  /// 返回 true = 已消费。
  /// **点击判定的唯一规则**（2026-11-04 重写：砍掉所有并列分支）。
  ///
  /// 只回答一个问题：「这一点上有没有框？」
  ///   · 点在**当前框**上                → 保持不动（不闪、不重建）
  ///   · 点在**别的框**上（不论大小嵌套） → 切换过去（先撤当前，再选它）
  ///   · 没有任何框，但在**当前框内**     → 保持（框内是拖选/新截图的地盘）
  ///   · 其余                            → 收起（像文本选中一样，点别处就消失）
  ///
  /// 为什么必须只有一条：此前这里是四个并列分支（边框重开 / 别的框 / 框内
  /// 让位 / 框外收起），每轮为修一个 case 调顺序就踩坏另一个 —— PDF 的
  /// 「大小框顺序不对」「压在字上的框点不中」全是这么来的。
  ///
  /// 判定用的是 pickRect 的**最小包含框**（几何，与是否压在文字上无关），
  /// 所以 PDF 也能在文字上直接点框 —— 不再需要「找空白处」。
  /// 点击判定的唯一入口。[pointer] = 这一击的指针号（可空：宿主 dispatchTap
  /// 从全局派发时拿不到，退化成「不按指针分次」的旧行为，仍由 _selectInflight
  /// 挡重入）。
  /// 上一次「点已选中插图」的时刻与点（双击开看图窗的节律，与宿主
  /// _imgSecondTap 同一口径：500ms / 20px）。
  DateTime? _lastImageKeepAt;
  Offset? _lastImageKeepPoint;
  // 同一次按下的去重记号：gateUp 与 _onUp 都会到这一击（宿主看门 + 本层
  // Listener），不去重会把「一下」记成两拍 ⟹ 第二下点击直接被判双击。
  DateTime? _rhythmAskedAt;



  /// 插图被「点了一下」（不是拖）：判双击节律，命中则开看图窗。
  /// 两条入口共用：gateUp 的 keep 分支，以及 _onUp 的平移分支抬手没动。
  /// 节律口径与宿主 _imgSecondTap 同：500ms / 20px。
  bool _imageTapRhythm(Offset local, int? pointer) {
    // 同一次抬手两条路都来问（gateUp 的 keep、_onUp 的平移收尾、_trySelectAt）：
    // 按「本轮按下」只算一次（_onDown 复位），1.2s 只做兜底（真正复位靠 _onDown）。
    // 同样不能按指针号去重 —— 鼠标 pointer id 恒定，第二次起被永久挡掉。
    {
      final DateTime t0 = DateTime.now();
      final DateTime? asked = _rhythmAskedAt;
      if (asked != null && t0.difference(asked).inMilliseconds < 30) {
        return false;
      }
      _rhythmAskedAt = t0;
    }
    final DateTime now = DateTime.now();
    final DateTime? prev = _lastImageKeepAt;
    final Offset? pp = _lastImageKeepPoint;
    final bool dbl = prev != null &&
        now.difference(prev).inMilliseconds <= 500 &&
        pp != null &&
        (local - pp).distance <= 20;
    _lastImageKeepAt = dbl ? null : now;
    _lastImageKeepPoint = local;
    if (!dbl) return false;
    final Object? src = _pendingSrc;
    // **书内图（`CaptureBoxRef`）也允许双击开窗**（用户 2026-11-25：「EPUB 双击
    // 书内图(已经做过笔记的)竟然不弹窗了」）。
    //
    // 早先 `if (src is! ImageRectSource) return false;` ⟹ 书内图永远返回 false
    // ⟹ 双击只弹浮窗、不开看图窗。
    if (src is! ImageRectSource && src is! CaptureBoxRef) return false;
    // **本层只判节律，不开窗**（用户 2026-11-10：「现在不管选不选中，epub
    // 双击插入图片都会有双重弹窗」）。
    //
    // 日志实证：同一击 4ms 内两条路各开一次——
    //   #1 本层 _imageTapRhythm -> actions.openImage
    //   #2 宿主 _captureTap -> _imgSecondTap ⇩ showImgViewerBytes
    // 开窗只允许有**一个**出口，否则两套节律各自判「这是第二击」。
    // **开窗只走本层这一个出口**：它持有 token（翻译成字节需要它），
    // 宿主的 _captureTap 那条链只能拿到截图笔记，拿不到插入图的 ImageElement。
    // 日志实证：两条路各开一次 ⇩ 双重弹窗。
    // **本层不开窗**，只告诉调用方「这是第二击」。
    //
    // 开窗遵照 **PDF 那套已验证正常的逻辑**（用户 2026-11-10：
    // 「你回不去了你不会抄 pdf 的那个双击弹窗逻辑吗？它那个正常的」）：
    //   · 第一击：宿主 _captureTap / _epubImageTap / _pdfCaptureTap / _pdfImageTap
    //     各自 `return false` 放行，不开窗；
    //   · 第二击：_imgSecondTap 命中 ⇢ showImgViewer* 开一次。
    // 只有**一个**出口。本层也去开一次就是双重弹窗
    // （日志实证：IMG dbl-open → IMGDlg-OPEN 两次）。
    //
    // **本层不开窗**，照 PDF 那边的写法：弹窗只由宿主那一条链开
    // （_captureTap / _epubImageTap，走 _imgSecondTap）。层再开一次就是双重弹窗。
    // 本层只把「这是第二击」告诉调用方；它负责不再弹浮卡。
    // **本层不开窗** —— 完全照 PDF 那条链：弹窗只由宿主
    // _captureGate 的 tapFirst → _captureTap 开（走 _imgSecondTap）。
    // 这里只把「这是第二击」告诉调用方，它负责不弹浮卡。
    return true;
  }

  bool gateUp(Offset local, {int? pointer}) {
    // 刚结束的拖动/把手指令：抬手后的这一击属于它，不许再当点击判一次
    // （否则框外那一点会被判 dismiss，刚拖好的框当场消失）。
    if (_swallowNextGate) {
      _swallowNextGate = false;
      Log.instance.info('cap', 'GATE swallow-after-drag');
      return true;
    }

    // 同一次抬手会被两条路各派发一次（宿主 gate 的 dispatchTap 与本层 _onUp），
    // 相隔微秒。**去重不能按指针号**：桌面鼠标的 pointer id 是同一设备恒定的，
    // 第一次之后同号被永久挡掉（双击节律于是永远不成立、点击也可能整轮被吞）。
    // 改用「40ms + 3px」时间窗：同一次抬手的两次派发落在窗内，真双击远大于此。
    {
      final DateTime t0 = DateTime.now();
      final DateTime? at = _tapJudgedAt;
      if (at != null &&
          t0.difference(at).inMilliseconds < 30 &&
          _tapJudgedPoint != null &&
          (local - _tapJudgedPoint!).distance < 3) {
        return false;
      }
      _tapJudgedAt = t0;
      _tapJudgedPoint = local;
    }
    if (!widget.enabled || widget.direct) return false;
    final Rect? pend = _pending;
    final CapturedRect? hit = widget.actions.locked
        ? widget.actions.lockedAt?.call(local)
        : (_lockHit(local) ??
            widget.actions.pickAnyAt?.call(local) ??
            widget.actions.pickRect?.call(local, null) ??
            widget.actions.pickImage?.call(local, null));
    // 图片源的包装每次新建（pickImage 不持状态），identical 恒假 ⟹ 每次点击
    // 都被判成 switch：dropPending+重选的循环把 _pendingSrc 搅掉，拖拽分支
    // 永远接不上（13:39 日志实锤 same=false ×6）。按**token**认同一选中。
    bool sameSource(Object? a, Object? b) {
      // 两个 null 也是 identical ⟹ 分离「都是空源」与「同一个源」：前者不是同一选中。
      if (a == null || b == null) return false;
      if (identical(a, b)) return true;
      if (a is ImageRectSource && b is ImageRectSource) {
        return identical(a.token, b.token);
      }
      // **框选图**：pickRect 每次都新建 CaptureBoxRef ⟹ identical 恒假 ⟹ 同一个框
      // 被反复判成 switch。日志实证：DECIDE hit=490x156 cur=490x156 **same=false**
      // act=switch —— 尺寸一模一样却判换源，选中态于是每点一次重设一次
      // （用户 2026-11-10：锁定后仍被抢走 / 叠加层闪）。
      // 按 noteId 认同一选中：它是那条笔记的身份，同一框恒等。
      if (a is CaptureBoxRef && b is CaptureBoxRef) {
        return a.noteId != null && a.noteId == b.noteId;
      }
      return false;
    }
    final bool hitIsCurrent =
        hit != null && sameSource(hit.stroke, _pendingSrc);
    final bool insideCurrent = pend != null && pend.contains(local);
    final String act = hit == null
        ? (insideCurrent ? 'keep-inside' : 'dismiss')
        : (hitIsCurrent ? 'keep' : 'switch');

    // 双击的**第一下**通常正是「选中它」那一下（没选中 → switch）：在这里
    // 记一次节律基线，否则要连点三下才开窗（用户报「双击不弹」正是这条）。
    // 只记不发（结果忽略）：同一次抬手若有第二条路再来问，40ms 去重会挡住它。
    if (hit != null && hit.stroke is ImageRectSource && act == 'switch') {
      _imageTapRhythm(local, pointer);
    }
    // 只有真的做出决策才算「判过」；keep-inside 是明确的让路（框内归拖选），
    // 不能挡掉后面那条路 —— 否则框内点击会既不起新框也不判选中。
    // keep-inside 是让路：同一次抬手的另一条路还要接着判，撤掉本次记号。
    if (act == 'keep-inside') _tapJudgedAt = null;
    // 决策日志：以后任何一次「点不动」都能直接看是哪条规则判的。
    Log.instance.info('cap',
        'DECIDE p=${local.dx.toStringAsFixed(0)},${local.dy.toStringAsFixed(0)} '
        'hit=${hit == null ? '-' : '${hit.rect.width.round()}x${hit.rect.height.round()}'} '
        'cur=${pend == null ? '-' : '${pend.width.round()}x${pend.height.round()}'} '
        'same=$hitIsCurrent act=$act');
    switch (act) {
      case 'keep':
        // 点的是当前框：只把浮窗叫回来（等价于点边框），不重建。
        // **插图例外**：连点两下 = 开看图窗（用户 2026-11-07：与截图框/页内
        // 图片同逻辑）。第一下在本层判成 keep（已选中），第二下也 keep——
        // 节律判据放层侧而不是宿主 tapFirst 链：EPUB/PDF/touch 全走这同一条
        // gateUp，不写第二套。
        if (_pendingSrc is ImageRectSource) {
          // 每次 keep 都把源换成**这一次刚挑出来的对象**，并把蓝框对齐到它的
          // 当前几何：图片被上一轮拖动/缩放提交后，表里已经是新对象、rect 也
          // 变了，而 _pendingSrc 还是旧的那一个 ⟹ 下一次缩放从旧几何起算、提交
          // 时的 identical 又找不到落点（用户报的「第一次没反应、撤销多一步、
          // 双击不弹」都在这条线上）。
          final CapturedRect? h0 = hit;
          final Object? fresh = h0?.stroke;
          if (fresh is ImageRectSource && h0 != null) {
            if (mounted) {
              setState(() {
                _pendingSrc = fresh;
                _pending = h0.rect;
              });
            } else {
              _pendingSrc = fresh;
              _pending = h0.rect;
            }
          }
          if (_imageTapRhythm(local, pointer)) return true;
        } else {
          _lastImageKeepAt = null;
        }
        final Rect? pendNow = _pending ?? pend;
        final Object? sourceNow = _pendingSrc;
        if (pendNow != null) {
          if (sourceNow is CaptureBoxRef &&
              !_isFrozenSrc(sourceNow) &&
              _pendingPng == null) {
            // A CaptureBoxRef can be installed on pointer-down before up reaches
            // this keep branch. Reuse the selection-flight guard and crop path
            // so the first selection gets its preview without duplicate crops.
            if (!_selectInflight) {
              _selectInflight = true;
              unawaited(_showCard(pendNow, src: sourceNow));
            }
          } else {
            _showCardFor(pendNow, _pendingPng);
          }
        }
        return true;
      case 'switch':
        _dropPending();
        _trySelectAt(local);
        return true;
      case 'keep-inside':
        return false; // 框内：让位给拖选 / 新截图
      default:
        if (pend == null) return false;
        _dropPending();
        return true;
    }
  }


    void _trySelectAt(Offset local) {
    if (widget.direct) return; // 矩形工具模式不弹卡
    if (_pending != null || _selectInflight) return;
    final CapturedRect? c = widget.actions.locked
        ? widget.actions.lockedAt?.call(local)
        : (widget.actions.pickRect?.call(local, null) ??
            widget.actions.pickImage?.call(local, null));
    // 日志带笔画**实际颜色**：主题切换后点一次框，就能判定颜色是"笔画里存的"
    // 还是"画笔按主题算的"（这是上一轮反复猜的那件事，用一条日志钉死）。
    final Object? st = c?.stroke;
    // 用 dynamic 读 color：本文件不该为一条日志去依赖墨水层的类型。
    String col = '-';
    if (st != null) {
      try {
        final Object? cc = (st as dynamic).color;
        col = cc is Color ? cc.toARGB32().toRadixString(16) : 'null';
      } catch (_) {
        col = '?';
      }
    }
    Log.instance.info('cap', c == null
        ? 'PICK-MISS p=${local.dx.toStringAsFixed(0)},${local.dy.toStringAsFixed(0)}'
        : 'PICK-HIT p=${local.dx.toStringAsFixed(0)},${local.dy.toStringAsFixed(0)} '
            '${c.rect.width.round()}x${c.rect.height.round()} '
            'color=$col');
    if (c == null) return;
    // 插图选中走这条（识别器零距点击）：与 gateUp / 平移收尾共用同一份节律 ——
    // 第一下记基线并照常选中，第二下 ≤500ms/20px 命中即开看图窗。少接一处，
    // 「双击不弹」就会只在某一条路复现（用户报的现象本来就是随路不同）。
    if (c.stroke is ImageRectSource && _imageTapRhythm(local, null)) return;
    _selectInflight = true;
    unawaited(_showCard(c.rect, src: c.stroke));
  }

  /// **探针**：这一层对某个全局点的判定摘要（宿主 gate 按下时打日志用）。
  String _probeLine(Offset global) {
    final RenderBox? b = context.findRenderObject() as RenderBox?;
    if (b == null) return 'noBox';
    final Offset local = b.globalToLocal(global);
    final Rect? inRect = widget.blankIn;
    final bool inPaper = inRect == null || inRect.contains(local);
    final bool? blank = widget.blankAt?.call(local);
    return '[${widget.debugSlot ?? '?'}] en=${widget.enabled} dir=${widget.direct} inPaper=$inPaper '
        'blank=$blank pend=${_pending != null} '
        'local=${local.dx.toStringAsFixed(0)},${local.dy.toStringAsFixed(0)}';
  }

    void _dismissIfOutside(Offset global) {
    final Rect? p = _pending;
    if (p == null) return;
    final RenderBox? b = context.findRenderObject() as RenderBox?;
    if (b == null) return;
    final Offset local = b.globalToLocal(global);
    if (_gripAt(local) != null) return; // 角/边：留给微调
    // 把手在框外（框底下 14pt 起）：这里必须单独放行，否则「按住把手」会被当成
    // 「点了别处」把框连同 _pendingSrc 一起清掉 —— 蓝框闪一下消失、图片拖完不
    // 落位（源没了）都是这一条造成的（用户 2026-11-06 第 2、3 点）。
    if (_handleHit(local) != null) return;
    if (_handleMove || _moveImage || _manualDrag) return; // 这一次按下已经被接手了
    if (p.inflate(_cornerTol).contains(local)) return; // 框内：留给拖选/新框

    _dropPending();
  }

  bool _pendingContains(Offset global) {
    final Rect? p = _pending;
    if (p == null) return false;
    final RenderBox? b = context.findRenderObject() as RenderBox?;
    if (b == null) return false;
    return p.contains(b.globalToLocal(global));
  }

  /// 没上膛 = 选字模式（只有 PDF 会传 onSelectStart）。见 [_selecting]。
  bool get _selectMode {
    if (widget.direct) return false; // 矩形工具拖的是框，不是字
    if (widget.onSelectStart == null) return false;
    final PagedHoldGate? g = widget.holdGate;
    return g != null && !g.armed;
  }

  /// 这一次按下归手柄（宿主说别管）：整串手势本层一律不接 —— 不选字，也不起框。
  /// 注意不能把它塞进 [_selectMode]：那边 false 的含义是「上膛了，画框」。
  bool get _blocked => widget.selectBlocked?.call() == true;

  /// 这一串按下事件里，拖拽已经转成「选字」（不再起框）。
  bool _selecting = false;

  /// 本层局部 → 全局：pdfrx 的选字手势要全局坐标。
  Offset _toGlobal(Offset local) {
    final RenderBox? b = context.findRenderObject() as RenderBox?;
    if (b == null || !b.attached) return local;
    return b.localToGlobal(local);
  }

  /// 选字起点吸附（宿主按字表算），把空白/行间按下吸到最近的字符上。
  Offset _snapLocal(Offset local) => widget.snapSelectAt?.call(local) ?? local;

  void _dropPending() {
    _translateCrop?.cancel();
    widget.actions.rectPreview?.call(null, null);
    // **闪烁取证**（用户 2026-11-06：『蓝框因为手柄被选中闪烁一下』）：
    // 蓝框只会因为这一处被清成 null —— 哪条路清的、从哪儿调进来的，
    // 一次复现就能看出来（之前猜了两轮都是错的方向）。
    if (_pending != null) {
      final List<String> fr = StackTrace.current.toString().split('\n');
      Log.instance.info('cap',
          'PEND-DROP ' + _pending!.width.round().toString() + 'x' +
              _pending!.height.round().toString() +
              ' src=' + (_pendingSrc?.runtimeType.toString() ?? '-') +
              ' drag=' + (_handleMove || _moveImage || _manualDrag).toString() +
              ' at=' + fr.skip(1).take(2).join(' | '));
    }
    _manualDrag = false;
    _moveImage = false;
    _moveFrom = null;
    _moveStartRect = null;
    _downPointer = null;
    _dismissCard();
    setState(() {
      _pending = null;
      _pendingPng = null;
      _pendingSrc = null;
    });
  }

  /// 这一下按下被 pin 吞掉（松开时什么都不做）。
  bool _pinSwallow = false;

  void _start(Offset p) {
    if (_blocked) return;
    if (_manualDrag || _moveImage || _handleMove) return; // 手动通道已经在画/在移这一个框
    // **书内图：任何拖动都不许**（用户 2026-11-25：「不是框还跟着走，是那个选中
    // 态的框跟着走」）。
    //
    // 必须放在**最前面**：早先它在 `grip != null` 分支**之后** ⟹ 角点/边点抓手
    // 先命中 ⟹ 进入 `_resizeCorner` 缩放 ⟹ 选中态蓝框跟着手走（笔记本身不动，
    // 因为 `nativeImageGeometryWriteAllowed` 挡住了写回）。
    if (_frozenGlobal) return;
    // 角点按**按下点**判（识别器可能在指针已经移动后才接手，那时 p 已不是
    // 按下位置；拿 p 判角会挑到别的角，固定点当场错位）。
    final int? grip = _pendingGrip ?? _gripAt(_downPos ?? p) ?? _gripAt(p);
    _pendingGrip = null;
    if (grip != null) {
      final Rect? cur = _pending;
      setState(() {
        _resizeCorner = grip;
        // 锚只对角有意义（对角固定）；边每帧从当前矩形取三条固定边。
        _resizeAnchor =
            (cur != null && grip <= 3) ? _oppositeCorner(cur, grip) : null;
        _resizeOrigin = cur;
        _anchor = null;
        _live = null;
      });
      _dismissCard(); // 微调中不挂浮窗，松手后重开
      return;
    }
    // 没上膛 = 选字模式：一个框都不起（位移超过门槛后再转成拖选，见 _update）。
    if (_selectMode) return;
    // **书内图：不许起新框**（用户 2026-11-25：「我让你直接禁用掉这个，只显示
    // 但是不能拖动不就得了？」）。
    //
    // 判据**不依赖命中**（`_imageUnder` 依赖 `rect:` 行与当前排版一致，实测会
    // 差 24pt 而漏判）。这里直接问宿主「这一点是不是落在某个书内图框里」——
    // 用的是**画框的同一份数据**（`_captureBoxesFor`），不会漂。

    // **只有开新框才撤旧框**（用户裁定：蓝框单选态）。拖角点走上面的
    // corner 分支直接 return，绝不能删掉正在调的那个框 —— 那正是
    // 「角点拖不动」的根因（一按就把它自己清掉了）。
    PagedCaptureLayer.dropPendings();
    final Offset a0 = _clampToPage(p);
    setState(() {
      _anchor = a0;
      _live = Rect.fromLTWH(a0.dx, a0.dy, 0, 0);
      _dismissCard();
      _pending = null;
      _pendingPng = null;
    });
  }

  /// 矩形**四个方向都能拉**：锚点单独存，矩形 = fromPoints(锚, 当前)。
  /// 上一版拿 r0.left/r0.top 当 right/bottom 的基准，往回拖就塌成一条 ——
  /// 用户报的「只能从左往右从上往下」就是这个。
  void _update(Offset p) {
    if (_blocked) return;
    if (_manualDrag || _moveImage || _handleMove) return; // 同上：手动通道负责，识别器让路
    // **书内图：任何移动都不跟**（用户 2026-11-25：「不是框还跟着走，是那个选中
    // 态的框跟着走」）。
    if (_frozenGlobal) return;
    if (_selecting) {
      widget.onSelectUpdate?.call(_toGlobal(_snapLocal(p)));
      return;
    }
    if (_selectMode) {
      final Offset origin = _downPos ?? p;
      // 门槛内的小手抖不算：仍按「按住」处理（圈继续走，够了就起框）。
      if ((p - origin).distance <= CapturePanRecognizer.holdSlop) return;
      _selecting = true;
      // 进入文本选中：按住表收摊（用户裁定：选中了就别再计时、别再画圈）。
      widget.holdGate?.takenByOther();
      widget.onSelectStart?.call(_toGlobal(_snapLocal(origin)));
      widget.onSelectUpdate?.call(_toGlobal(_snapLocal(p)));
      return;
    }
    // 按下那一刻还没上膛（_start 直接返回了），指针一直没动、表走满了 ⟹
    // 这里是「按住够久之后的第一下移动」，补一次起框（起点仍用按下点）。
    if (_anchor == null && _resizeCorner == null && _downPos != null) {
      _start(_downPos!);
      if (_anchor == null) return; // 命中角点（微调）或仍不让起框
    }
    final int? rc = _resizeCorner;
    if (rc != null) {
      if (rc >= 4) {
        // 边：只动那一条边（对角固定那套只对角有意义）。
        final Rect? pend0 = _pending;
        if (pend0 == null) return;
        setState(() => _pending = _edgeRect(pend0, rc, _clampToPage(p)));
        _previewLive();
        return;
      }
      final Offset? fix = _resizeAnchor;
      final Rect? origin = _resizeOrigin;
      if (_pending == null || fix == null) return;
      final Offset q = _clampToPage(p);
      if (origin != null && origin.width > 0.5 && origin.height > 0.5) {
        setState(() {
          _pending = _cornerRect(origin, fix, q);
          _resizeCorner = _cornerFromAnchor(fix, q);
        });
      } else {
        setState(() {
          _pending = Rect.fromPoints(fix, q);
          // 换位：指针越过固定角 ⟹ 被拖的就是另一个角（抓手交替，不塌线）。
          _resizeCorner = _cornerFromAnchor(fix, q);
        });
      }
      _previewLive();
      return;
    }
    final Offset? a = _anchor;
    if (a == null) return;
    // 新框同样夹在纸内：拖出页面也不许（用户裁定）。
    setState(() => _live = Rect.fromPoints(a, _clampToPage(p)));
  }

  void _finish(Offset p) {
    if (_blocked) return;
    if (_manualDrag || _moveImage || _handleMove) return; // 收尾由 _onUp 做，识别器让路
    if (_selecting) {
      _selecting = false;
      widget.onSelectEnd?.call(_toGlobal(_snapLocal(p)));
      if (_anchor != null || _live != null) {
        setState(() {
          _anchor = null;
          _live = null;
        });
      }
      return;
    }
    if (_resizeCorner != null) {
      // 手快的一把可能只来 start+end（中间没有 update）：松手这一下先落位。
      final int? rcNow = _resizeCorner;
      final Offset? fix = _resizeAnchor;
      if (rcNow != null && rcNow >= 4) {
        final Rect? pend0 = _pending;
        if (pend0 != null) {
          setState(() => _pending = _edgeRect(pend0, rcNow, _clampToPage(p)));
        }
      } else if (fix != null) {
        final Offset q = _clampToPage(p);
        final Rect? org = _resizeOrigin;
        setState(() {
          // 松手这一下也要**等比**：否则拖的时候等比、抬手一瞬跳成自由几何。
          _pending = org == null
              ? Rect.fromPoints(fix, q)
              : _cornerRect(org, fix, q);
          _resizeCorner = _cornerFromAnchor(fix, q);
        });
      }
      final Rect? pend = _pending;
      final Rect? origin = _resizeOrigin;
      final bool degenerate =
          pend == null || pend.width < 6 || pend.height < 6;
      setState(() {
        _resizeCorner = null;
        _resizeAnchor = null;
        _resizeOrigin = null;
        // 拖成一条线 = 没调（还原按下前的框），不提交也不留残框。
        if (degenerate && origin != null) _pending = origin;
      });
      final Rect? after = _pending;
      // 调整过 → **重新裁**（浮窗与后续动作都用新图）。
      if (!degenerate && after != null) unawaited(_showResizeCommit(after));
      return;
    }
    final Offset? a = _anchor;
    final Rect? r = _live;
    setState(() {
      _anchor = null;
      _live = null;
    });
    if (a == null || r == null) return;
    if (r.width < 6 && r.height < 6) {
      // 纯点按：不当截图 —— 但可能是「点击选中留痕框」（框内空白按下被
      // 本层认领时 _onUp 因 _anchor 竞态不可靠，这里补同一入口）。
      _trySelectAt(p);
      return;
    }
    if (widget.direct) {
      unawaited(_directCapture(r));
      return;
    }
    // 探针：上膛之后拖出面积了，本该弹浮窗。缺这一条就是「呼不出蓝框」。
    Log.instance.info('cap', 'BOX live=' + r.width.round().toString() + 'x' +
        r.height.round().toString() + ' a=' + a.dx.toStringAsFixed(0) + ',' +
        a.dy.toStringAsFixed(0));
    unawaited(_showCard(r));
  }

  /// **crop 结果缓存**（用户 2026-11-25：「这个图片的浮窗工具栏弹出怎么这么慢
  /// 啊？」）。
  ///
  /// 键 = 页号 + 矩形（两位小数）。只留最近 12 条（截图 1.5MB 级）。
  final Map<String, Uint8List> _cropCache = <String, Uint8List>{};

  /// 浮窗里点删除（图片选中态）：动作归宿主（一步撤销），本层只退场。
  void _deleteSelectedImage() {
    final Object? src = _pendingSrc;
    if (src is! ImageRectSource) return;
    widget.actions.deleteImage?.call(src.token);
    _dropPending();
  }

  void _dismissCard() {
    _card?.remove();
    _card = null;
    _cardRectGlobal = null;
  }

  /// 矩形工具模式：截图 → 直接进笔记栏 + 留矩形框，不弹浮窗。
  Future<void> _directCapture(Rect local) async {
    final Uint8List? png = await widget.actions.crop(local);
    if (png == null || !mounted) return;
    // 顺序：先 leaveRect（宿主记下新笔画），再 addNote（把笔画↔笔记配对）。
    widget.actions.leaveRect?.call(local, null);
    widget.actions.addNote(png, null);
  }

  /// 浮窗按钮的统一出口：先留矩形痕（笔画），再执行动作，蓝框退场 ——
  /// 留痕笔画接管了它的视觉，同一矩形不出现两份。
  void _runCardAction(void Function(Uint8List png, Object? replaced) act,
      Uint8List png, Rect local, bool commits) {
    // **只有「加入笔记栏」才提交留痕框**（用户裁定 2026-11-04）：
    //   按钮1 = 加入笔记栏 ⟹ 留痕框落纸 + 建/更新笔记；
    //   按钮2 = 仅复制图片  ⟹ **不留框、不进笔记栏**（留着框会让人以为已入栏，
    //           而且点它什么也不做，是个死框）；
    //   按钮3 = OCR ⟹ 同「仅复制」，不留框。
    // **不能用 identical**：actions 每次重建都是新闭包，identical 恒为 false
    // ⟹ leaveRect 永不执行 ⟹ 加入笔记栏之后纸上没有留痕框（用户实测「无痕迹」）。
    final bool joinsNotes = commits;
    if (joinsNotes) {
      // 选中态（_pendingSrc 非空）：leaveRect 走「替换旧笔画」——动作端拿
      // replaced=旧笔画 更新**原笔记**；新截图 replaced=null = 新增。
      widget.actions.leaveRect?.call(local, _pendingSrc);
    }
    final Object? replaced = _pendingSrc;
    act(png, replaced);
    _dropPending();
  }

  /// 仅复制/OCR：不提交留痕框（清掉选中态里的源笔画引用，避免下次误替换）。
  void _dropWithoutTrace() {
    _pendingSrc = null;
    _dropPending();
  }

  /// 拖角点结束：重裁 + **已有笔记就直接落成更新**（用户裁定 2026-11-04）。
  ///
  /// 与高亮手柄拖拽完全同语义：调完几何，笔记跟着变，不需要再点浮窗里的按钮。
  /// 只在 `_pendingSrc != null`（这条框是已存在的留痕框）时自动落账 —— 新拉的
  /// 框还没有笔记，保持原样等用户点按钮。
  /// [from] = 拖动开始时的矩形。必须显式传：调用处已经把
  /// _handleStart 清成 null，靠它回溯只能退化成 local ⇩ from == to
  /// ⇩ 宿主判「没动」⇩ 图松手弹回原位。
  Future<void> _showResizeCommit(Rect local,
      {bool translate = false, Rect? from}) async {
    final Object? src = _pendingSrc;
    // **先写笔记、再撤预览**（用户 2026-11-07：松手瞬间闪一个错误尺寸）。
    // 撤预览之后纸上的框就只剩笔记里那条 rect 可画；笔记没写进去的那一帧
    // 画出来的就是旧尺寸。宿主侧这一步是同步 setState，同帧无空窗。
    if (src != null && src is! ImageRectSource) {
      widget.actions.updateBoxRect?.call(src, local);
    }
    widget.actions.rectPreview?.call(null, null);
    // 记一行：收尾把「有没有源」交给了哪条路（图片 / 留痕框 / 新框）。
    // 用户报「拖完蓝框挪了、图片没动」时，这一行 + 有没有 IMG resize-commit
    // 就能分清是『源丢了』还是『提交了但宿主没落账』。
    Log.instance.info('cap',
        'COMMIT src=' +
            (src == null
                ? '-'
                : src is ImageRectSource
                    ? 'image'
                    : src.runtimeType.toString()) +
            ' ${local.width.round()}x${local.height.round()}');
    // 缩放/边拖会改变**截到的内容**，必须重裁；只有「把手纯平移 + 还没落成
    // 笔记的新框」（src == null，内容就是同一块页面）才复用旧图，
    // 否则每拖一次都重裁一遍，画面会闪一下（用户报『点击瞬间消失又出现』）。
    // 图片源：拖角/边/把手都是「改这张图的几何」，一步撤销在宿主端。
    if (src is ImageRectSource) {
      Log.instance.info('cap',
          (translate ? 'IMG move-commit ' : 'IMG resize-commit ') +
              local.width.round().toString() + 'x' +
              local.height.round().toString());
      // 把手/平移改的是位置，落一步「移动」；角/边改的是几何，落一步「缩放」。
      if (translate) {
        widget.actions.commitImageMove?.call(src.token, from ?? local, local);
      } else {
        widget.actions.commitImageResize?.call(src.token, local);
      }
      if (mounted) setState(() => _pendingSrc = src);
      return;
    }
    // 已落成笔记的框（src 非空）不走这条免裁剪的快捷路：平移同样改变了截到的
    // 页面区域，必须重裁并**改写原笔记**（用户 2026-11-07：「原本的框根本没动
    // 地方」—— 当年这条分支直接 return，笔记的 rect: 永远停在原处）。
    if (translate && src == null) {
      // **无源的框（新拉的、或还没落成笔记的）纯平移：内容跟着位置变，
      // 必须在新位置重裁 —— 复用旧图会让卡片缩略图停在原地、落成的笔记
      // 截错区域。但也不能立刻裁：抬手瞬间把卡图清空再塞回来就是用户报的
      // 「蓝框闪烁」。稍等 180ms，框已经停稳，一次裁完、卡片只出现一次。
      _translateCrop?.cancel();
      _translateCrop = Timer(const Duration(milliseconds: 180), () {
        if (!mounted || !identical(_pending, local)) return;
        unawaited(_showCard(local));
      });
      return;
    }
    await _showCard(local);
    if (src == null) return; // 新框：不自动落账
    final Uint8List? png = _pendingPng;
    if (png == null) return;
    // **顺序照高亮手柄那份来**：先把框落成新几何（替换旧笔画），再更新笔记。
    // 早先只 addNote 不 leaveRect ⟹ 笔记换了图、**纸上的框还停在原处**
    // （用户实测「矩形框本身根本没跟着动」）。
    final Object? next = widget.actions.leaveRect?.call(local, src);
    _pendingSrc = next;
    widget.actions.addNote?.call(png, next ?? src);
  }

  Future<void> _showCard(Rect local, {Object? src, Uint8List? keepPng}) async {
    if (src is ImageRectSource) widget.actions.onImageSelect?.call(src.token, local);
    final Object? s2 = src;
    if (s2 is CaptureBoxRef && s2.noteId != null) {
      widget.actions.onNoteSelect?.call(s2.noteId!, local);
    }
    // **这里绝不能 dropPendings()**：拖角点会走 _showCard 重裁，一撤就把正在
    // 调整的那个框删掉（角点一按就消失、更新笔记也失效）。单选态的去重已经
    // 由 _start（开新框）负责。
    // 蓝框**先立即挂出**（选中/截图的即时反馈），crop 出图是异步的 ——
    // 等它才画框就是用户报的「有时延迟」主因。
    setState(() {
      _pending = local;
      // 旧图先留着：清空再塞回就是卡图闪一下（用户报『消失又出现』）。
      _pendingSrc = src;
    });
    // 蓝框出现 = 文本选中退场（互斥）。
    widget.actions.onBoxShown?.call();
    final Stopwatch sw = Stopwatch()..start();
    // 选中插图时浮窗预览 = 原图字节（重截页面会把纸上的别的元素也截进去）；
    // 非图片走 crop（原路）。imageBytes 给 null 也回退 crop，行为不塌。
    final Object? cardSrc = _pendingSrc;
    // keepPng：只挪了位置、内容没变（拖把手/平移收尾）时复用旧图，
    // 不再重裁一遍页面 —— 否则每拖一次多一次 crop，卡图还会闪一下。
    // **crop 结果按「框的身份」缓存**（用户 2026-11-25：「你这个判据是啥啊这么
    // 复杂啊？你这么写判据多蠢啊」）。
    //
    // 日志实证：`CROP 287x389 src=true ms=513 / 375 / 362 / 328` —— 每次点同一个
    // 框都重截整页（`SHOT pdf 888x1205px bytes=1512437`，1.5MB）⟹ 浮窗要等
    // 300-500ms 才弹。
    //
    // 键用 `noteId`（框的稳定身份），不用矩形 —— 矩形每次点击可能差零点几 pt，
    // 拿它当键等于永远不命中。
    // **先弹浮窗，png 后补**（用户 2026-11-25：「A-A2」）。
    //
    // 日志实证：`CROP 287x389 src=true ms=513 / 375 / 362 / 328` —— 浮窗要等
    // crop 完成才弹，所以有 300-500ms 迟滞。但浮窗的**按钮**不依赖 png，
    // 只有**预览图**依赖 ⟹ 先弹按钮，图后补。
    //
    // png 还没到时点「加入笔记栏」：`_CaptureCardOverlay` 内部等（A2）。
    final String? ck = cardSrc is CaptureBoxRef ? cardSrc.noteId : null;
    final Uint8List? cached = keepPng ?? (ck == null ? null : _cropCache[ck]);
    if (cached != null) {
      _selectInflight = false;
      Log.instance.info('cap',
          'CROP-HIT ${local.width.round()}x${local.height.round()} ms=' +
              sw.elapsedMilliseconds.toString());
      if (!mounted) return;
      if (!identical(_pending, local)) return;
      setState(() => _pendingPng = cached);
      _showCardFor(local, cached);
      return;
    }
    // 没缓存：**先把浮窗弹出来**（png 传 null，卡片内部显示占位），
    // 再异步 crop，完成后补图。
    _pendingPng = null;
    _showCardFor(local, null);
    final Uint8List? png = cardSrc is ImageRectSource
        ? (widget.actions.imageBytes?.call(cardSrc.token) ??
            await widget.actions.crop(local))
        : await widget.actions.crop(local);
    _selectInflight = false;
    Log.instance.info('cap',
        'CROP ${local.width.round()}x${local.height.round()} src=${src != null} ms=' +
            sw.elapsedMilliseconds.toString());
    if (!mounted) return;
    if (png != null && ck != null && !_cropCache.containsKey(ck)) {
      if (_cropCache.length >= 12) _cropCache.remove(_cropCache.keys.first);
      _cropCache[ck] = png;
    }
    if (!identical(_pending, local)) return;
    setState(() => _pendingPng = png);
    // 图到了：让卡片重建（`_card` 的 builder 读 `_pendingPng`）。
    _card?.markNeedsBuild();
  }

  /// 把浮窗钉到矩形旁（png 已有；重开时不再裁）。
  void _showCardFor(Rect local, Uint8List? png) {
    if (!mounted) return;
    // **png 可空**（用户 2026-11-25：「A-A2」）：先弹按钮，图后补。
    // 卡片内部对 png == null 显示占位；点「加入笔记栏」时内部等图。
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final Offset topLeft = box.localToGlobal(local.topLeft);
    final Offset br = box.localToGlobal(local.bottomRight);
    final Size sz = Size(br.dx - topLeft.dx, br.dy - topLeft.dy);
    _dismissCard();
    _cardRectGlobal = Rect.fromLTWH(topLeft.dx, topLeft.dy, sz.width, sz.height);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (BuildContext ctx) => _CaptureCardOverlay(
        source: _pendingSrc,
        anchorTopLeft: topLeft,
        anchorSize: sz,
        png: png,
        // **png 还没到时点按钮就等它**（用户 2026-11-25：「A-A2」）。
        waitPng: () async {
          // 等 `_pendingPng` 到位（`_showCard` 的 crop 完成后会 setState）。
          for (int i = 0; i < 100; i++) {
            if (!identical(_card, entry) || !identical(_pending, local)) return null;
            final Uint8List? p = _pendingPng;
            if (p != null) return p;
            await Future<void>.delayed(const Duration(milliseconds: 50));
            if (!mounted) return null;
          }
          return null;
        },
        actions: widget.actions,
        localRect: local,
        onAction: (act, data, rect, commits) {
          if (mounted && identical(_card, entry) && identical(_pending, local)) {
            _runCardAction(act, data, rect, commits);
          }
        },
        imageSelected: _pendingSrc is ImageRectSource,
        // **书内图笔记选中**（用户 2026-11-25：「给我在图片选中的浮窗按钮的最右边
        // 加一个删除此图片笔记的功能（笔记栏和这个图片文件都删除）」）。
        // **有笔记 id ⟹ 显示删除按钮**（用户 2026-11-25：「只有进入选中态还没
        // 落下笔记的时候不显示这个删除按键，其余情况下都显示」）。
        hasNote: switch (_pendingSrc) {
          final CaptureBoxRef b => b.noteId != null,
          _ => false,
        },
        onDeleteImage: _deleteSelectedImage,
        onDeleteNote: _deleteSelectedNote,
        panel: widget.cardPanel,
        line: widget.cardLine,
        ink: widget.cardInk,

      ),
    );
    if (PagedCaptureLayer._cardsSuspended) return; // 挂起期：只留状态，不插 Overlay
    _card = entry;
    Overlay.of(context).insert(entry);
  }

  @override
  Widget build(BuildContext context) {
    // 矩形工具激活 = 直接截图模式：给**十字光标**（用户裁定：没光标很难
    // 定位起框点）。默认阅读态不改光标（工字形归选择层、箭头归空白）。
    final String? key = widget.tapKey;
    if (key != null && !widget.enabled) {
      // 工具切到笔/橡皮：旧注册必须摘除，否则笔模式下矩形上仍显箭头、
      // 点击仍会选中（capture 已停用）。
      PagedCaptureLayer.tapHandlers.remove(key);
      PagedCaptureLayer.rectAtHandlers.remove(key);
      PagedCaptureLayer.gripHandlers.remove(key);
    }
    if (key != null && widget.enabled) {
      PagedCaptureLayer.tapHandlers[key] = (Offset global) {
        final RenderBox? b = context.findRenderObject() as RenderBox?;
        if (b == null) return false;
        return gateUp(b.globalToLocal(global));
      };
      PagedCaptureLayer.gripHandlers[key] = (Offset global) {
        final RenderBox? b = context.findRenderObject() as RenderBox?;
        if (b == null || !b.hasSize) return false;
        return _gripClaimLocal(b.globalToLocal(global));
      };
      PagedCaptureLayer.rectAtHandlers[key] = (Offset global) {
        if (widget.direct) return false; // 十字模式没有留痕框可选
        final RenderBox? b = context.findRenderObject() as RenderBox?;
        if (b == null) return false;
        return widget.actions.pickRect?.call(b.globalToLocal(global), _pendingSrc) != null;
      };
    }
    final Widget core = Listener(
      onPointerSignal: widget.onSignal,
      onPointerDown: widget.enabled ? _onDown : null,
      onPointerMove: widget.enabled ? _onPointerMoveListen : null,
      onPointerUp: widget.enabled ? _onUp : null,
      child: RawGestureDetector(
        behavior: HitTestBehavior.deferToChild,
        gestures: <Type, GestureRecognizerFactory>{
          CapturePanRecognizer: GestureRecognizerFactoryWithHandlers<CapturePanRecognizer>(
            () => CapturePanRecognizer(devices: PagedCaptureLayer.captureDevices),
            (CapturePanRecognizer r) {
              // 不能用级联 `..claims = (Offset p) => …`：箭头体延伸到语句尾，
              // 会把后面的级联吞进 lambda（实测报 bool 没这 setter）。
              r.claims = _claims;
              r.holdGate = widget.holdGate;
              r.onYield = _cancelHold;
              r.forwardWhenUnarmed = widget.onSelectStart != null;
              r.onStartLocal = _start;
              r.onUpdateLocal = _update;
              r.onEndLocal = _finish;
            },
          ),
        },
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: CustomPaint(
                painter: _CapturePainter(
                  live: _live,
                  claims: widget.enabled ? _claims : null,
                  border: widget.borderColor,
                  fill: widget.fillColor,
                ),
              ),
            ),
            // 惰性蓝框：只画不接指针（点框/点框外由 _onDown 旁听处理）。
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _PendingPainter(
                    rect: _pending,
                    border: widget.borderColor,
                    fill: widget.fillColor,
                    handleRect: _handleRect(),
                    frameVisible: !_moveImage,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    // 光标（用户裁定 2026-11-04）：
    //   · 矩形工具激活 → 十字（没光标难定位起框点）；
    //   · 悬停在惰性蓝框的角点/边框上 → **抓取手形**（暗示能拖着调）；
    //   · 其余 → defer（让下面的工字形/箭头按判据决定）。
    //
    // MouseRegion 必须 opaque:false：opaque 会把命中吞掉 ⟹ 下层的选择层收不到
    // 指针 ⟹ 文字拖选整块失效。本层只在「自己命中」的地方改光标。
    final MouseCursor cur = widget.direct
        ? SystemMouseCursors.precise
        // **move 而不是 grab**：SystemMouseCursors.grab 在 Windows 上没有映射
        // （flutter 源码只给了 macOS: openHandCursor），未支持的光标回退 basic
        // —— 这就是「改了代码光标却纹丝不动」的真身。高亮手柄用的是 move
        // （Windows: IDC_SIZEALL），复用同一逻辑 = 同一个光标。
        : (_hoverGrip != null
            ? _gripCursor(_hoverGrip!)
            : (_grabCursor ? SystemMouseCursors.move : MouseCursor.defer));
    return MouseRegion(
      opaque: false,
      cursor: cur,
      onHover: widget.direct
          ? null
          : (PointerHoverEvent e) {
              final Rect? pend = _pending;
              _hoverGrip = pend == null ? null : _gripAt(e.localPosition);
              // 柄的命中区比画的稍宽（左右 +10、下 +10）：光标变成 move 就说明
              // 「这一按会整体移动」—— 用户靠它确认有没有对上（难选中报过三次）。
              final bool overHandle = _handleHit(e.localPosition) != null;
              final bool now = _hoverGrip != null ||
                  overHandle ||
                  (pend != null && _borderHit(pend, e.localPosition));
              // 取证：本层的 MouseRegion 是否真的被命中调用（现象在屏幕上，
              // 依据必须在日志里 —— AGENTS §6）。
              if (now != _grabCursor || _hoverCount++ % 40 == 0) {
                Log.instance.info('cap',
                    'LAYER-HOVER now=$now pend=${pend != null} n=$_hoverCount');
              }
              if (now != _grabCursor) setState(() => _grabCursor = now);
            },
      child: core,
    );
  }
}

class _CapturePainter extends CustomPainter {
  _CapturePainter({required this.live, required this.claims, required this.border, required this.fill});

  final Rect? live;
  final bool Function(Offset p)? claims;
  final Color border;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect? r = live;
    if (r == null) return;
    canvas.drawRect(r, Paint()..color = fill);
    canvas.drawRect(r, Paint()..color = border..style = PaintingStyle.stroke..strokeWidth = 1.5);
  }

  /// 空白才算命中。**必须显式返回 false**：返回 null 会被 RenderCustomPaint
  /// 当成「默认命中」（rendering/custom_paint.dart:569 的 `?? true`），照样挡路。
  @override
  bool? hitTest(Offset position) => claims?.call(position) ?? false;

  @override
  bool shouldRepaint(covariant _CapturePainter old) => old.live != live || old.claims != claims;
}

/// 真 pan：拉矩形（公开：EPUB/PDF 两条路注册同一个类，一套语义）。
class CapturePanRecognizer extends PanGestureRecognizer {
  CapturePanRecognizer({Set<PointerDeviceKind>? devices}) {
    supportedDevices = devices;
    // 父类把 onStart/onUpdate/onEnd/onCancel 定义成**字段**，只能赋值不能覆写。
    onStart = (DragStartDetails d) {
      last = d.localPosition;
      onStartLocal?.call(d.localPosition);
    };
    onUpdate = (DragUpdateDetails d) {
      last = d.localPosition;
      onUpdateLocal?.call(d.localPosition);
    };
    onEnd = (DragEndDetails _) => onEndLocal?.call(last);
    onCancel = () => onEndLocal?.call(last);
  }

  bool Function(Offset localDown)? claims;
  void Function(Offset local)? onStartLocal;
  void Function(Offset local)? onUpdateLocal;
  void Function(Offset local)? onEndLocal;

  /// 按住门槛（用户裁定 2026-11-05 二次修正）：没上膛时**不接手势**（按住途中
  /// 的手抖不算拖动，零距离接受会把手抖判成起框）；一旦越过 [_holdSlop] 就让位
  /// —— 退出竞技场，这一串事件归选择层（EPUB）或 pdfrx 页层 pan（PDF）去选字。
  PagedHoldGate? holdGate;

  /// 让位门槛与「点击 vs 拖动」同一个数（[_PagedCaptureLayerState._tapSlop]）。
  static const double holdSlop = 6.0;

  /// 鼠标/笔的门槛宽一倍：按住等表的那几百毫秒里手抖 7px 很常见，用触摸的 6px 会把
  /// 「本来打算按住起框」的人判成拖动（用户报「有时候呼不出蓝框」）；触摸保持 6px
  /// —— 手指滑动必须能立刻让位给选择层与滚动。
  static const double mouseHoldSlop = 12.0;

  void Function()? onYield;

  /// 没上膛时是否也接管这串事件（PDF：由本层把拖拽转手给 pdfrx 选字，
  /// 见 [_PagedCaptureLayerState._selectMode]）。false = 让位给别的识别器。
  bool forwardWhenUnarmed = false;

  Offset last = Offset.zero;

  @override
  void handleEvent(PointerEvent event) {
    final PagedHoldGate? g = holdGate;
    if (g != null && !forwardWhenUnarmed && event is PointerMoveEvent && !g.armed) {
      final bool fine = event.kind == PointerDeviceKind.mouse ||
          event.kind == PointerDeviceKind.stylus ||
          event.kind == PointerDeviceKind.invertedStylus;
      final double slop = fine ? mouseHoldSlop : holdSlop;
      final double d0 = (event.localPosition - g.origin).distance;
      if (d0 > slop) {
        // 探针（用户 2026-11-05「实在不行加探针」）：按住没走满就动了手 ⟹
        // 这一串事件让位给选字/滚动。不记下来就只能猜「是不是这一下抖的」。
        Log.instance.info('cap', 'HOLD yield d=' + d0.toStringAsFixed(1) +
            ' slop=' + slop.toStringAsFixed(0) +
            ' p=' + g.origin.dx.toStringAsFixed(0) + ',' +
            g.origin.dy.toStringAsFixed(0));
        resolve(GestureDisposition.rejected);
        stopTrackingPointer(event.pointer);
        onYield?.call();
        return;
      }
    }
    super.handleEvent(event);
  }

  /// 别的识别器赢了这一串事件（PDF 页层 pdfrx 的 pan、祖先 InteractiveViewer
  /// 的 scale）：按住表立刻收摊 —— 用户裁定「进入文本选中就不要再计时和画圈」。
  @override
  void rejectGesture(int pointer) {
    // 探针：别的识别器（pdfrx 页层 pan / 选择层 / IV）赢了这一串 ⟹ 蓝框不会出。
    final PagedHoldGate? g = holdGate;
    Log.instance.info('cap', 'HOLD rejected by-other armed=' +
        (g?.armed.toString() ?? '-') +
        ' progress=' + (g?.progress.value ?? 0).toStringAsFixed(2));
    onYield?.call();
    super.rejectGesture(pointer);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    last = event.localPosition;
    final bool Function(Offset)? ask = claims;
    if (ask == null || !ask(event.localPosition)) return;
    super.addAllowedPointer(event);
  }

  /// **零距离接管**：祖先的 ScaleGestureRecognizer 收到第一个 move 就 accept，
  /// 默认 pan slop 下本识别器永远慢一步（上一版就是这么失效的）。
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final PagedHoldGate? g = holdGate;
    if (g == null) return true;
    // 按住没走满之前：PDF 也要抢（抢来之后由 _update 转成选字，不抢就没人
    // 认这串事件）；EPUB 让位给选择层。
    return g.armed || forwardWhenUnarmed;
  }
}

/// 结果浮窗（照用户图1）：**只有三个图标按钮的一根白条**，不带图片预览。
/// 贴在选区旁，点卡外收起。样式跟 SelectionToolbar 同一套 token。
void _defaultNoDelete() {}

class _CaptureCardOverlay extends StatelessWidget {
  const _CaptureCardOverlay({
    this.source,
    required this.localRect,
    required this.onAction,
    this.imageSelected = false,
    this.hasNote = false,
    this.onDeleteImage = _defaultNoDelete,
    this.onDeleteNote = _defaultNoDelete,
    required this.anchorTopLeft,
    required this.anchorSize,
    required this.png,
    this.waitPng,
    required this.actions,
    required this.panel,
    required this.line,
    required this.ink,

  });

  /// 当前选中的源（置顶/弹出置顶这两个动作要它）。
  final Object? source;

  final Offset anchorTopLeft;
  final Size anchorSize;
  /// 预览图。**可空**（用户 2026-11-25：「A-A2」）：先弹按钮、图后补。
  final Uint8List? png;

  /// png 还没到时用它等（用户 2026-11-25：「A-A2」）。
  final Future<Uint8List?> Function()? waitPng;
  final Rect localRect;
  final void Function(void Function(Uint8List png, Object? replaced) act, Uint8List png, Rect local, bool commits) onAction;
  /// 当前选中的是**插图**（用户裁定 2026-11-07）：浮窗第一颗换成删除。
  final bool imageSelected;


  /// 这个框**已经落成笔记**（有 noteId）。
  ///
  /// 用户 2026-11-25：「只有进入选中态还没落下笔记的时候不显示这个删除按键，
  /// 其余情况下都显示」。
  final bool hasNote;
  final VoidCallback onDeleteImage;

  /// 删除**书内图笔记**（笔记栏那条 + 缩略图缓存）。
  final VoidCallback onDeleteNote;
  final CaptureActions actions;
  final Color panel;
  final Color line;
  final Color ink;


  static const double _h = 34;

  /// **png 还没到时先等**（用户 2026-11-25：「A-A2」）。
  ///
  /// 浮窗先弹（按钮不依赖 png），图后补；这期间点按钮就等图到了再执行。
  Future<void> _act(void Function(Uint8List png, Object? replaced) act,
      bool commits) async {
    Uint8List? p = png;
    if (p == null) {
      p = await waitPng?.call();
      if (p == null) return;
    }
    onAction(act, p, localRect, commits);
  }

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.of(context).size;
    const double w = 202; // 五个按钮（加置顶 / 弹出置顶）
    double x = anchorTopLeft.dx + anchorSize.width - w;
    // 框底下留出**把手**的位置（框外 3 + 14 + 命中扩 6 = 23）：浮窗压在
    // 把手上就等于把手不存在（第一次按下被浮窗吃掉）。
    // 框底下依次是：把手（间距 14 + 高 14 = 28）—— 浮窗必须落在它**下面**，
    // 否则按钮条压在柄上，柄就成了「看得见、点不到」。
    double y = anchorTopLeft.dy + anchorSize.height + 38;
    if (x + w > screen.width - 8) x = screen.width - 8 - w;
    if (x < 8) x = 8;
    if (y + _h > screen.height - 8) y = anchorTopLeft.dy - _h - 8;
    if (y < 8) y = 8;
    return Stack(
      children: <Widget>[
        // 背景**不许**再吃掉按下：此前是全屏 translucent GestureDetector，
        // 它把「第一次按下」整个吞掉 ⟹ 用户报『第一次没反应，第二次才成功』
        // （拖把手/拖角/拖图全都要按两次）。收起改由图层自己的 _onDown 负责
        // （按在框外 ⟹ _dropPending ⟹ _dismissCard，语义一模一样）。
        Positioned(
          left: x,
          top: y,
          child: GestureDetector(
            onTap: () {},
            child: Container(
              height: _h,
              decoration: BoxDecoration(
                color: panel,
                border: Border.all(color: line),
                borderRadius: BorderRadius.circular(8),
                boxShadow: <BoxShadow>[
                  BoxShadow(color: ink.withValues(alpha: 0.10), blurRadius: 10, offset: const Offset(0, 2)),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const SizedBox(width: 2),
                  imageSelected
                      ? _IconBtn(
                          icon: Icons.delete_outline,
                          tooltip: '删除这张图片',
                          ink: ink,
                          onTap: onDeleteImage,
                        )
                      : _IconBtn(
                          icon: Icons.note_add_outlined,
                          tooltip: '将此图片加入笔记栏',
                          ink: ink,
                          onTap: () => _act(actions.addNote, true),
                        ),
                  _IconBtn(
                    icon: Icons.copy_all_outlined,
                    tooltip: '复制此图片',
                    ink: ink,
                    onTap: () => _act(actions.copyImage, false),
                  ),
                  // 图1 的第三个是「OCR」字样 + 角括号：没有现成 icon，用文本画。
                  _OcrBtn(tooltip: '本机识别图片文字（OCR）', ink: ink,
                      onTap: () => _act(actions.ocr, false)),
                  // 用户 2026-11-11：置顶 / 弹出置顶放在 OCR 后面。
                  _IconBtn(
                    icon: Icons.push_pin_outlined,
                    tooltip: '置顶这张图片（原位，可撤销）',
                    ink: ink,
                    onTap: () => actions.pinTop?.call(source),
                  ),
                  _IconBtn(
                    icon: Icons.picture_in_picture_alt_outlined,
                    tooltip: '弹出置顶：单独开一个可拖动的小窗',
                    ink: ink,
                    onTap: () => actions.popTop?.call(source),
                  ),
                  // **删除此图片笔记**（用户 2026-11-25：「给我在图片选中的浮窗
                  // 按钮的最右边加一个删除此图片笔记的功能（笔记栏和这个图片
                  // 文件都删除）」）。
                  //
                  // 只对**书内图笔记**出现：它是书里排版的那张图，删的是
                  // 「这条笔记 + 它的缩略图缓存」，不是书里的图。
                  // **删除此图片笔记**（用户 2026-11-25：「只有进入选中态还没落下
                  // 笔记的时候不显示这个删除按键，其余情况下都显示」）。
                  //
                  // 判据用 `noteId != null`（硬事实），不用 `frozen` —— 那个依赖
                  // 命中判据，会时有时无。
                  if (hasNote)
                    _IconBtn(
                      icon: Icons.delete_forever_outlined,
                      tooltip: '删除此图片笔记（笔记栏和图片文件都删除）',
                      ink: ink,
                      onTap: onDeleteNote,
                    ),
                  const SizedBox(width: 2),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 惰性蓝框的画笔：淡填充 + 稍粗描边，与拖拽中的 live 框区分。
class _PendingPainter extends CustomPainter {
  _PendingPainter({
    required this.rect,
    required this.border,
    required this.fill,
    this.handleRect,
    this.frameVisible = true,
  });
  final Rect? rect;
  final Color border;
  final Color fill;

  /// 由 State 的 _handleRect() 递进来 —— 画的和命中的是**同一个矩形**，
  /// 不再各算一份（算两份就会出现「看见的柄点不到、点得到的地方没柄」）。
  final Rect? handleRect;

  /// false = 只画框和抓手之外的「不画整框」——拖动插图期间用（用户裁定
  /// 2026-11-07：图的移动不带蓝框，手上只有图）。
  final bool frameVisible;
  @override
  void paint(Canvas canvas, Size size) {
    final Rect? r = rect;
    if (r == null || !frameVisible) return;
    canvas.drawRect(r, Paint()..color = fill);
    canvas.drawRect(
      r,
      Paint()..color = border..style = PaintingStyle.stroke..strokeWidth = 1.5,
    );
    // 四角圆点：白芯 + 同色描边（用户裁定：支持拖拽细微调整）。
    final Paint core = Paint()..color = const Color(0xF2FFFFFF);
    final Paint ring = Paint()
      ..color = border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    for (final Offset c in <Offset>[r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
      // 角点放大（用户裁定 2026-11-04：圆要大一点、好抓）。
      canvas.drawCircle(c, 6.0, core);
      canvas.drawCircle(c, 6.0, ring);
    }
    // 四条边的中点：小方块（用户裁定 2026-11-06：边线负责非等比缩放，
    // 方块略小于角点圆点，作提示兼抓手）。
    // 与圆点同一套配色：**白芯 + 同色描边**（用户 2026-11-06：样式要统一）。
    final Paint sqFill = Paint()..color = const Color(0xF2FFFFFF);
    final Paint sqRing = Paint()
      ..color = border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    const double hw = 3.4; // 方块半边长（圆点半径 6，略小于它）
    for (final Offset m in <Offset>[
      Offset(r.center.dx, r.top),
      Offset(r.right, r.center.dy),
      Offset(r.center.dx, r.bottom),
      Offset(r.left, r.center.dy),
    ]) {
      final Rect box =
          Rect.fromCenter(center: m, width: hw * 2, height: hw * 2);
      canvas.drawRect(box, sqFill);
      canvas.drawRect(box, sqRing);
    }
    // 通用把手（框/图片同一个含义：拖它就是整体移动）。
    final Rect? hb = handleRect;
    if (hb != null) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(hb, const Radius.circular(7)),
          Paint()..color = border.withValues(alpha: 0.92));
      final Paint dot = Paint()..color = const Color(0xF2FFFFFF);
      for (int i = -1; i <= 1; i++) {
        canvas.drawCircle(
            Offset(hb.center.dx + i * 5.0, hb.center.dy), 1.6, dot);
      }
    }
  }

  /// 纯画不接指针：命中恒 false，绝不拦任何事件。
  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(covariant _PendingPainter old) => old.rect != rect;
}

class _OcrBtn extends StatelessWidget {
  const _OcrBtn({required this.tooltip, required this.ink, required this.onTap});
  final String tooltip;
  final Color ink;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        visualDensity: VisualDensity.compact,
        icon: Text('OCR', style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.5,
            color: ink.withValues(alpha: 0.85))),
      );
}
class _IconBtn extends StatelessWidget {
  const _IconBtn({required this.icon, required this.tooltip, required this.ink, required this.onTap});
  final IconData icon;
  final String tooltip;
  final Color ink;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(icon, size: 20, color: ink.withValues(alpha: 0.85)),
        tooltip: tooltip,
        onPressed: onTap,
        visualDensity: VisualDensity.compact,
      );
}

/// 按住计时圈：钉在按下的原点画一小段圆弧（与笔记栏嵌套圈同一外观语言：
/// 2px 描边、主题 accent、16px 直径）。走满之前一直转，走满后由 build 侧直接
/// 不画（v>=1 返回 shrink）——「进入蓝框模式」由光标/后续拖拽反馈，不再加动效。
/// 按住计时圈（宿主把它画在 Overlay 里，跟着光标走）。
class HoldRingPainter extends CustomPainter {
  HoldRingPainter({
    required this.origin,
    required this.value,
    required this.color,
  });

  final Offset origin;
  final double value;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const double r = 9;
    final Paint track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color.withValues(alpha: 0.22);
    final Paint arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawCircle(origin, r, track);
    canvas.drawArc(
      Rect.fromCircle(center: origin, radius: r),
      -math.pi / 2,
      2 * math.pi * value,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant HoldRingPainter old) =>
      old.value != value || old.origin != origin || old.color != color;
}
