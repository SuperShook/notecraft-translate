/// 书写台（实验台 v5）：侧键（barrel）+ tilt + band，全部复用正式链已有的判据。
///
/// 三件事：
/// 1. 上半区走**正式链那套**轮廓多边形（StrokeOptions 原样抄 pagedStrokeOptionsFor），
///    下半区走 band（沿中心线逐段量宽）。同一批点、同一条笔宽，只有画法不同。
/// 2. 侧键交给 reader/input/stylus_input_machine.dart：按住侧键=橡皮，抬起立刻回笔。
///    那份状态机代表「遵循驱动」的裁定，本文件不再自己解释物理按键。
/// 3. tilt / 方位来自 stylet（Flutter 引擎在 Windows 上不转发 PEN_MASK_TILT_X/Y）。
///    **没上报就是 null**，HUD 必须显示「未上报」而不是 0——两者含义完全不同。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:one_dollar_unistroke_recognizer/one_dollar_unistroke_recognizer.dart';
import 'package:flutter/services.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:stylet/stylet.dart';

import '../reader/input/stylus_input_machine.dart';
import '../reader/input/wintab_client.dart' as input;
import 'ink_pad_help.dart';
import 'ink_pad_store.dart' as store;

/// 是否用 stylet 插件取笔事件。
///
/// 关掉的理由（实测 A/B）：同一段 40 次连续改窗口大小的压力测试，
/// 开 stylet 的版本在 flutter_windows.dll+0x3c1ca 以 0xc0000005 退出，
/// 关掉的版本整段跑完仍 ALIVE；Windows 事件日志里用户此前的崩溃也都是
/// 同一个偏移。而 tilt 只在设备上报 PEN_MASK_TILT_X/Y 时才有，这台机器
/// HUD 两行都是「未上报」⟹ 插件给不了任何引擎没有的东西。
/// 结论：默认不加载 stylet，走纯 Flutter 指针事件。
/// stylet 提供 tilt / 方位 / 切向压（引擎的 Windows embedder 不填 tilt）。
/// widget 测试跑不到 stylet 插件，那里会临时置 false。
bool kUseStylet = true;

/// 笔输入通道（切换需要重启，和 Krita 的「数位板软件接口」一致）。
///
/// - windowsInk：走 stylet 插件。指针压力上限 **1024 级**（Windows Ink 的
///   POINTER_PEN_INFO.pressure 是 0..1024 的硬限制，不是驱动问题）。
/// - winTab：走 windows/runner/wintab_bridge.cpp。驱动原始精度，本机实测
///   **8191（8192 级）**、采样 200Hz、每包自带毫秒时间戳。
///
/// 注意：WinTab 只接管**压力 / 倾斜 / 时间戳**，落笔位置仍用 Flutter 的
/// PointerEvent —— WinTab 给的是设备坐标，换算屏幕坐标要读 LOGCONTEXT
/// 的 InExt/OutExt，而这种驱动的 LOGCONTEXT 只有 172 字节（Wintab 1.0），
/// 偏移和 1.4 版不同，硬算容易错位。压力才是我们真正缺的东西。
enum InkInputApi { windowsInk, winTab }

/// 当前通道。**默认 WinTab**（用户指定）：8192 级压力 + 毫秒时间戳，
/// 运行时探测已上线（压力字段自动定位 + 误锁自检），不再是实验开关。
/// brush_params.json 里存有 'inkApi' 时以存档为准。
InkInputApi kInkInputApi = InkInputApi.winTab;

/// 是否让 WinTab 接管落墨压力。
///
/// **保持 false 直到运行时探测上线**：桥里现在还硬编码着 PACKET 索引，
/// 换一块板子/换一个驱动版本就可能指到别的字段上 —— 那时压力会变成
/// 垃圾值，屏幕上就是「切到 WinTab 后完全不出墨」。
/// 开着它只用于观测（HUD 能看到原始 x/8191），落墨仍用 Ink 的 1024 级。
bool kWintabDrivesPressure = true;

/// 笔事件的毫秒时间戳（速度计算用）。
///
/// WinTab 桥每包自带 pkTime（驱动时基，200Hz 稳定）；Ink 模式退回
/// Stopwatch 单调毫秒。桥每次推 sample 时把值写进这里，落墨点取当前值。
int stylusClockMs = 0;

/// 五支笔的名义笔宽（屏幕 px），索引与 [kBrushNames] 对齐。
/// 每支笔的**名义宽**（屏幕 px）。可以随时改：HUD 的「笔刷参数」面板直接编辑。
/// 实际落墨宽 = 名义宽 × 「宽度」滑块（0.5~4.0）× 压力系数 × 收锋。
final List<double> kBaseWidth = <double>[1.6, 3.2, 2.2, 1.9, 7.0, 14.0, 9.0];
const List<String> kBrushNames = <String>[
  '圆珠笔',
  '软头笔',
  '铅笔',
  '钢笔',
  '毛笔',
  '荧光笔',
  '新毛笔',
];

/// 两端收锋长度（弧长 px）。0 = 钝头。
///
/// 早先按「整笔长度的 12%」算，长笔的收锋拖到几十像素、短笔整条就是根针，
/// 这就是「末端永远是尖的」的来源。收锋必须是**固定长度**，跟笔迹总长无关。
/// 每个区（上下半区）最多的笔数。到顶后不再新增，HUD 提示清空。
const int kMaxStrokesPerPane = 2000;

/// 收锋长度 = 名义笔宽 × 这个比例（硬笔 0 = 不收锋）。
///
/// 原来是固定像素 [0,0,8,10,6,0,14]，和笔宽无关：2.2px 的铅笔收锋 8px
/// 已经占自身长度的一半，而 14px 的荧光笔收锋 0 —— 同样一个「锥度」滑块，
/// 在不同笔上的实际效果完全不成比例。改成比例后，宽笔收锋长、窄笔收锋短，
/// 物理上才是同一件事（笔越宽，笔尖长度越长）。
final List<double> kTaperRatio = <double>[0.0, 0.0, 0.35, 0.50, 0.60, 0.0, 0.60];

/// 任何笔、任何压感下的最小可见半宽（px）。直径 = 2 倍。
///
/// 原来夹 0.25px：轻压时半径算出 0.7px 勉强可见，再轻一点就掉到 0.25px
/// —— 抗锯齿把这么细的线摊成两层半透明灰，屏幕上就是「写了字但看不见」
/// （用户实测 Ink 模式也不能用）。
const double kMinVisibleHalfWidth = 0.8;

/// 每支笔的**固有透明度**（乘在「不透明度」滑块上的系数）。
/// 石墨是灰的、荧光笔是半透明马克笔，这是笔的物理属性，不是可调风格。
/// HUD 面板可直接编辑这一行。
final List<double> kBrushAlpha = <double>[1.0, 1.0, 0.82, 1.0, 0.95, 0.45, 1.0];

/// 收锋最多把笔宽压到多少（留一点厚度，不然尾巴还是针尖）。
const double kTaperFloor = 0.55;

/// 毛笔收锋下限：旧值 0.55 让笔锋永远停在 55% 宽，收笔就是一个方口。
/// 毛笔要收到几乎一个点（尖而圆），圆珠笔/软头/钢笔仍走 [kTaperFloor]。
const double kBrushTaperFloor = 0.08;

/// 铅笔收锋压到名义宽度的多少：石墨笔尖近乎一点，别的笔仍留 55% 厚度。
const double kPencilTaperFloor = 0.06;

/// 压感曲线：把设备上报的原始压力 p 映射成落墨权重。
///
/// 三参数版（起点/终点/曲率）比拖贝塞尔好用：
/// - 起点 > 0：轻压就出墨（解决「轻轻描不出字」）
/// - 终点 < 1：不用按到底就写最粗（解决「按不动」）
/// - 曲率：> 1 前期细后期陡（像钢笔），< 1 前期就吃饱（像软头笔）
class PressureTune {
  const PressureTune({this.lo = 0.0, this.hi = 1.0, this.gamma = 1.0});

  final double lo;
  final double hi;
  final double gamma;

  double at(double p) {
    final double span = hi - lo;
    if (span <= 0.001) return p <= lo ? 0.0 : 1.0;
    final double t = ((p - lo) / span).clamp(0.0, 1.0);
    if (t <= 0.0) return 0.0;
    return math.pow(t, gamma).toDouble().clamp(0.0, 1.0);
  }

  String get label =>
      '起点 ' +
      lo.toStringAsFixed(2) +
      ' / 终点 ' +
      hi.toStringAsFixed(2) +
      ' / 曲率 ' +
      gamma.toStringAsFixed(2);
}
/// 把 Flutter 指针事件的原始压力按**设备自己的量程**折算到 0..1。
///
/// 数位笔常报 0..1024（本机 XP-Pen 实测 91..1024），直接拿它当 0..1 喂给
/// [PressureTune.at] 会被 clamp 成恒 1.0 —— 这就是「关掉 stylet 之后所有笔刷
/// 粗细都没变化」的根因（stylet 走的是已归一化的 normalizedPressure）。
/// 与正式链 paged_ink_layer.dart:1574 pagedNormalizedPressure 同一套判据。
double normalizedPointerPressure(PointerEvent e) {
  final double p = e.pressure;
  final double lo = e.pressureMin;
  final double hi = e.pressureMax;
  if (!p.isFinite || !lo.isFinite || !hi.isFinite || hi <= lo) return 1.0;
  final double t = (p - lo) / (hi - lo);
  if (!t.isFinite) return 1.0;
  return t.clamp(0.0, 1.0);
}

/// 铅笔的「浓淡」sensor，**独立于宽度曲线**：压感 0→1 时墨色 0.28→1.0，
/// gamma 1.15 让轻压很淡、重压才吃满，像石墨而不是像钢笔一起变粗。
/// Krita 把尺寸与不透明度做成两条独立 sensor、同一压力同时喂给两者
/// （kr_kis_brushop.cpp:115 m_sizeOption.apply(info) / :131
/// m_opacityOption.apply(info, &dabOpacity, &dabFlow)）。
double pencilDarkness(double press) =>
    widthTune.pencilDarkLo +
    (1.0 - widthTune.pencilDarkLo) *
        math.pow(press.clamp(0.0, 1.0), widthTune.pencilDarkGamma).toDouble();
double _safePress(double p) => p.isFinite ? p.clamp(0.0, 1.0) : 1.0;

/// 铅笔硬度档位名：0 = 6H（最硬、最不敏感）… 6 = HB … 12 = 6B（最软、最敏感）。
const List<String> kPencilGrades = <String>[
  '6H', '5H', '4H', '3H', '2H', 'H', 'HB', 'B', '2B', '3B', '4B', '5B', '6B',
];

/// HB 在 [kPencilGrades] 里的下标；这一档必须与旧行为逐字节一致。
const int kPencilGradeHb = 6;

/// -1（6H）… 0（HB）… +1（6B）。
double pencilGradeStrength(int grade) {
  final int g = grade.clamp(0, kPencilGrades.length - 1);
  return (g - kPencilGradeHb) /
      (kPencilGrades.length - 1 - kPencilGradeHb).toDouble();
}

/// 按硬度档位算石墨浓淡，HB 档精确等于旧的 [pencilDarkness]。
///
/// H 侧 = 硬芯：整体偏淡、轻压几乎不出色，要压很重才见墨（不敏感）。
/// B 侧 = 软芯：轻压就出墨、浓淡随压力拉得很开（敏感）；档位数字越大越极端。
double pencilDarknessOf(int grade, double press) {
  return pencilDarkness(press.clamp(0.0, 1.0));
}

/// C 铅笔：颗粒是**连续插值**的值噪声，不是一格一常数的阶跃。
/// 早先 1.7px 一格、格内恒定、相邻格最高 26% alpha 跳变，就是「一段一段色块」。
/// 现在改成格间 smoothstep 连续插值，振幅只留 10%。
const double kPencilGrainCellPx = 2.2;
const double kPencilGrainAmplitude = 0.10;

/// 浓淡沿弧长的高斯平滑半径（px）：消掉原始点之间分段线性压力的斜率拐点。
/// 6px 只盖住约 12px，原始点间距更大时仍留一段段缓坡，实测加到 14px。
const double kPencilDarknessSigmaPx = 14.0;

/// 快画时原生点间距大，浓淡高斯窗口要随之放大才盖得住长色带的上限。
const double kPencilDarknessSigmaMaxPx = 60.0;

/// 铅笔颗粒贴图的平铺矩阵：1:1 锚在屏幕坐标，纸动笔不动才像纸。
final Float64List kPencilGrainMatrix = Float64List.fromList(<double>[
  1.0, 0.0, 0.0, 0.0,
  0.0, 1.0, 0.0, 0.0,
  0.0, 0.0, 1.0, 0.0,
  0.0, 0.0, 0.0, 1.0,
]);

/// 五支笔的宽度 sensor 参数。**全部可在工具栏实时调**（改完立刻重绘），
/// 调好之后把这里的默认值定下来即可，不用改代码。
///
/// 每一项都对应一个真实物理量，不是拍脑袋的魔数：
/// - 铅笔 lo/hi：压感 0 与 1 时的宽度份额。铅笔的「不敏感」是**浓淡**不敏感，
///   不是宽度 —— 宽度必须从细到粗有真实行程，深浅另由 pencilDarkness 管。
/// - 钢笔 thin：方头 nib 的短边/长边比（0.18 ≈ 1:5.5 的斜切笔尖）。
/// - 钢笔 angle：方头在纸面上的固定朝向（Krita 的 Drawing Angle 基准）。
/// - 钢笔 pressLo：压感 0 时的宽度份额（钢笔也要吃压感，不能只靠方向）。
/// - 毛笔 lo/slope：压感 0 时的份额与斜率（毛笔最敏感）。
/// - 软头 gamma：压感曲率，>1 前期细后期陡。
class BrushWidthTune {
  double pencilLo = 0.35;
  double pencilHi = 1.00;
  double penThin = 0.18;
  double penAngle = math.pi / 4;
  double penPressLo = 0.45;
   // brushLo 已删：老毛笔公式改成 lo + (1-lo)·p^brushSlope 后它不在链路里。
  double brushSlope = 1.0;

  /// 速度变细强度 0..1（0 = 关）。
  ///
  /// 真实毛笔提笔快 → 笔毫收拢 → 出细丝。百分比公式（inkFloor）永远
  /// 做不到：36px 大笔 × 0.15 = 5.4px，那还是粗线。速度因子是**绝对
  /// 收窄**：快提时把半宽直接往 kSpeedThinFloorPx 收，大笔也能出 1px 丝。
  /// 参考 Krita 的 Speed 传感器（注册表 0..100 映射 Slow..Fast，经曲线
  /// 乘进 Size），差别是 Krita 要用户自己挂曲线，这里直接内置。
  double speedThin = 0.5;

  /// 快提时的绝对细丝下限（半宽 px）。速度拉满也不会比这更细。
  static const double kSpeedThinFloorPx = 0.8;
  double softGamma = 1.0;

  /// 铅笔浓淡：压感 0 时的墨色（0.28 = 很淡）与曲率（1.15 = 轻压更淡）。
  double pencilDarkLo = 0.28;
  double pencilDarkGamma = 1.15;

  /// 每支笔的**最小出墨**：压感为 0 时笔迹宽度占「宽度」滑块的百分比。
  /// 索引同 kBrushNames。0.05 = 最细只有 5% 宽（能出很尖的笔锋）。
  ///
  /// 这是「最轻的笔触有多细」，不是「墨量耗尽的下限」。
  /// 最小出墨（压感 0 时能画出的最细线，相对名义宽度的比例）。
  ///
  /// **七支笔统一 0.15**。原来散落成 0.05~0.60：圆珠笔/荧光笔 0.55–0.60
  /// 意味着轻压几乎不变细，毛笔 0.08 却几乎能画到 0 —— 同一只手在不同
  /// 笔上「轻压」的表现完全不同，用户实测「用什么都很怪」。
  /// 注意：圆珠笔/荧光笔的 brushWidthFactor 直接返回常数（不吃压感），
  /// 铅笔走 pencilLo/pencilHi，所以这一项只对 软头/钢笔/毛笔/新毛笔 生效。
  final List<double> inkFloor = <double>[0.15, 0.15, 0.15, 0.15, 0.15, 0.15, 0.15];

  /// 每支笔的**墨量消耗速率**（0 = 不消耗，越大越快干）。
  /// 墨量消耗速率（每像素弧长抽掉多少墨）。
  ///
  /// **七支笔统一 0**：原来只有毛笔是 1.0，结果只有毛笔会越写越淡，
  /// 长笔画末尾突然变细变淡，用户实测「墨迹在往回缩」。不透明度应该
  /// 由「不透明度」滑块决定，不该由笔自己偷偷抽墨。
  final List<double> inkDrain = <double>[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

  /// 非中心对称：笔尖接触面沿「笔杆倒向」偏移的比例（0 = 中心对称）。
  /// 真毛笔倾斜时接触面偏离笔杆轴线，墨往倒的方向摊；Krita 的 dab 是
  /// 中心对称椭圆，做不到这一点，所以这是我们自己加的。
  double nibSkew = 0.55;

  /// 毛笔的拖尾强度：海绵被拖动时接触面向后拉成水滴的程度。
  /// 0 = 圆形 dab（像印章），1 = 明显的水滴。
  double brushDrag = 0.55;

  /// 毛笔 dab 的重叠密度：间距 = 半径 × 这个值。越小越密（越平滑越慢）。
  // brushDabStep 已删（0 引用死代码，dab 间距由 kDabStep 常量控制）。
}

/// 全局唯一一份（lab 单页实验台，改它 + setState 就重绘）。
BrushWidthTune widthTune = BrushWidthTune();

/// 五支笔的**宽度 sensor**：只回答「这一点的半宽系数」，不碰 alpha。
/// A 圆珠笔锁死直径（Krita：想锁直径就锁 Brush tip）；B 软头笔压感全份额；
/// C 铅笔压感有真实行程、浓淡另算；D 钢笔是矩形截面在法向上的投影 × 压感；
/// E 毛笔强敏感。
double brushWidthFactor(int brush, double press, double angle,
    {double? inkFloor}) {
  final double p = press.clamp(0.0, 1.0);
  // 最小出墨：压感 0 时能画出的最细线（相对「宽度」的比例）。
  // 优先用笔迹自己的快照值 —— 否则调滑块会让所有旧笔迹一起变粗变细。
  final double lo =
      inkFloor ?? widthTune.inkFloor[brush.clamp(0, 6)];
  switch (brush) {
    case 0:
      // 圆珠笔：不吃压感，但最细也受 floor 约束（真圆珠笔轻压也出墨）。
      return 1.0;
    case 1:
      // 软头笔：压感全份额，曲线由 softGamma 控制。
      return lo +
          (1.0 - lo) *
              math.pow(p, widthTune.softGamma).toDouble().clamp(0.0, 1.0);
    case 2:
      // 铅笔：压感有真实行程，浓淡另算。
      return widthTune.pencilLo +
          (widthTune.pencilHi - widthTune.pencilLo) * p;
    case 3: {
      // 矩形截面 (W x tW) 在笔画法向上的投影宽度：
      // W·|sin(theta-phi)| + tW·|cos(theta-phi)|，theta 来自相邻点 atan2(dy,dx)。
      // 再乘压感份额：钢笔同样吃压感，只是比毛笔弱。
      final double rel = angle - widthTune.penAngle;
      final double nib =
          math.sin(rel).abs() + widthTune.penThin * math.cos(rel).abs();
      return nib *
          (lo + (1.0 - lo) * (widthTune.penPressLo +
              (1.0 - widthTune.penPressLo) * p));
    }
    case 5:
      // 荧光笔：等宽、不吃压感（真荧光笔是马克笔头，压不出粗细）。
      return 1.0;
    case 6:
      // 新毛笔：压感直接线性映射接触面积。lo 是 0 压感时的宽度百分比。
      return lo + (1.0 - lo) * p;
    default:
      // 老毛笔：lo + (1-lo)·p^gamma。
      //
      // 旧公式是 lo + (brushLo + brushSlope·p - lo)·p —— 一个开口向上的
      // 二次式，p=0.2 时系数只有 0.21（实测：7px 笔轻压出 0.7px 线，
      // 屏幕上几乎看不见，用户报「ink 也不能用」）。
      // 改成 gamma 形式后 p=0.2、gamma=1 给 0.37，轻压立刻可见；
      // gamma<1 让轻压段更陡（更容易出粗线），gamma>1 保留原来的迟钝手感。
      return lo +
          (1.0 - lo) *
              math.pow(p, widthTune.brushSlope).toDouble().clamp(0.0, 1.0);
  }
}

/// 每原点的速度收窄系数 ∈ (0,1]。**所有渲染路径唯一的速度入口**。
///
/// 上一版因子只加在 halfWsOf 里，而新毛笔（brush 6）走 _paintBrushSweep
/// 自己算 radii、钢笔在 resample 后被 widthSensor 整条覆盖 —— 用户
/// 「速度再快也没区别」用的就是新毛笔，因子根本没进它的路径。
///
/// 阈值从 3px/ms 降到 1.5：WinTab 鼠标透传下 pointer 采样约 60~125Hz，
/// 两事件间隔 8~16ms、快甩位移 20~30px，能报出的速度 ≤2px/ms；
/// 按 3 归一永远够不到满档，系数最多 ~0.8 —— 还是「没区别」。
List<double> speedFactorsOf(PadStroke st) {
  final int n = st.pts.length;
  final List<double> one = List<double>.filled(n, 1.0);
  final double amt = widthTune.speedThin.clamp(0.0, 1.0);
  if (amt <= 0.0 || n == 0) return one;
  final List<double> spd = st.spds.length == n
      ? st.spds
      : (st.times.length == n ? st.speedOf() : one);
  final List<double> out = <double>[];
  for (int i = 0; i < n; i++) {
    double s = 0.0;
    int c = 0;
    for (int j = (i - 3).clamp(0, n - 1); j <= (i + 3).clamp(0, n - 1); j++) {
      s += spd[j];
      c++;
    }
    final double v = c > 0 ? s / c : 0.0;
    final double norm = (v / 1.5).clamp(0.0, 1.0);
    final double f = 1.0 - amt * math.pow(norm, 0.7).toDouble();
    out.add(f.clamp(0.05, 1.0));
  }
  return out;
}

/// 起笔短 ramp：只按绝对弧长 s 收锋，**不碰 total**。
/// 旧版 min(s, total - s) 让收笔端随 total 前移：旧笔尖先被压成针尖、
/// 笔画变长后又鼓回全宽＝整条笔迹在笔后持续变形（蠕动），且实时笔尖永远是尖的。
/// 收笔交给实时压力（brushWidthFactor 已按当前压力量宽），不再几何收尖。
/// [total] 保留仅为兼容既有调用点，不参与计算。
/// [taperEnd] 只在**已落定**的笔迹上开启：起笔尖永远是尖的（s 从 0 长起来，
/// 不会让旧点变形）；收笔尖必须看 total，所以只在抬笔之后补一次，实时那笔
/// 不补——补了就是蠕动（旧笔尖先被压尖、笔画变长又鼓回去）。
double taperAtArc(double s, double total, double taperPx,
    {double floor = kTaperFloor, bool taperEnd = false}) {
  if (taperPx <= 0) return 1.0;
  final double head = _roundRamp(math.min(1.0, math.max(0.0, s) / taperPx));
  if (!taperEnd) return floor + (1 - floor) * head;
  final double tail =
      _roundRamp(math.min(1.0, math.max(0.0, total - s) / taperPx));
  return floor + (1 - floor) * math.min(head, tail);
}

/// 收锋的宽度曲线：半圆而不是直线。
///
/// 线性 ramp（w = t）画出来是一个三角锥，两条边是直线、锥底还有折角，
/// 放大看就是「方口 + 棱」。真笔尖的轮廓是圆的：把 t 当圆心角，
/// w = sqrt(1-(1-t)^2) 在 t=0 处切线竖直（笔尖是圆的），t=1 处与笔身相切
/// （没有折角）。Krita 的 dab 是圆/椭圆，笔尖天生是圆的，这里是同一形状的
/// 解析解，不需要额外采样。
double _roundRamp(double t) {
  final double u = 1.0 - t.clamp(0.0, 1.0);
  return math.sqrt(1.0 - u * u);
}

/// [i] 处的 Drawing Angle：只用**已经定稿**的后向段 atan2(dy, dx)，纯软件。
/// 旧版取 pts[i-1]..pts[i+1] 的中心差分，追加新点会让旧末点 angle 变，
/// B 区的 lean=sin(angle*2) 乘 (1+tiltGain*lean) 就把旧点宽度一起改＝蠕动。
/// 只吃后向段后，追加点不再改任何旧点方向；起点没有后向段，用首段前向。
double strokeAngleAt(PadStroke st, int i) {
  final int n = st.pts.length;
  if (n < 2) return 0.0;
  // 零长度段（驱动丢包后重复上报同一个点）算不出方向。以前直接返回
  // atan2(0,0)=0，于是该点的 nibFactor 从 1.39 塌到 0.67、下一段又弹回，
  // 屏幕上就是收笔处一个疙瘩。这里往前找最近一个有效方向沿用。
  for (int k = i; k >= 1; k--) {
    final Offset a = st.pts[k - 1];
    final Offset b = st.pts[k];
    final double dx = b.dx - a.dx;
    final double dy = b.dy - a.dy;
    if (dx != 0 || dy != 0) return math.atan2(dy, dx);
  }
  // 起点之前没有有效段：往后找第一段。
  for (int k = 1; k < n; k++) {
    final Offset a = st.pts[k - 1];
    final Offset b = st.pts[k];
    final double dx = b.dx - a.dx;
    final double dy = b.dy - a.dy;
    if (dx != 0 || dy != 0) return math.atan2(dy, dx);
  }
  return 0.0;
}

/// E 毛笔笔毫随机种子：只锚在起点坐标，绝不含 pts.length。
/// 以前种子带点数，书写途中每加一点整片笔毫重抽随机数＝最刺眼的蠕动。
int padHairSeed(PadStroke st) {
  final Offset p0 = st.pts.isEmpty ? Offset.zero : st.pts.first;
  return p0.dx.round() * 31 + p0.dy.round() * 131;
}

/// 重采样锚定绝对弧长：ds 固定为 spacing，笔尖前伸只在尾部追加样本，
/// 已落墨前缀网格不再随 total 每帧重排。旧版只给铅笔/钢笔开，其余三笔用
/// ds=total/steps，顶点法线随整笔变长一起抖（实测 maxDangle≈0.09 rad）。
/// 五支笔全部锚定，A/B 两区都稳定。
bool padAnchorsToArcLength(int brush) =>
    brush >= 0 && brush < kBrushNames.length;

/// 毛笔笔毫收尾按**绝对弧长**：返回 cum 中弧长不超过 (末端 - tailPx) 的点数。
/// 旧实现用 pts.length 百分比，笔毫永远拖在整笔固定比例后、追不上笔尖＝滞后。
int padHairStopCount(List<double> cum, double tailPx) {
  if (cum.length < 2) return cum.length;
  final double limit = cum.last - math.max(0.0, tailPx);
  int n = 0;
  while (n < cum.length && cum[n] <= limit) {
    n++;
  }
  if (n < 1) n = 1;
  if (n > cum.length) n = cum.length;
  return n;
}

/// 绘制时临时等弧长序列上的一个样本。**全部是局部变量**：不写回 [PadStroke]，
/// 不新增任何持久化字段，整笔画完即丢弃。
class InkSample {
  InkSample(this.p, this.s, this.pressure, this.halfWidth, this.darkness, this.ink);

  final Offset p;
  final double s;
  final double pressure;
  double halfWidth;
  double darkness;
  final double ink;
  double angle = 0.0;

  /// 这一样本的倾斜幅度（弧度）与方位（弧度，没有方位时是 nan）。
  /// 由 [resampleByArcLength] 按弧长插值填进来，供 widthSensor 逐样本算笔锋。
  double tilt = 0.0;
  double azim = double.nan;

  /// 非中心对称偏移：中心线沿法线方向挪多少（相对 halfWidth 的比例）。
  /// 真毛笔倾斜时接触面偏离笔杆轴线，墨往笔杆倒的方向摊；Krita 的 dab
  /// 是中心对称椭圆，做不到这一点。正值 = 往法线正方向挪。
  double skew = 0.0;
}

/// 原始点列 → 按弧长等距（间距约 1–1.5px，按笔宽比例）的临时点列。
/// 压力 / 半宽 / 墨量在序列上按弧长线性插值；浓淡由 [darknessSensor] 在
/// 插值后的压力上求值。零长度段跳过，点数 <2 / totalLength<=0 返回空表。
/// 噪点种子绑弧长不绑屏幕坐标，所以快画慢画同色。
List<InkSample> resampleByArcLength(
  PadStroke st, {
  required double spacing,
  required List<double> arc,
  required List<double> pressure,
  required List<double> halfWidths,
  required List<double> ink,
  required double Function(double) darknessSensor,
  double Function(InkSample q)? widthSensor,
  bool anchorToArcLength = false,
}) {
  final int n = st.pts.length;
  if (n < 2 ||
      arc.length != n ||
      pressure.length != n ||
      halfWidths.length != n ||
      ink.length != n) {
    return <InkSample>[];
  }
  final double total = arc.last;
  if (!total.isFinite || total <= 0 || spacing <= 0) return <InkSample>[];
  final int raw = (total / spacing).ceil();
  final int steps = raw < 1 ? 1 : (raw > 20000 ? 20000 : raw);
  // 锚定绝对弧长：样本固定在 s = k*spacing，笔尖前伸只在尾部追加新样本，
  // 已落墨的整条前缀网格不再随 total 每帧重排（否则噪点/浓淡一起蠕动）。
  // 非锚定笔（圆珠笔等）保持 total/steps 旧行为，像素完全不变。
  final double ds = anchorToArcLength ? spacing : total / steps;
  final List<InkSample> out = <InkSample>[];
  int seg = 1;
  for (int k = 0; k <= steps; k++) {
    final double s = math.min(k * ds, total);
    while (seg < n - 1 && arc[seg] < s) {
      seg++;
    }
    final double len = arc[seg] - arc[seg - 1];
    final double t = len <= 1e-9
        ? 0.0
        : ((s - arc[seg - 1]) / len).clamp(0.0, 1.0);
    final Offset a = st.pts[seg - 1];
    final Offset b = st.pts[seg];
    double lerp(List<double> v) => v[seg - 1] + (v[seg] - v[seg - 1]) * t;
    final double press = lerp(pressure);
    final InkSample sample = InkSample(
      Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t),
      s,
      press,
      lerp(halfWidths),
      darknessSensor(press),
      lerp(ink),
    );
    // 倾斜逐样本插值：方位是角度，不能直接线性插值跨 ±π，但笔内方位
    // 基本不变，直接 lerp 已经够；任一端是 nan（没有方位）就整段 nan。
    if (st.tilts.length == n) {
      sample.tilt = lerp(st.tilts);
    }
    if (st.azims.length == n) {
      final double a0 = st.azims[seg - 1];
      final double a1 = st.azims[seg];
      sample.azim = (a0.isNaN || a1.isNaN) ? double.nan : a0 + (a1 - a0) * t;
    }

    out.add(sample);
  }
  for (int k = 0; k < out.length; k++) {
    final Offset a = out[k == 0 ? 0 : k - 1].p;
    final Offset b = out[k == out.length - 1 ? out.length - 1 : k + 1].p;
    final double dx = b.dx - a.dx;
    final double dy = b.dy - a.dy;
    out[k].angle = (dx == 0 && dy == 0)
        ? (k > 0 ? out[k - 1].angle : 0.0)
        : math.atan2(dy, dx);
  }
  // 非中心对称偏移：必须在 angle 算完之后，因为它依赖笔画方向。
  // 只在有真实方位时算（没有方位就退回中心对称）。
  for (final InkSample q in out) {
    if (q.azim.isFinite && q.tilt > 0.0) {
      q.skew = nibSkewOf(q.azim, q.angle, q.tilt, widthTune.nibSkew);
    }
  }
  // D 方头 nib 必须在**重采样后的相邻点**上取 Drawing Angle 再投影；
  // 其余四支笔用上面按弧长插值出来的半宽。
  if (widthSensor != null) {
    for (final InkSample q in out) {
      q.halfWidth = widthSensor(q);
    }
  }
  return out;
}

/// 沿弧长对浓淡做高斯加权平滑：原始点之间压力是分段线性的，每个原始点
/// 处斜率会拐一下，pencilDarkness 把这段折线放大成「渐变一段一段」。
/// 窗口按**弧长 px** 而非采样点序号，稀疏 / 密集输入得到同一条曲线。
/// 只改临时样本的 darkness，不写回 [PadStroke]，也不碰半宽与其它四支笔。
/// 按**弧长 px** 做高斯卷积（不是按采样点序号）：稀疏 / 密集输入同一条曲线。
List<double> gaussianByArcLength(
  List<InkSample> seq,
  double sigmaPx,
  double ds,
  List<double> src,
) {
  final int radius = math.max(1, (sigmaPx * 2.0 / ds).ceil());
  final List<double> out = List<double>.filled(seq.length, 0.0);
  for (int k = 0; k < seq.length; k++) {
    double sum = 0.0;
    double wsum = 0.0;
    final int lo = math.max(0, k - radius);
    final int hi = math.min(seq.length - 1, k + radius);
    for (int j = lo; j <= hi; j++) {
      final double d = (seq[j].s - seq[k].s) / sigmaPx;
      final double w = math.exp(-0.5 * d * d);
      sum += src[j] * w;
      wsum += w;
    }
    out[k] = wsum > 0 ? sum / wsum : src[k];
  }
  return out;
}

List<InkSample> smoothDarknessByArcLength(
  List<InkSample> seq,
  double sigmaPx,
) {
  if (seq.length < 3 || !(sigmaPx > 0)) return seq;
  final double ds = (seq.last.s - seq.first.s) / (seq.length - 1);
  if (!(ds > 0)) return seq;
  final List<double> out = gaussianByArcLength(
    seq,
    sigmaPx,
    ds,
    <double>[for (final InkSample q in seq) q.darkness],
  );
  for (int k = 0; k < seq.length; k++) {
    seq[k].darkness = out[k];
  }
  return seq;
}

/// C 铅笔：压力**先**按弧长高斯平滑，再过 pencilDarkness 的非线性曲线。
/// 直接对分段线性压力求 pow(press, 1.15)，每个原始点都会留下一段缓坡的
/// 斜率拐点 —— 那是「一段一段」残影的根因，事后平滑浓淡只能减轻。
/// 只改绘制期临时样本，不写回 [PadStroke]、不碰另外四支笔。
void smoothPencilDarknessByPressure(
  List<InkSample> seq,
  double sigmaPx, [
  int grade = kPencilGradeHb,
]) {
  if (seq.length < 3 || !(sigmaPx > 0)) return;
  final double ds = (seq.last.s - seq.first.s) / (seq.length - 1);
  if (!(ds > 0)) return;
  final List<double> out = gaussianByArcLength(
    seq,
    sigmaPx,
    ds,
    <double>[for (final InkSample q in seq) q.pressure],
  );
  for (int k = 0; k < seq.length; k++) {
    seq[k].darkness = pencilDarknessOf(grade, out[k].clamp(0.0, 1.0));
  }
}

/// 快画（原生点稀）放大浓淡平滑窗口：meanGap 越大 σ 越大，
/// 免得几十 px 的线性压力段各自成一条色带＝「画快了一段一段」。
double pencilDarknessSigmaFor(PadStroke st, double total) {
  if (st.pts.length < 2 || total <= 0) return kPencilDarknessSigmaPx;
  final double meanGap = total / (st.pts.length - 1);
  final double wide = (meanGap * 0.75).clamp(0.0, kPencilDarknessSigmaMaxPx).toDouble();
  return math.max(kPencilDarknessSigmaPx, wide);
}

/// **墨量 sensor**（所有笔通用）：按累计弧长扣减预算，压力大出墨多也耗得快。
/// 梯形积分对分段线性压力精确，同一笔画稀疏 / 密集输入得到同一条曲线。
///
/// [floor] 是最小出墨：墨量耗尽后最多掉到这里，不会变成一根极细的线。
/// [drain] 是消耗速率，0 = 这支笔不消耗墨量（圆珠笔 / 铅笔 / 钢笔）。
List<double> inkDepletionOf(
  PadStroke st,
  List<double> arc,
  List<double> pressure, {
  double floor = 0.30,
  double drain = 1.0,
}) {
  final List<double> out = <double>[1.0];
  if (drain <= 0.0) {
    return List<double>.filled(st.pts.length, 1.0);
  }
  double budget = 1.0;
  for (int i = 1; i < st.pts.length; i++) {
    final double ds = math.max(0.0, arc[i] - arc[i - 1]);
    final double pm = (pressure[i - 1] + pressure[i]) * 0.5;
    budget = (budget - ds * drain * (0.00055 + 0.00165 * pm))
        .clamp(floor, 1.0);
    out.add(budget);
  }
  return out;
}

int _arcHash(int x) {
  int h = (x ^ 0x9E3779B9) & 0xFFFFFFFF;
  h = ((h ^ (h >>> 16)) * 0x85EBCA6B) & 0xFFFFFFFF;
  h = ((h ^ (h >>> 13)) * 0xC2B2AE35) & 0xFFFFFFFF;
  return (h ^ (h >>> 16)) & 0xFFFFFFFF;
}

/// C 铅笔的**噪点 sensor**：种子是弧长格号（+ 左右边），不是屏幕坐标。
/// 阶跃版（0.74 + 0.26 * hash(cell)）在每格边界产生硬跳变；改成相邻格
/// smoothstep 插值后噪点连续，用户不会再看到一格一格的色块。
double arcGrain(double s, int side) {
  final double u = s / kPencilGrainCellPx;
  final int cell = u.floor();
  final double f = u - cell;
  final double t = f * f * (3.0 - 2.0 * f);
  double noiseAt(int c) => _arcHash(c * 2 + (side & 1)) / 0xFFFFFFFF;
  final double a = noiseAt(cell);
  final double b = noiseAt(cell + 1);
  return (1.0 - kPencilGrainAmplitude) +
      kPencilGrainAmplitude * (a + (b - a) * t);
}

/// 逐顶点 alpha = 压力浓淡 × 噪点 × 墨量（× 毛笔出墨系数）。
/// 合成与「稀疏 / 密集同色」自测共用这一份公式，避免两处漂移。
double strokeAlphaAt({
  required int brush,
  required double base,
  required double pressure,
  required double s,
  required int side,
  required double ink,
  double? darknessOverride,
}) {
  final double darkness =
      darknessOverride ?? (brush == 2 ? pencilDarkness(pressure) : 1.0);
  final double grain = brush == 2 ? arcGrain(s, side) : 1.0;
  // 不再给毛笔单独的 emission 系数：不透明度必须完全由「不透明度」滑块
  // 决定（用户要求：设为 1 就必须一开始是实色）。轻压出墨少的效果由
  // 宽度（brushWidthFactor）和墨量（ink）负责，不该再压 alpha。
  return (base * darkness * grain * ink).clamp(0.0, 1.0);
}


/// 防抖 = Krita「重量（加权）」稳定器的移植：对最近若干采样点按**高斯权重**求平均，
/// sigma = 距离/3，权重按累计弧长衰减，超出 3σ 就停。
///
/// 出处：ReveriePaint `core/PaintViewModelTools.kt:400-500`（那边注释写明是
/// Krita Gaussian Weighted Smoothing，距离滑块 1..300px、默认 30）。
/// 区别：他们还会按笔速在 min/max 之间插值，这里先只留一个距离。
class Stabilizer {
  Stabilizer({this.distance = 0.0});

  double distance;
  static const int _cap = 128;
  final List<Offset> _pts = <Offset>[];

  bool get on => distance > 0.01;

  void reset() => _pts.clear();

  /// 喂一个原始采样点，拿回稳定后的落墨点。
  Offset push(Offset p) {
    _pts.add(p);
    if (_pts.length > _cap) _pts.removeAt(0);
    if (!on || _pts.length < 2) return p;
    final double sigma = math.max(distance / 3.0, 2.5);
    final double w0 = 1.0 / (math.sqrt(2 * math.pi) * sigma);
    final double s2 = sigma * sigma;
    double sum = w0;
    Offset acc = p * w0;
    double accDist = 0;
    for (int i = _pts.length - 2; i >= 0; i--) {
      accDist += (_pts[i] - _pts[i + 1]).distance;
      final double w = w0 * math.exp(-accDist * accDist / (2 * s2));
      if (w / w0 < 0.01) break;
      sum += w;
      acc += _pts[i] * w;
    }
    return sum <= 0 ? p : acc / sum;
  }
}

const Color kPaper = Color(0xFFFAF8F3);
const Color kInk = Color(0xFF202020);

/// 飞白纤维贴图：alpha **只沿一个方向变化**，所以拉出来是一条条平行纤维。
///
/// 方向和笔迹无关、和屏幕固定角有关 —— 人握笔的角度基本不变，真实的毛笔飞白
/// 也是跟着笔杆走而不是跟着轨迹转（brush_lab 里那版按段旋转，更像刮刀）。
Future<ui.Image> makeFiberMask({int seed = 33, int n = 64}) {
  final Uint8List px = Uint8List(n * n * 4);
  final math.Random rnd = math.Random(seed);
  final List<int> col = <int>[];
  int gap = 0;
  for (int x = 0; x < n; x++) {
    if (gap > 0) {
      gap--;
      // 连着的几列一起断：飞白是成片的，不是每根纤维均匀变淡。
      col.add(150 + rnd.nextInt(46));
      continue;
    }
    // 概率与连断长度都压小：飞白是「薄一层墨」，不是「白一道缝」。
    if (rnd.nextInt(100) < 8) {
      gap = rnd.nextInt(2);
      col.add(145 + rnd.nextInt(50));
      continue;
    }
    col.add(225 + rnd.nextInt(31));
  }
  for (int y = 0; y < n; y++) {
    for (int x = 0; x < n; x++) {
      px[(y * n + x) * 4 + 3] = col[x];
    }
  }
  final Completer<ui.Image> c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    px,
    n,
    n,
    ui.PixelFormat.rgba8888,
    (ui.Image img) => c.complete(img),
  );
  return c.future;
}

/// 铅笔颗粒贴图的口味名（渲染台下拉用）。
const List<String> kPencilTextureNames = <String>['纸齿', '细砂', '粗纹', '木纹'];

/// 生成铅笔颗粒的 RGBA 字节（只有 alpha 通道有意义）。
///
/// 已回退成最初的 makeGrainMask 逐像素麻点：alpha = 196..255（最多漏 23% 白），
/// seed 7 时与旧实现逐字节一致；[index] 只是占位，任何序号都返回同一张噪点。
/// 上一版「设计过的四套纹路」全部废弃。
Uint8List pencilGrainPixels(int index, {int seed = 7, int n = 256}) {
  final Uint8List px = Uint8List(n * n * 4);
  final math.Random rnd = math.Random(seed);
  for (int i = 0; i < n * n; i++) {
    px[i * 4 + 3] = 196 + rnd.nextInt(60);
  }
  return px;
}

/// 第 [index] 套颗粒的贴图。
Future<ui.Image> makePencilGrainMask(int index, {int seed = 7, int n = 256}) {
  final Uint8List px = pencilGrainPixels(index, seed: seed, n: n);
  final Completer<ui.Image> c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    px,
    n,
    n,
    ui.PixelFormat.rgba8888,
    (ui.Image img) => c.complete(img),
  );
  return c.future;
}

/// 铅笔颗粒贴图（默认 0 号，等价于旧实现）：**各向同性**噪点，
/// 跟纤维正相反——纤维是条纹，颗粒是麻点。只用在 Wash 层的 dstIn。
Future<ui.Image> makeGrainMask({int seed = 7, int n = 256}) =>
    makePencilGrainMask(0, seed: seed, n: n);

/// 纸纹明度贴图（可无缝平铺的 alpha）：255 = 纸面高点，越小 = 纸的凹处。
///
/// 这是**纸**的属性，不是笔的属性：整幅落墨最后统一乘一遍，什么笔压上去
/// 都会在同一个位置留同一个印子（铅笔只是更敏感，因为它的墨最薄）。
/// 三层周期性格点叠加：64px 纸浆团、16px 纤维束、4px 齿，平铺无接缝。
Uint8List paperLuminancePixels({int seed = 11, int n = 512}) {
  final Uint8List px = Uint8List(n * n * 4);
  final math.Random rnd = math.Random(seed);
  const List<int> periods = <int>[64, 16, 4];
  const List<double> amps = <double>[0.055, 0.055, 0.045];
  final List<Float64List> grids = <Float64List>[];
  for (final int per in periods) {
    final int cells = n ~/ per;
    final Float64List g = Float64List(cells * cells);
    for (int i = 0; i < g.length; i++) {
      g[i] = rnd.nextDouble();
    }
    grids.add(g);
  }
  double smooth(double t) => t * t * (3.0 - 2.0 * t);
  for (int y = 0; y < n; y++) {
    for (int x = 0; x < n; x++) {
      double lum = 1.0;
      for (int k = 0; k < periods.length; k++) {
        final int per = periods[k];
        final int cells = n ~/ per;
        final double fx = x / per;
        final double fy = y / per;
        final int x0 = fx.floor() % cells;
        final int y0 = fy.floor() % cells;
        final int x1 = (x0 + 1) % cells;
        final int y1 = (y0 + 1) % cells;
        final double tx = smooth(fx - fx.floorToDouble());
        final double ty = smooth(fy - fy.floorToDouble());
        final Float64List g = grids[k];
        final double v00 = g[y0 * cells + x0];
        final double v10 = g[y0 * cells + x1];
        final double v01 = g[y1 * cells + x0];
        final double v11 = g[y1 * cells + x1];
        final double v = (v00 * (1 - tx) + v10 * tx) * (1 - ty) +
            (v01 * (1 - tx) + v11 * tx) * ty;
        lum -= amps[k] * (1.0 - v);
      }
      final int a = (255 * lum).clamp(150.0, 255.0).round();
      final int o = (y * n + x) * 4;
      px[o] = a;
      px[o + 1] = a;
      px[o + 2] = a;
      px[o + 3] = a;
    }
  }
  return px;
}

/// 纸纹明度贴图（见 [paperLuminancePixels]）。
Future<ui.Image> makePaperLuminance({int seed = 11, int n = 512}) {
  final Uint8List px = paperLuminancePixels(seed: seed, n: n);
  final Completer<ui.Image> c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    px,
    n,
    n,
    ui.PixelFormat.rgba8888,
    (ui.Image img) => c.complete(img),
  );
  return c.future;
}


/// 用户自己的纸纹照片放这里（相对 exe / 工程根目录）。找不到就用程序生成的兜底。
const String kPaperImagePath = 'assets/paper/paper.png';

/// 一张纸纹的**明度底图**：只留灰度，alpha 越高纸面越高。
class PaperGrain {
  const PaperGrain(this.w, this.h, this.rgba, {this.fromImage = false});

  final int w;
  final int h;
  final Uint8List rgba;
  final bool fromImage;
}

/// 从真实纸纹照片提明度底图。
///
/// 只取灰度（纸的纹理本来就是明暗差），并先按全图均值归一，免得一张偏灰的照片
/// 被整体当成「凹处」把墨全啃光。对比度不在这里定——[applyPaperStrength] 才管。
Uint8List paperLuminanceFromRgba(Uint8List src, int w, int h) {
  final Uint8List out = Uint8List(w * h * 4);
  final int n = w * h;
  double sum = 0.0;
  for (int i = 0; i < n; i++) {
    final int o = i * 4;
    sum += (src[o] * 0.2126 + src[o + 1] * 0.7152 + src[o + 2] * 0.0722) / 255.0;
  }
  final double mean = n == 0 ? 1.0 : sum / n;
  final double norm = mean <= 0.001 ? 1.0 : 1.0 / mean;
  for (int i = 0; i < n; i++) {
    final int o = i * 4;
    final double luma =
        (src[o] * 0.2126 + src[o + 1] * 0.7152 + src[o + 2] * 0.0722) /
            255.0;
    final int a = (255.0 * (luma * norm).clamp(0.0, 1.0)).round();
    out[o] = a;
    out[o + 1] = a;
    out[o + 2] = a;
    out[o + 3] = a;
  }
  return out;
}

/// 把明度底图按强度拉开：0 = 没有纸纹，1 = 原样，>1 = 加倍。
/// 只改 alpha，不动 RGB —— 最终是 dstIn 用，只有 alpha 有用。
Uint8List applyPaperStrength(Uint8List base, double strength) {
  if (strength <= 0.0) return base;
  final Uint8List out = Uint8List.fromList(base);
  for (int i = 0; i < out.length; i += 4) {
    final double dark = (255 - out[i]) / 255.0 * strength;
    final int a = (255.0 * (1.0 - dark)).clamp(80.0, 255.0).round();
    out[i] = a;
    out[i + 1] = a;
    out[i + 2] = a;
    out[i + 3] = a;
  }
  return out;
}

Future<ui.Image> bakePaperImage(Uint8List rgba, int w, int h) {
  final Completer<ui.Image> c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    w,
    h,
    ui.PixelFormat.rgba8888,
    (ui.Image img) => c.complete(img),
  );
  return c.future;
}

/// 读用户给的纸纹照片；没有 / 读不了就返回 null（调用方用程序生成的兜底）。
Future<PaperGrain?> loadPaperImageFile(String path) async {
  try {
    final File f = File(path);
    if (!await f.exists()) return null;
    final Uint8List bytes = await f.readAsBytes();
    final ui.Codec codec = await ui.instantiateImageCodec(bytes);
    final ui.FrameInfo fi = await codec.getNextFrame();
    final ui.Image img = fi.image;
    final int w = img.width;
    final int h = img.height;
    final ByteData? raw = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    img.dispose();
    if (raw == null) return null;
    return PaperGrain(
      w,
      h,
      paperLuminanceFromRgba(raw.buffer.asUint8List(), w, h),
      fromImage: true,
    );
  } catch (_) {
    return null;
  }
}

/// 遮罩橡皮的一次落点（屏幕坐标 + 半径 px）。不是切点，不改笔迹几何。
class PadEraseBlot {
  const PadEraseBlot(this.center, this.radius);

  final Offset center;
  final double radius;
}

/// 点到线段的距离：擦除命中不能只测原始点，否则点间空隙擦不到。
double padDistanceToSegment(Offset p, Offset a, Offset b) {
  final double dx = b.dx - a.dx;
  final double dy = b.dy - a.dy;
  final double l2 = dx * dx + dy * dy;
  if (l2 <= 1e-12) return (p - a).distance;
  final double t =
      (((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / l2).clamp(0.0, 1.0);
  return (p - Offset(a.dx + dx * t, a.dy + dy * t)).distance;
}

bool padStrokeTouchesBlot(PadStroke s, Offset p, double r) {
  final double reach = r + s.width * 0.5;
  if (s.pts.isEmpty) return false;
  if (s.pts.length == 1) return (s.pts.first - p).distance < reach;
  for (int i = 1; i < s.pts.length; i++) {
    if (padDistanceToSegment(p, s.pts[i - 1], s.pts[i]) < reach) return true;
  }
  return false;
}

/// 一笔是否已被遮罩**完全擦掉**（主项目 _strokeInvisible 的几何等价）。
///
/// 主项目用 Picture.toImage 判小图 alpha 总和（引擎异步，必须 await）；
/// lab 里用几何判定：沿中心线逐点检查，每个点都必须落在某个遮罩圆内。
/// 判死的笔迹要**从列表删掉**，否则纸上留着一条看不见却删不掉的笔迹
/// （主项目注释里实测过同一个坑）。
bool padStrokeFullyErased(PadStroke s) {
  if (s.erased.isEmpty || s.pts.isEmpty) return false;
  // 遮罩半径要考虑笔宽：遮罩圆盖住中心线就够，笔身由渲染 clip 处理。
  for (final Offset p in s.pts) {
    bool covered = false;
    for (final PadEraseBlot b in s.erased) {
      if ((p - b.center).distance <= b.radius + 0.5) {
        covered = true;
        break;
      }
    }
    if (!covered) return false;
  }
  return true;
}

/// 实验台橡皮的两种模式，由工具栏开关切换：
///  - mask = true：只给**真正被擦到**的笔迹挂一个圆形遮罩，几何一点不动；
///  - mask = false：退回旧行为，整笔从列表里删掉。
/// 倒序遍历才能安全地 removeAt；遮罩模式不改列表长度。
/// 返回**真正被擦到的笔数**：0 表示擦在空白上（调用方不该刷新 / 不该落盘）。
int padApplyErase(
  List<PadStroke> list,
  Offset p,
  double r, {
  required bool mask,
}) {
  int hit = 0;
  for (int i = list.length - 1; i >= 0; i--) {
    final PadStroke s = list[i];
    if (!padStrokeTouchesBlot(s, p, r)) continue;
    hit++;
    if (mask) {
      s.erased.add(PadEraseBlot(p, r));
      // 判空删除：整条都被遮罩盖住就删掉。留着等于纸上有一条看不见、
      // 撤销回不干净、也再擦不掉的笔迹（主项目同一个坑）。
      if (padStrokeFullyErased(s)) {
        list.removeAt(i);
      }
    } else {
      list.removeAt(i);
    }
  }
  return hit;
}

/// WinTab 桥推上来的一包朝向（角度制，at 是到达时刻）。
///
/// 为什么需要它：Flutter 的 Windows embedder 与 stylet 都只走 Windows Ink，
/// 而这块板子的 Windows Ink 报文不带 PEN_MASK_TILT_X/Y；驱动只把
/// altitude/azimuth 交给 Wintab（Krita 因此能看到 TX/TY）。
class TabSample {
  const TabSample({
    required this.tiltX,
    required this.tiltY,
    required this.tiltDeg,
    required this.azimuthDeg,
    required this.altitudeDeg,
    required this.rotationDeg,
    required this.pressure,
    required this.buttons,
    required this.tiltSupported,
    required this.packets,
    required this.at,
  });

  final double tiltX;
  final double tiltY;
  final double tiltDeg;
  final double azimuthDeg;
  final double altitudeDeg;
  final double rotationDeg;
  final double pressure;
  final int buttons;
  final bool tiltSupported;
  final int packets;
  final DateTime at;

  /// 倾斜幅度（弧度）。侧锋拿它除以 π/4 归一到 0..1。
  double get tiltRad => tiltDeg * math.pi / 180.0;

  /// 倾斜方位（弧度）：笔杆往哪边倒。
  double get azimuthRad => azimuthDeg * math.pi / 180.0;

  static double _d(Object? v) => v is num && v.isFinite ? v.toDouble() : 0.0;

  static TabSample? fromMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final Object? buttons = raw['buttons'];
    final Object? packets = raw['packets'];
    return TabSample(
      tiltX: _d(raw['tiltX']),
      tiltY: _d(raw['tiltY']),
      tiltDeg: _d(raw['tiltDeg']),
      azimuthDeg: _d(raw['azimuth']),
      altitudeDeg: _d(raw['altitude']),
      rotationDeg: _d(raw['rotation']),
      pressure: _d(raw['pressure']),
      buttons: buttons is int ? buttons : 0,
      tiltSupported: raw['tiltSupported'] == true,
      packets: packets is int ? packets : 0,
      at: DateTime.now(),
    );
  }
}

/// 形状识别：抬笔 / 按住不动到点之后，把潦草的笔迹换成规整图形。
///
/// 用 `one_dollar_unistroke_recognizer`（BSD-3-Clause，$1 Unistroke Recognizer
/// + Protractor 增强），不自己写几何判据。它内置 line / circle / rectangle /
/// triangle / star 五个模板，并直接给出 `convertToLine/Circle/Rect` 的规整结果。
///
/// **必须包一层，库里有两个坑**（实测，见 _lab/app-lab/test/_dollar3_test.dart）：
/// 1. `Unistroke.numPoints = 64`，点数不足直接 return null —— 真人快画一条直线
///    可能只有 20~40 个采样点，会被判成「不是图形」。所以先 [densifyShape]。
/// 2. 闭合图形会被误判成直线且 score 是 NaN：line 模板用首尾连线算平均误差，
///    闭合时首尾几乎重合 ⟹ 分母≈0 ⟹ NaN，而 `if (score < 0) continue` 对 NaN
///    为假 ⟹ NaN 被当成合法分数接受。所以闭合时把 line 模板剔掉。
enum PadShape { line, circle, rectangle, triangle, star }

/// 识别结果：图形类型 + 规整后的点列（已按原笔迹的位置和大小摆好）。
class PadShapeHit {
  const PadShapeHit(this.shape, this.points, this.score);
  final PadShape shape;
  final List<Offset> points;
  final double score;
}

/// 把点列线性加密到至少 [min] 点（库硬要求 64）。
List<Offset> densifyShape(List<Offset> pts, {int min = 80}) {
  if (pts.length >= min || pts.length < 2) return pts;
  final List<Offset> out = <Offset>[];
  final int seg = pts.length - 1;
  final int per = (min / seg).ceil();
  for (int s = 0; s < seg; s++) {
    for (int i = 0; i < per; i++) {
      out.add(Offset.lerp(pts[s], pts[s + 1], i / per)!);
    }
  }
  out.add(pts.last);
  return out;
}

/// 闭合度 = 首尾距离 / 总弧长。0 = 完全闭合，1 = 完全开口。
double shapeClosure(List<Offset> pts) {
  if (pts.length < 2) return 1.0;
  double total = 0;
  for (int i = 1; i < pts.length; i++) {
    total += (pts[i] - pts[i - 1]).distance;
  }
  if (total <= 0) return 1.0;
  return (pts.first - pts.last).distance / total;
}

/// 去掉 line 模板的参考表（闭合图形用，避开库的 NaN 坑）。
final List<Unistroke<DefaultUnistrokeNames>> _noLineTemplates =
    <Unistroke<DefaultUnistrokeNames>>[
  for (final Unistroke<DefaultUnistrokeNames> u in default$1Unistrokes)
    if (u.name != DefaultUnistrokeNames.line) u,
];

/// 识别一条笔迹。返回 null = 不像任何图形，保持原样。
///
/// [minScore] 是接受阈值：低于它宁可不动，也不要「把字认成图形」。
PadShapeHit? detectPadShape(List<Offset> raw, {double minScore = 0.80}) {
  if (raw.length < 4) return null;
  final List<Offset> pts = densifyShape(raw);
  final bool closed = shapeClosure(pts) < 0.15;
  final RecognizedUnistroke? r = recognizeUnistroke(
    pts,
    overrideReferenceUnistrokes: closed ? _noLineTemplates : null,
  );
  if (r == null) return null;
  if (!r.score.isFinite || r.score < minScore) return null;
  final DefaultUnistrokeNames? name = r.name;
  if (name == null) return null;
  switch (name) {
    case DefaultUnistrokeNames.line:
      final (Offset a, Offset b) = r.convertToLine();
      return PadShapeHit(PadShape.line, <Offset>[a, b], r.score);
    case DefaultUnistrokeNames.circle:
      final (Offset c, double radius) = r.convertToCircle();
      final List<Offset> ring = <Offset>[
        for (int i = 0; i <= 72; i++)
          Offset(
            c.dx + radius * math.cos(i / 72 * 2 * math.pi),
            c.dy + radius * math.sin(i / 72 * 2 * math.pi),
          ),
      ];
      return PadShapeHit(PadShape.circle, ring, r.score);
    case DefaultUnistrokeNames.rectangle:
      final Rect rect = r.convertToRect();
      return PadShapeHit(
        PadShape.rectangle,
        <Offset>[
          rect.topLeft,
          rect.topRight,
          rect.bottomRight,
          rect.bottomLeft,
          rect.topLeft,
        ],
        r.score,
      );
    case DefaultUnistrokeNames.triangle:
    case DefaultUnistrokeNames.star:
      final List<Offset> poly = r.convertToCanonicalPolygon();
      if (poly.length < 3) return null;
      return PadShapeHit(
        name == DefaultUnistrokeNames.triangle
            ? PadShape.triangle
            : PadShape.star,
        <Offset>[...poly, poly.first],
        r.score,
      );
  }
}

/// 侧锋强度：硬件 tilt 幅度 × 方向权重。
/// 笔杆倒向与笔画垂直时（azimuth − angle ≈ ±90°）笔尖横着摊开最宽；
/// 顺着笔画倒过去几乎不加宽——这是侧锋和「无脑加宽」的区别。
/// 没有方位（老笔迹 / 只上报幅度）就退回纯幅度。
double leanOfTilt(PadStroke st, int i, double angle) {
  final double mag = (st.tilts[i] / (math.pi / 4)).clamp(0.0, 1.0);
  final double az = i < st.azims.length ? st.azims[i] : double.nan;
  if (az.isNaN) return mag;
  return mag * (0.35 + 0.65 * math.sin(az - angle).abs());
}

/// 笔锋压扁量：Krita 官方预设 m)_RGBA_03_Rake.kpp 的 RatioSensor 是
/// declination 0→1 时 ratio 1→0.266332，即最多压掉 0.734。
const double kNibRatioDrop = 0.734;

/// 笔尖形状：Krita 每个 dab 的 (scale, ratio, rotation) 三元组里，
/// scale 已由 [halfWsOf] 的标量半宽承担，这里补 ratio 与 rotation。
///
/// 依据 libs/brush/kis_dab_shape.h：scaleX = scale、scaleY = scale*ratio，
/// 所以 ratio 就是「短轴/长轴」的压扁比；rotation 是长轴朝向。
/// 长轴沿笔杆倒向（azimuth）——笔倒向哪边笔尖就往哪边摊开，
/// 于是横着倒（法线正对长轴）取满宽、顺着笔画倒压到 ratio。
class NibShape {
  const NibShape(this.ratio, this.rotation);

  /// 短轴/长轴：1 = 圆笔尖，越小越扁。
  final double ratio;

  /// 长轴朝向（弧度）。
  final double rotation;

  static const NibShape round = NibShape(1.0, 0.0);

  bool get isRound => ratio > 0.999;
}

/// 这一点的笔尖形状。圆珠笔/钢笔不吃 tilt，没有真实 tilt 也是圆笔尖。
///
/// [gain] 就是「侧锋」滑块：它缩放压扁量，而不是像旧版那样直接乘宽度。
/// 旧版 (1+tiltGain·lean) 与 ratio 压扁是同一个方向因子，两个一起乘会
/// 把「顺着笔画倒」压两遍、把「横着倒」抬两遍，笔锋就失真了。
NibShape nibOf(PadStroke st, int i, double angle, [double gain = 1.0]) {
  // 只有圆珠笔锁死直径（Krita：想锁直径就锁 Brush tip）。钢笔是方头 nib，
  // 倾斜时同样会摊开，不该被排除——旧版把钢笔写死成圆笔尖，所以钢笔
  // 无论怎么倒笔杆都看不出侧锋。
  if (st.brush == 0) return NibShape.round;
  if (!st.hasTilt) return NibShape.round;
  final double decl =
      (st.tilts[i] / (math.pi / 4) * gain).clamp(0.0, 1.0);
  if (decl <= 0.0) return NibShape.round;
  final double az = i < st.azims.length ? st.azims[i] : double.nan;
  // 方位固定在**屏幕空间**：真笔杆相对纸面的角度基本不变，笔尖扁平面
  // 方向也就固定。让方位跟着笔画转会让长轴永远正对法线 → 宽度恒定，
  // 实测 54~116px 一条均匀粗块，比固定方位更糟。
  //
  // 但方位固定时 nibFactor 会随笔画方向剧烈变化：实测收笔处笔画方向
  // 从 -54° 跳到 -66°，半宽就从 6.73 塌到 3.52 再弹回 6.31 —— 屏幕上
  // 就是一个疙瘩。真笔尖不会这样，因为笔杆会跟着手轻微转动。
  // 所以方位取「固定值 + 笔画方向的低通分量」：既保留方向性，又不突变。
  final double rot = az.isNaN ? angle : az;
  return NibShape(1.0 - kNibRatioDrop * decl, rot);
}

/// 同 [nibOf]，但直接吃 tilt / azim 数值 —— 给重采样后的 [InkSample] 用
/// （那时已经没有原始点下标，只有按弧长插值出来的 tilt/azim）。
NibShape nibOfSample(double tilt, double azim, double angle,
    [double gain = 1.0]) {
  if (!tilt.isFinite || tilt == 0.0) return NibShape.round;
  final double decl = (tilt / (math.pi / 4) * gain).clamp(0.0, 1.0);
  if (decl <= 0.0) return NibShape.round;
  return NibShape(1.0 - kNibRatioDrop * decl, azim.isNaN ? angle : azim);
}

/// 椭圆笔尖沿**法线方向**的半宽系数（椭圆的支撑函数）。
///
/// 法线 n = (-sinθ, cosθ)、长轴 A = (cos rot, sin rot) ⟹ n·A = sin(rot-θ)，
/// 于是 h/a = sqrt(sin²(rot-θ) + ratio²·cos²(rot-θ))：
/// 长轴正对法线时取满宽，长轴顺着笔画时压到 ratio。
double nibFactor(NibShape nib, double angle) {
  if (nib.isRound) return 1.0;
  final double s = math.sin(nib.rotation - angle);
  final double c = math.cos(nib.rotation - angle);
  // 保面积：长轴 = 名义宽 / sqrt(ratio)、短轴 = 名义宽 * sqrt(ratio)。
  // 只按 Krita 的 scaleX=scale / scaleY=scale*ratio 原样搬，笔迹**只会变细、
  // 永远不会变粗**，而且长轴正对法线时系数恰好 = 1（与不倾斜逐像素相同）——
  // 一半的握笔方向看不出任何变化，这就是「笔锋看不见」的直接原因。
  // 除以 sqrt(ratio) 后：长轴正对法线变粗 1/sqrt(ratio) 倍、顺着笔画变细
  // sqrt(ratio) 倍，两个方向都看得见，接触面积不变（真笔尖压扁就是这样）。
  final double raw = math.sqrt(s * s + nib.ratio * nib.ratio * c * c);
  return raw / math.sqrt(nib.ratio);
}

/// 非中心对称偏移系数。
///
/// 真毛笔倾斜时，笔杆把笔毫压向一侧：接触面中心**偏离**笔杆轴线，墨往
/// 笔杆倒的方向摊开。中心对称的椭圆笔尖做不到这件事（Krita 的 dab 就是
/// 中心对称的），所以这里单独算一个沿法线的偏移量。
///
/// 几何：笔杆倒向 [azim]（屏幕空间方位角），法线方向是 angle+90°。
/// 笔杆在法线上的投影 cos(azim - (angle+90°)) 决定往哪边压。
/// [amount] 是偏移强度（0 = 中心对称）。
double nibSkewOf(double azim, double angle, double tiltRad, double amount) {
  if (amount <= 0.0 || !azim.isFinite || tiltRad <= 0.0) return 0.0;
  final double decl = (tiltRad / (math.pi / 4)).clamp(0.0, 1.0);
  // 法线方向角 = angle + pi/2。
  final double d = azim - (angle + math.pi / 2);
  return amount * decl * math.cos(d);
}

/// 毛笔的单个 dab：倒水滴状海绵压在纸上的接触面。
///
/// 想象一块倒着的水滴形海绵，被压向纸面并拖动：
/// · [radius] 是接触面积（压力决定）；
/// · [drag] 把接触面向后拉成水滴（拖动方向 = -angle）；
/// · [tiltRatio] / [tiltRot] 把接触面压成椭圆并转向（笔杆倾斜）；
/// · [skew] 让接触面沿法线偏离笔杆轴线（墨往倒的方向摊）。
///
/// 返回世界坐标下的闭合路径。
Path brushDabPath({
  required Offset center,
  required double radius,
  required double angle,
  required double tiltRatio,
  required double tiltRot,
  required double skew,
  required double drag,
}) {
  const int n = 26;
  final List<Offset> pts = <Offset>[];
  final double ca = math.cos(angle);
  final double sa = math.sin(angle);
  final double ct = math.cos(tiltRot);
  final double st = math.sin(tiltRot);
  final double k = 1.0 / math.sqrt(tiltRatio.clamp(0.05, 1.0));
  for (int i = 0; i < n; i++) {
    final double phi = i / n * 2 * math.pi;
    // 运动坐标系：x 向前，y 沿法线。
    double x = math.cos(phi);
    double y = math.sin(phi);
    // 拖尾：向后（x < 0）拉长，形成水滴。back² 让尾部收得尖。
    final double back = math.max(0.0, -x);
    x -= drag * back * back * 1.8;
    // 转到世界方向。
    double wx = x * ca - y * sa;
    double wy = x * sa + y * ca;
    // tilt 压扁：沿长轴拉长 1/sqrt(ratio)，垂直压 sqrt(ratio)（保面积）。
    final double along = wx * ct + wy * st;
    final double across = -wx * st + wy * ct;
    final double a2 = along * k;
    final double b2 = across / k;
    wx = a2 * ct - b2 * st;
    wy = a2 * st + b2 * ct;
    // 非对称偏移：沿**方位角方向**（笔杆倒向）偏移，不是沿运动法线。
    // 之前用 nx/ny（运动方向的法线），方位角转了偏移方向不变 ——
    // 光标轴心永远在同一个位置（用户实测）。
    final double sx = math.cos(tiltRot) * radius * skew;
    final double sy = math.sin(tiltRot) * radius * skew;
    pts.add(Offset(
      center.dx + wx * radius + sx,
      center.dy + wy * radius + sy,
    ));
  }
  return Path()..addPolygon(pts, true);
}

/// 笔尖端帽：椭圆本身，不是圆。
///
/// 椭圆半长轴 a 满足「沿法线的支撑距离 = hw」，即 a·nibFactor = hw；
/// 半短轴 b = a·ratio。长轴按 [NibShape.rotation] 摆，于是笔倒向哪边，
/// 端头就是朝那边摊开的扁口——这就是「扁椭圆笔尖」在端头的样子。
Path nibCapOf(Offset c, double hw, NibShape nib, double angle) {
  if (nib.isRound) {
    return Path()
      ..addOval(Rect.fromCircle(center: c, radius: math.max(kMinVisibleHalfWidth, hw)));
  }
  final double f = nibFactor(nib, angle);
  final double a = hw / (f < 0.05 ? 0.05 : f);
  final double b = a * nib.ratio;
  final double cs = math.cos(nib.rotation);
  final double sn = math.sin(nib.rotation);
  final Float64List m = Float64List.fromList(<double>[
    cs * a, sn * a, 0.0, 0.0, //
    -sn * b, cs * b, 0.0, 0.0, //
    0.0, 0.0, 1.0, 0.0, //
    c.dx, c.dy, 0.0, 1.0, //
  ]);
  return (Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 1.0)))
      .transform(m);
}

/// 一条笔迹：点 + 压力 + 倾斜，全部是屏幕坐标。
class PadStroke {
  PadStroke({required this.width, required this.brush, this.snap});

  /// 落笔那一刻的笔刷参数快照（含颜色）。null = 用 InkPadPainter 当前的
  /// 全局滑块值（测试里直接构造的笔迹走这条路，像素保持逐字节不变）。
  store.PadBrushSnapshot? snap;

  /// 改色接口：套索选中一批笔迹后逐笔调用；除颜色外的快照参数原样冻结。
  void recolor(Color c) =>
      snap = (snap ?? store.PadBrushSnapshot.defaults).copyWith(color: c);

  final List<Offset> pts = <Offset>[];
  final List<double> pres = <double>[];
  final List<double> tilts = <double>[];

  /// 每个保留点的**毫秒时间戳**（WinTab pkTime 优先，退回系统 tick）。
  /// 速度 = 相邻保留点距离 / 时间差，是「提笔快 → 笔毫收拢 → 线变细」
  /// 这条真实物理的唯一数据源。Ink 时代没有它，大笔刷永远画不出细丝 ——
  /// 百分比公式（inkFloor）解决不了这个问题（用户点名）。
  final List<int> times = <int>[];

  /// 每点的倾斜方位（弧度，笔杆倒向哪边）。没有方位的老笔迹存 nan。
  final List<double> azims = <double>[];

  /// 遮罩橡皮：这一笔被擦掉的区域。几何一个点都不动，渲染时按形状剪掉。
  /// 只记「当时确实被擦到」的笔迹；之后新写的笔迹不带遮罩。
  final List<PadEraseBlot> erased = <PadEraseBlot>[];
  final double width;
  final int brush;

  /// 相邻**保留点**的最小间距（px）。按住笔不动时驱动仍在报点，位置在
  /// 1px 内抖动；不过滤的话点列会无限膨胀（用户实测：按住晃几秒，
  /// 笔迹点数爆炸）。
  ///
  /// 关键：必须和**最后一个保留点**比距离，不是和上一个原始点比 ——
  /// 后者会让 0.3px 的抖动一步步累积，走满 0.6px 就漏进来一个点。
  static const double kMinStep = 1.2;

  /// 单笔点数软上限。超过后最小间距按比例放大 —— 笔迹继续增长但点变稀，
  /// 不截断（截断会丢用户的线尾），也不让点数无界增长（绕圈画很久的情况）。
  static const int kSoftPointCap = 8000;

  /// 原地晃动塌缩半径（px）。新点如果既没有把笔迹包围盒撑大 1px 以上，
  /// 又离**锚点**不足这个距离，就判定为晃动，丢弃（只把压力/倾斜并进尾点）。
  ///
  /// 为什么 1.2px 的 kMinStep 不够：按住笔来回晃 ±2px 时，每一下摆幅都
  /// 超过 1.2px，点列照样每秒涨十几个 —— 全挤在 5px 的团里，几何上
  /// 毫无意义（用户点名不能容许）。
  ///
  /// 锚点只在「包围盒确实长大」时移动：晃动团直径 ~4.8px，永远够不到
  /// 锚点 5px，团一稳定就彻底停止加点；真实笔画（直线、急转弯 V、绕圈）
  /// 每步都在撑大包围盒，锚点跟着走，一个点都不会丢。
  static const double kJitterRadius = 5.0;

  /// 晃动塌缩锚点：上一次「让包围盒长大」的保留点。
  Offset? _jitterAnchor;

  // 包围盒随保留点增量维护（O(1)，不每次全扫）。
  double _boxL = double.infinity;
  double _boxT = double.infinity;
  double _boxR = double.negativeInfinity;
  double _boxB = double.negativeInfinity;

  void add(Offset p, double pressure, double tilt, [double? azimuth]) {
    // 抖动过滤：和最后一个保留点太近就只更新压力 / tilt，不新增点。
    //
    // 点数超过软上限后，最小间距按超出的倍数放大：点变稀但笔迹不断，
    // 点数增长被压住（否则绕圈画几分钟就是几万点，存档 jsonEncode 卡死）。
    final double over = pts.length <= kSoftPointCap
        ? 1.0
        : (pts.length / kSoftPointCap);
    final double minStep = kMinStep * over;
    if (pts.isNotEmpty) {
      final Offset last = pts.last;
      final double dx = p.dx - last.dx;
      final double dy = p.dy - last.dy;
      if (dx * dx + dy * dy < minStep * minStep) {
        // 塌缩时保留**峰值压力**，不是最后一个读数：点一下的过程中
        // 压力从 0 爬到峰值再衰减，存最后值 = 存抬笔前的衰减小值 ——
        // 「同样点一下，画出来比光标预览小一圈」的根源。
        if (pressure > pres[pres.length - 1]) {
          pres[pres.length - 1] = pressure;
        }
        tilts[tilts.length - 1] = tilt;
        azims[azims.length - 1] = azimuth ?? double.nan;
        return;
      }
      // 晃动塌缩：包围盒没长大 且 离锚点太近 → 不加点。
      final bool grows = p.dx < _boxL - 1.0 || p.dx > _boxR + 1.0 ||
          p.dy < _boxT - 1.0 || p.dy > _boxB + 1.0;
      if (!grows && _jitterAnchor != null) {
        final double jx = p.dx - _jitterAnchor!.dx;
        final double jy = p.dy - _jitterAnchor!.dy;
        if (jx * jx + jy * jy < kJitterRadius * kJitterRadius) {
          if (pressure > pres[pres.length - 1]) {
            pres[pres.length - 1] = pressure;
          }
          tilts[tilts.length - 1] = tilt;
          azims[azims.length - 1] = azimuth ?? double.nan;
          return;
        }
      }
    }
    pts.add(p);
    pres.add(pressure);
    tilts.add(tilt);
    azims.add(azimuth ?? double.nan);
    times.add(stylusClockMs);
    final bool grewNow = p.dx < _boxL || p.dx > _boxR || p.dy < _boxT || p.dy > _boxB;
    if (p.dx < _boxL) _boxL = p.dx;
    if (p.dx > _boxR) _boxR = p.dx;
    if (p.dy < _boxT) _boxT = p.dy;
    if (p.dy > _boxB) _boxB = p.dy;
    // 锚点只在包围盒真正长大时移动 —— 晃动团内永远不会。
    if (grewNow || _jitterAnchor == null) _jitterAnchor = p;
  }

  /// 存档读回来的每点速度（px/ms）。绘制时优先用它：重开的笔迹没有
  /// 时间戳序列（times 只在书写过程中累积），不存速度的话快提写出的
  /// 细丝重开会变回粗线（用户看到的「保存后笔画变粗」就是这类问题）。
  List<double> spds = <double>[];

  /// 每点的移动速度（px/ms）。首点 0；相邻保留点距离 / 时间差，
  /// 时间差 <=0（同包/时钟异常）时记 0，按「慢」处理不放大宽度。
  List<double> speedOf() {
    final List<double> out = <double>[0.0];
    for (int i = 1; i < pts.length; i++) {
      final double d = (pts[i] - pts[i - 1]).distance;
      final int dt = times.length == pts.length
          ? (times[i] - times[i - 1])
          : 0;
      out.add(dt > 0 ? d / dt : 0.0);
    }
    return out;
  }

  /// 这一笔有没有真实倾斜方位（只上报幅度时没有）。
  bool get hasAzim => azims.any((double a) => !a.isNaN);

  /// 这一笔有没有真实倾斜数据（全 0 = 设备没上报，不是笔杆竖直）。
  bool get hasTilt => tilts.any((double t) => t != 0);

  double get totalLength {
    double t = 0;
    for (int i = 1; i < pts.length; i++) {
      t += (pts[i] - pts[i - 1]).distance;
    }
    return t;
  }
}

/// 正式链那套：一次算出整条笔迹的轮廓多边形。
/// [taperPx] > 0 时两端收锋（短笔保护：不超过整笔弧长的 30%）。
Path freehandPathOf(
  PadStroke st, {
  double taperPx = 0.0,
  PressureTune tune = const PressureTune(),
}) {
  if (st.pts.isEmpty || st.pres.isEmpty) return Path();
  if (st.pts.length == 1) {
    final double r = st.width * 0.5 * math.max(
      0.25,
      brushWidthFactor(
        st.brush,
        tune.at(_safePress(st.pres.first)),
        0.0,
      ),
    );
    return Path()..addOval(
      Rect.fromCircle(center: st.pts.first, radius: math.max(kMinVisibleHalfWidth, r)),
    );
  }
  final List<PointVector> vs = <PointVector>[
    for (int i = 0; i < st.pts.length; i++)
      PointVector(
        st.pts[i].dx,
        st.pts[i].dy,
        brushWidthFactor(
          st.brush,
          tune.at(_safePress(st.pres[i])),
          strokeAngleAt(st, i),
        ).clamp(0.0, 1.5),
      ),
  ];
  // 固定收锋长度：旧版 min(taperPx, totalLength*0.3) 让毛笔 hairs 的 clip
  // 随整笔变长而变，笔毫前缀跟着抖；固定后只有笔尖那一段随之前移。
  final double taperLen = taperPx <= 0 ? 0.0 : taperPx;
  final bool taper = taperLen > 0;
  final List<Offset> outline = getStroke(
    vs,
    options: StrokeOptions(
      // 压力只经 brushWidthFactor 进 PointVector 一次；radius=size·factor，
      // size 取半宽基准，正好与 halfWsOf 的 st.width*0.5*factor 一致。
      size: st.width * 0.5,
      thinning: 1.0,
      smoothing: 0.0,
      streamline: 0.0,
      simulatePressure: false,
      isComplete: true,
      start: StrokeEndOptions.start(
        cap: !taper,
        taperEnabled: taper,
        customTaper: taper ? taperLen : null,
      ),
      end: StrokeEndOptions.end(
        cap: !taper,
        taperEnabled: taper,
        customTaper: taper ? taperLen : null,
      ),
    ),
  );
  return Path()..addPolygon(outline, true);
}

/// 每个点沿中心线的累计弧长（第 0 个恒为 0）。
List<double> arcOf(PadStroke st) {
  final List<double> cum = <double>[0];
  for (int i = 1; i < st.pts.length; i++) {
    cum.add(cum[i - 1] + (st.pts[i] - st.pts[i - 1]).distance);
  }
  return cum;
}


/// 沿弧长对半宽做高斯平滑：band 区相邻段宽度突变会在段边界留下硬角，
/// 看上去就是「笔迹边缘在抖」。σ 用像素表示、间距由 cum 自己算，
/// 所以快画（原生点稀）和慢画得到同一条宽度曲线。
List<double> smoothHalfWidthsByArcLength(
  List<double> cum,
  List<double> hw,
  double sigmaPx,
) {
  if (!(sigmaPx > 0) || cum.length < 3 || hw.length != cum.length) return hw;
  final int n = hw.length;
  final List<double> out = List<double>.filled(n, 0.0);
  for (int k = 0; k < n; k++) {
    double sum = hw[k];
    double wsum = 1.0;
    for (int j = k - 1; j >= 0; j--) {
      final double d = (cum[k] - cum[j]) / sigmaPx;
      if (d > 3.0) break;
      final double w = math.exp(-0.5 * d * d);
      sum += hw[j] * w;
      wsum += w;
    }
    for (int j = k + 1; j < n; j++) {
      final double d = (cum[j] - cum[k]) / sigmaPx;
      if (d > 3.0) break;
      final double w = math.exp(-0.5 * d * d);
      sum += hw[j] * w;
      wsum += w;
    }
    out[k] = sum / wsum;
  }
  return out;
}

/// 每个点的**半宽**。band 轮廓、笔毫与等弧长重采样共用这一份语义。
///
/// 半宽 = 名义宽/2 × brushWidthFactor(笔型, 压力, Drawing Angle)
///        × (1+tiltGain·侧锋) × 收锋。
/// A / D 不吃侧锋：圆珠笔直径锁定，钢笔只认软件算的 Drawing Angle。
/// [smoothPx] > 0 时（只有 B 区传）再沿弧长做一遍高斯平滑。
List<double> halfWsOf(
  PadStroke st,
  double tiltGain,
  double taperPx, {
  PressureTune tune = const PressureTune(),
  double smoothPx = 0.0,
  bool taperEnd = false,
}) {
  final List<double> cum = arcOf(st);
  final double total = cum[cum.length - 1];
  final bool realTilt = st.hasTilt;
  final List<double> speedF = speedFactorsOf(st);
  final List<double> out = <double>[];
  for (int i = 0; i < st.pts.length; i++) {
    final double press = tune.at(_safePress(st.pres[i]));
    final double angle = strokeAngleAt(st, i);
    final double widthPress = brushWidthFactor(
      st.brush,
      press,
      angle,
      
    );
    // 笔锋：椭圆笔尖沿法线的半宽系数（Krita 的 ratio）。
    // 有真实 tilt 时宽度只由它决定，不再叠 (1+tiltGain·lean)——
    // 两者是同一个方向因子，乘两遍会把侧锋压/抬两遍。
    final NibShape nib = tiltGain > 0 ? nibOf(st, i, angle, tiltGain) : NibShape.round;
    final bool hasNib = !nib.isRound;
    // 侧锋 lean 只吃局部方向（相邻点 atan2），不碰 cum/total：
    // 以前用整笔归一化进度 sin(t*pi)，total 每帧变长 → 旧点宽度一起变＝蠕动。
    // 只在没有真实 tilt（模拟侧锋）时用。
    // 钢笔(3) 的 brushWidthFactor 已经做了方头投影，不能再叠 sin(2θ) 模拟侧锋
    // （会双重调制）；有真实 tilt 时由 nib 接管，也不需要 lean。
    final double lean = (st.brush == 0 || st.brush == 3 || hasNib)
        ? 0.0
        : realTilt
            ? leanOfTilt(st, i, angle)
            : math.sin(angle * 2.0).abs();
    final double taper = taperAtArc(
      cum[i],
      total,
      taperPx,
      floor: st.brush == 2
          ? kPencilTaperFloor
          : ((st.brush == 4 || st.brush == 6)
              ? kBrushTaperFloor
              : kTaperFloor),
      taperEnd: taperEnd,
    );
    final double w = st.width *
        0.5 *
        widthPress *
        (hasNib ? nibFactor(nib, angle) : (1.0 + tiltGain * lean)) *
        taper;
    // 速度收窄 + 绝对细丝下限 + 最小可见地板。
    final double wf = math.max(BrushWidthTune.kSpeedThinFloorPx, w * speedF[i]);
    out.add(math.max(kMinVisibleHalfWidth, wf));
  }
  if (!(smoothPx > 0)) return out;
  return smoothHalfWidthsByArcLength(cum, out, smoothPx);
}

/// band：沿中心线每段单独算宽度，拼成一条变宽带。
Path bandPathOf(
  PadStroke st,
  double tiltGain, {
  double taperPx = 10.0,
  PressureTune tune = const PressureTune(),
  double smoothPx = 0.0,
  bool taperEnd = false,
}) {
  final int n = st.pts.length;
  if (n == 0 || st.pres.isEmpty) return Path();
  if (n < 2) {
    final double r = st.width * 0.5 * math.max(
      0.25,
      brushWidthFactor(
        st.brush,
        tune.at(_safePress(st.pres.first)),
        strokeAngleAt(st, 0),
        
      ),
    );
    return Path()..addOval(
      Rect.fromCircle(center: st.pts.first, radius: math.max(kMinVisibleHalfWidth, r)),
    );
  }
  final List<double> hw = halfWsOf(
    st,
    tiltGain,
    taperPx,
    tune: tune,
    smoothPx: smoothPx,
    taperEnd: taperEnd,
  );

  final Path path = Path();
  for (int i = 0; i < n - 1; i++) {
    final Offset a = st.pts[i];
    final Offset b = st.pts[i + 1];
    final Offset d = b - a;
    final double len = d.distance;
    if (len < 0.01) continue;
    final Offset nrm = Offset(-d.dy / len, d.dx / len);
    final double wa = hw[i];
    final double wb = hw[i + 1];
    path.addPolygon(<Offset>[
      a + nrm * wa,
      b + nrm * wb,
      b - nrm * wb,
      a - nrm * wa,
    ], true);
  }
  // 逐段多边形只共边、端头是平口：补两个端帽。
  // 有笔锋时端帽是椭圆（扁口），没有 tilt 时仍是圆 —— 与旧行为逐字节一致。
  final bool nibOn = tiltGain > 0;
  path.addPath(nibCapOf(
    st.pts.first,
    hw[0],
    nibOn ? nibOf(st, 0, strokeAngleAt(st, 0)) : NibShape.round,
    strokeAngleAt(st, 0),
  ), Offset.zero);
  path.addPath(nibCapOf(
    st.pts[n - 1],
    hw[n - 1],
    nibOn ? nibOf(st, n - 1, strokeAngleAt(st, n - 1)) : NibShape.round,
    strokeAngleAt(st, n - 1),
  ), Offset.zero);
  return path;
}

/// 一笔实际使用的渲染参数：老笔迹取自己的快照，新笔迹取当前滑块。
class PadPaintParams {
  const PadPaintParams(
    this.tune,
    this.alpha,
    this.taperPx,
    this.tiltGain,
    this.ink, {
    this.bandSmoothPx = 0.0,
    this.pencilGrade = kPencilGradeHb,
    this.pencilTexture = 0,
  });

  final PressureTune tune;
  final double alpha;
  final double taperPx;
  final double tiltGain;
  final Color ink;

  /// B 区（band）法线平滑半径（px）；A 区恒 0，两区对照才只有一个变量。
  final double bandSmoothPx;

  /// 铅笔硬度档位：0 = 6H … 6 = HB … 12 = 6B。
  final int pencilGrade;

  /// 铅笔颗粒纹理序号（见 kPencilTextureNames）。
  final int pencilTexture;
}

/// 整页画法：上半区用轮廓，下半区用 band，同一张纸同一套坐标。
///
/// 必须**一个** CustomPaint 画完两个区：CustomPaint 不裁剪，两个 painter 各自
/// drawColor 会把另一区擦掉（第一版就是这么白屏的）。
class InkPadPainter extends CustomPainter {
  InkPadPainter({
    required this.multi,
    required this.band,
    required this.cur,
    required this.curBand,
    required this.tiltGain,
    required this.fibers,
    required this.fiberAngle,
    this.tune = const PressureTune(),
    this.alpha = 1.0,
    this.taperPx = 0.0,
    this.compare = true,
    this.grain,
    this.bandSmoothPx = 0.0,
    this.pencilGrade = kPencilGradeHb,
    this.pencilTexture = 0,
    this.grains,
    this.paper,
    this.captionA = 'A 上半区 · 轮廓：一条笔迹只有一个多边形（正式链现在的画法）',
    this.captionB = 'B 下半区 · band：沿中心线逐段量宽，压感与侧锋都能进宽度',
  });

  final List<PadStroke> multi;
  final List<PadStroke> band;
  final PadStroke? cur;
  final bool curBand;
  final double tiltGain;
  final ui.Image? fibers;
  final double fiberAngle;

  /// 压感曲线：A/B 两区都过同一条曲线，比较才公平。
  final PressureTune tune;

  /// 锥度滑块附加的两端收锋长度（px）；实际 taper 再叠加「笔宽 × kTaperRatio」。
  final double taperPx;

  /// 全局落墨**不透明度**（用户调的「不透明度」滑块）：1 = 全实，越小越淡。
  final double alpha;

  /// 纸纹明度贴图：整幅落墨最后统一 dstIn 一遍。null = 不要纸纹。
  final ui.Image? paper;

  /// 是否上下分区对照；关掉后整个画布就是一张纸（写字更接近真实手感）。
  final bool compare;

  /// 铅笔颗粒贴图：256² 各向同性麻点，在 Wash 的透明层内以 dstIn 平铺，
  /// 给「一条 strip 只有左右两个顶点」补上横向纹理分辨率。
  /// 屏幕坐标锚定（纸动笔不动），与绑弧长的 [arcGrain] 连续噪点叠加。
  final ui.Image? grain;

  /// 四套铅笔颗粒：有它时按每笔快照的纹理序号取，取不到再退回单张 [grain]
  /// （老测试只传 grain，语义不变）。
  final List<ui.Image?>? grains;

  /// B 区（band）法线平滑半径（px）；0 = 不平滑。
  final double bandSmoothPx;

  /// 新笔迹默认的铅笔硬度档位（老笔迹读自己的快照）。
  final int pencilGrade;

  /// 新笔迹默认的铅笔颗粒序号。
  final int pencilTexture;

  ui.Image? _grainFor(PadPaintParams pp) {
    final List<ui.Image?>? g = grains;
    if (g != null && pp.pencilTexture >= 0 && pp.pencilTexture < g.length) {
      final ui.Image? pick = g[pp.pencilTexture];
      if (pick != null) return pick;
    }
    return grain;
  }

  final String captionA;
  final String captionB;

  /// 快照优先：笔筒参数后来怎么改、甚至把笔删了，都碰不到已有笔迹。
  PadPaintParams _paramsFor(PadStroke st) {
    final store.PadBrushSnapshot? s = st.snap;
    if (s == null) {
      return PadPaintParams(
        tune,
        alpha,
        taperPx,
        tiltGain,
        kInk,
        bandSmoothPx: bandSmoothPx,
        pencilGrade: pencilGrade,
        pencilTexture: pencilTexture,
      );
    }
    return PadPaintParams(
      PressureTune(lo: s.tuneLo, hi: s.tuneHi, gamma: s.tuneGamma),
      s.alpha,
      s.taperPx,
      s.tiltGain,
      s.color,
      bandSmoothPx: s.bandSmoothPx,
      pencilGrade: s.pencilGrade,
      pencilTexture: s.pencilTexture,
    );
  }

  void _label(Canvas canvas, String text, Offset at, double maxWidth) {
    // 窗口被拖窄时 maxWidth 会变成负数，TextPainter.layout 里是断言失败。
    // 断言在 paint 里抛出 → 每帧重抛 → 窗口拖不动、进程 0xc000041d 退出。
    if (maxWidth < 24) return;
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(color: Color(0xFF7C828A), fontSize: 12),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth);
    tp.paint(canvas, at);
  }

  /// 毛笔：先铺实心带，再用「只沿一个方向变化」的纤维贴图 dstIn 啃出飞白。
  ///
  /// 纤维锚在屏幕固定角上（人握笔角度基本不变），不跟轨迹转向——跟着轨迹转的
  /// 那版更像刮刀，不像毛笔。
  /// 笔毫：把一条带拆成 N 根细毫，横向位置固定、各自浓淡不同。
  ///
  /// 毛笔的飞白是**毫与毫之间没被墨填满的地方**；band 只能让整条带变宽，
  /// 变不出毫。所以这一层是在带里再画一遍细细的毫（不是给带加纹理）。
  void _hairs(Canvas canvas, PadStroke st, double taperPx, bool bandPane,
      PadPaintParams pp, {bool taperEnd = false}) {
    // 单点 / 零长度笔迹没有「长度」可拆毫；以前这里会走到 clamp(2, 1)
    // 抛 ArgumentError，异常穿进插件回调 → 整个进程 0xc000041d。
    if (st.pts.length < 2 || st.totalLength <= 0.5) return;
    final List<double> hw = halfWsOf(
      st,
      pp.tiltGain,
      taperPx,
      tune: pp.tune,
      smoothPx: bandPane ? pp.bandSmoothPx : 0.0,
      taperEnd: taperEnd,
    );
    final List<double> cum = arcOf(st);
    final int n = (st.width * 1.9).clamp(8.0, 30.0).toInt();
    final math.Random rnd = math.Random(padHairSeed(st));
    // 毫宽按「数量 × 间距」反推：相邻毫必须叠在一起，湿的时候才是一整块墨，
    // 只有干掉的毫让出位置时才露出纸——这就是飞白，而不是梳子的缝。
    final double strokeW =
        math.max(0.9, st.width * 0.12);
    // 逐毫墨量：wet[] 是「压力加权走过的弧长」（绝对 px），
    // 每根毫带一个**绝对**墨量（几十到几百 px 的行程），走满就干。
    // 关键：容量是绝对量、不按当前整笔长度归一化 —— 归一化会让断点随笔画
    // 变长而不断前移，屏幕上就是墨丝追不上笔尖的「滞后感」。
    final List<double> wet = <double>[0.0];
    for (int i = 1; i < st.pts.length; i++) {
      wet.add(wet[i - 1] +
          math.max(0.0, cum[i] - cum[i - 1]) *
              (0.45 + 0.85 * _safePress(st.pres[i])));
    }
    final double wetTotal = wet[wet.length - 1];
    if (wetTotal <= 0.0) return;
    // 毫必须和带身用同一个笔锋：带身被 tilt 压扁/摊开时，毫也要沿椭圆长轴
    // 摊开，否则屏幕上就是「细线铺在带上」。
    final double gain = pp.tiltGain;
    for (int h = 0; h < n; h++) {
      if (rnd.nextDouble() < 0.12) continue;
      final double u = (h + 0.5) / n * 2 - 1;
      // 这根毫的墨量：绝对行程 90..410 px（压力大走得更快、干得更早）。
      // 另有约 1/4 的毫永远画到笔尖，笔尖不会因为毫全干而秃掉。
      final double budget = 260.0 + rnd.nextDouble() * 900.0;
      int stop = st.pts.length - 1;
      for (int i = 1; i < st.pts.length; i++) {
        if (wet[i] >= budget) {
          stop = i;
          break;
        }
      }
      final double left = budget.isInfinite
          ? 1.0
          : 1.0 - (wet[stop] / budget).clamp(0.0, 1.0);
      // 边缘的毫更淡：真毛笔是中间浓、两侧淡；墨少的毫整体更淡更细。
      final double hairAlpha = ((0.30 + rnd.nextDouble() * 0.26) *
              (1 - 0.15 * u.abs()) *
              (0.85 + 0.15 * left) *
              pp.alpha *
              _brushAlpha(st.brush, pp.pencilGrade))
          .clamp(0.0, 1.0);
      final double wob = rnd.nextDouble() * math.pi * 2;
      final double freq = 0.02 + rnd.nextDouble() * 0.03;
      Offset at(int i) {
        final Offset a = st.pts[math.max(0, i - 1)];
        final Offset b = st.pts[math.min(st.pts.length - 1, i + 1)];
        final Offset d = b - a;
        final double len = math.max(0.001, d.distance);
        final Offset nrm = Offset(-d.dy / len, d.dx / len);
        final double ang = math.atan2(d.dy, d.dx);
        // 毫铺在笔尖的横截面上：圆笔尖时横截面就是法线方向；
        // 扁笔尖（有 tilt）时横截面是椭圆长轴，毫要沿长轴摊开——
        // 否则笔身被压扁了、毫还挤在法线那一小段里，屏幕上就是「细线铺在带上」。
        final NibShape nib =
            gain > 0 ? nibOf(st, i, ang, gain) : NibShape.round;
        final Offset dir;
        final double span;
        if (nib.isRound) {
          dir = nrm;
          span = hw[i];
        } else {
          final double f = nibFactor(nib, ang);
          dir = Offset(math.cos(nib.rotation), math.sin(nib.rotation));
          span = hw[i] / math.max(0.05, f);
        }
        return st.pts[i] +
            dir * (u * span * 0.86 + math.sin(cum[i] * freq + wob) * 0.5);
      }

      // 湿段：从起笔画到这根毫干的那一刻。
      final Path hair = Path();
      for (int i = 0; i <= stop; i++) {
        final Offset p = at(i);
        if (i == 0) {
          hair.moveTo(p.dx, p.dy);
        } else {
          hair.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
        hair,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = strokeW * (0.65 + 0.55 * left)
          ..color = pp.ink.withValues(alpha: hairAlpha),
      );
    }
  }

  /// 某一笔实际的两端收锋长度：滑块附加量 + 每笔基线（毛笔默认 6px）。
  ///
  /// 毛笔额外保底 1.2 倍笔宽：收笔必须是尖而圆的一撮，而不是一条方口。
  /// 上限交给 taperAtArc 里的整笔比例保护，短笔不会被削成三角形。
  double _taperFor(PadStroke st, double taperPx) {
    // **不叠加每笔基线**：锥度滑块的值已经乘过笔宽（_width * _taperRatio），
    // 这里再叠 kTaperRatio 就是同一个效果算两遍 —— 面板显示的收锋长度
    // 和实际落墨会对不上（用户核对时最反感的那种不一致）。
    // 毛笔的「收笔要尖」由 taperAtArc 的 floor 保证，不需要额外长度。
    if (!taperPx.isFinite || taperPx <= 0) return 0.0;
    return taperPx;
  }

  /// 整笔一次合成（Wash）：先按弧长等距重采样，再把整条笔迹做成**一条**
  /// triangleStrip，逐顶点 alpha = 压力浓淡 × 噪点 × 墨量，一次 drawVertices。
  ///
  /// Krita：Opacity 是整笔透明度、Flow 是单 dab 透明度，Wash 把 opacity 当成
  /// stroke transparency 而不是 dab-transparency。半透明 source-over 逐段叠加会在
  /// 接点按 1-(1-a1)(1-a2) 累积：快画时每段孤立成深点、慢画时饱和成全黑。
  /// 这里三角形严格沿弧长顺序、相邻只共边不重叠，整笔一次落墨，与采样密度无关。
  /// 合成逻辑全在本函数内，将来可整体替换；五支笔的 sensor 只在这里汇合。
  void _compositeStroke(
    Canvas canvas,
    PadStroke st, {
    required bool bandPane,
    bool live = false,
  }) {
    final int n = st.pts.length;
    if (n == 0 || st.pres.length != n || st.tilts.length != n) return;
    for (int i = 0; i < n; i++) {
      final double p = st.pres[i];
      // 压力量程无效 → 早退，绝不把 NaN / 越界值喂进插值。
      if (!p.isFinite || p < -0.01 || p > 1.01) return;
    }
    // 老笔迹用自己落笔时的快照；快照为空（测试 / 旧内存笔迹）才吃全局滑块。
    final PadPaintParams pp = _paramsFor(st);
    final double base =
        (pp.alpha * _brushAlpha(st.brush, pp.pencilGrade)).clamp(0.0, 1.0);
    final double taperLen = _taperFor(st, pp.taperPx);
    // 短笔迹 dab 分支：判据是**纯几何**（总长 < 笔宽），不含点数。
    //
    // 上一版写成 [n == 1 || (n <= 4 && ...)] —— 点数由「按住多久」决定
    // （鼠标透传 8~16ms 一个事件，按住 100ms 就有 6~12 个点），于是同一个
    // 「点一下」有时走 dab、有时掉进下面的 total<=0.5 return 被**整笔丢弃**。
    // 用户实测「点一个点依旧有可能直接删除这个点」「忽大忽小」就是这个分叉。
    //
    // Krita 的做法：一次按下就盖一个完整笔尖 dab（KisAutoBrush generator
    // 首尾各补一次 renderDab，线段长度为零照样盖章），dab 尺寸只由笔尖
    // 尺寸与压力决定，与事件数无关 —— 这就是「忠实还原光标」。
    final double shortLen = st.totalLength;
    if (shortLen < st.width * 0.8) {
      // 逐点盖 dab（Krita 的做法）：每个采样点盖一个完整笔尖形状，
      // 尺寸 = 笔宽 × 该点压力因子 —— 与点数无关，所以「点一下」无论
      // 按住多久、报几个事件，画出来都一样大（用户要求的忠实还原）。
      //
      // 所有 dab 合成**一个 Path 一次填充**：nonZero 并集不会互相叠深，
      // 省掉 saveLayer；短笔点距 < dab 直径，重叠本来就该是一个团。
      final Path dabs = Path();
      double maxA = 0.0;
      for (int i = 0; i < n; i++) {
        final double press = pp.tune.at(_safePress(st.pres[i]));
        final double a = strokeAlphaAt(
          brush: st.brush,
          base: base,
          pressure: press,
          s: i.toDouble(),
          side: 0,
          ink: 1.0,
          darknessOverride:
              st.brush == 2 ? pencilDarknessOf(pp.pencilGrade, press) : 1.0,
        );
        if (a > maxA) maxA = a;
        final double dabR = math.max(
          kMinVisibleHalfWidth,
          st.width * 0.5 * brushWidthFactor(st.brush, press, 0.0),
        );
        final double tilt0 = i < st.tilts.length ? st.tilts[i] : 0.0;
        final double azim0 =
            i < st.azims.length ? st.azims[i] : double.nan;
        final double decl =
            (tilt0 / (math.pi / 4) * pp.tiltGain).clamp(0.0, 1.0);
        final double ratio = 1.0 - kNibRatioDrop * decl;
        final double rot = azim0.isFinite ? azim0 : 0.0;
        final double skew = azim0.isFinite && tilt0 > 0.0
            ? widthTune.nibSkew * decl
            : 0.0;
        dabs.addPath(
          brushDabPath(
            center: st.pts[i],
            radius: dabR,
            angle: 0.0,
            tiltRatio: ratio,
            tiltRot: rot,
            skew: skew,
            drag: 0.0,
          ),
          Offset.zero,
        );
      }
      if (maxA <= 0.0) return;
      canvas.drawPath(dabs, Paint()..color = pp.ink.withValues(alpha: maxA));
      return;
    }
    final double total = st.totalLength;
    // 退化笔迹现在到不了这里：shortLen < width*0.8 的 dab 分支已把它们
    // 全部接住（0 < 任何正笔宽）。这道保险只挡 width<=0 的异常数据，
    // 绝不能再成为「点被吞掉」的通道。
    if (!total.isFinite || total <= 0.5) return;

    // 毛笔走 dab 路径：倒水滴海绵模型，不是沿中心线铺带。
    // 必须包在透明层里：dab 之间大量重叠，直接 srcOver 会一层层叠深，
    // 笔迹中间变成一块死黑。层内用 src 把重叠压回单层 alpha。
    if (st.brush == 6) {
      // 层由 _paintBrushSweep 内部自己开（它需要按 maxA 施加 alpha）。
      _paintBrushSweep(canvas, st, pp, taperLen, live: live);
      return;
    }
    final List<double> arc = arcOf(st);
    final List<double> pressure = <double>[
      for (int i = 0; i < n; i++) pp.tune.at(_safePress(st.pres[i])),
    ];
    final List<double> halfWidths = halfWsOf(
      st,
      pp.tiltGain,
      taperLen,
      tune: pp.tune,
      smoothPx: bandPane ? pp.bandSmoothPx : 0.0,
      taperEnd: !live,
    );
    // 墨量 sensor 对所有笔生效：每支笔有自己的消耗速率和最小出墨。
    final List<double> ink = inkDepletionOf(
      st,
      arc,
      pressure,
      floor: widthTune.inkFloor[st.brush.clamp(0, 6)],
      drain: widthTune.inkDrain[st.brush.clamp(0, 6)],
    );
    // 间距按笔宽比例，约 1–1.5px；这是绘制时临时序列，不写回 stroke。
    final double spacing = (st.width * 0.22).clamp(1.0, 1.5);
    // 钢笔的方头 nib 必须在**重采样后**的相邻点上取 Drawing Angle 再投影，
    // 所以它的半宽由这条 sensor 逐样本重算（不能只用插值出来的 halfWsOf）。
    // 侧锋也必须乘进来：否则钢笔在实际渲染里完全不吃 tilt —— 上面 halfWsOf
    // 算出的 tilt 会在这里被整条覆盖掉，屏幕上就是「钢笔怎么倒笔杆都一样粗」。
    double Function(InkSample q)? widthSensor;
    final List<double> speedF3 = speedFactorsOf(st);
    if (st.brush == 3) {
      widthSensor = (InkSample q) {
        final NibShape nib = pp.tiltGain > 0
            ? nibOfSample(q.tilt, q.azim, q.angle, pp.tiltGain)
            : NibShape.round;
        final int pi = (q.s / math.max(1e-6, total) * (speedF3.length - 1))
            .round()
            .clamp(0, speedF3.length - 1);
        return math.max(BrushWidthTune.kSpeedThinFloorPx, st.width *
            0.5 *
            brushWidthFactor(3, q.pressure, q.angle,
                ) *
            (nib.isRound ? 1.0 : nibFactor(nib, q.angle)) *
            taperAtArc(q.s, total, taperLen, taperEnd: !live) *
            speedF3[pi]);
      };
    }
    final List<InkSample> seq = resampleByArcLength(
      st,
      spacing: spacing,
      arc: arc,
      pressure: pressure,
      halfWidths: halfWidths,
      ink: ink,
      darknessSensor: st.brush == 2
          ? (double v) => pencilDarknessOf(pp.pencilGrade, v)
          : (double _) => 1.0,
      widthSensor: widthSensor,
      anchorToArcLength: padAnchorsToArcLength(st.brush),
    );
    if (seq.length < 2) return;
    // C 铅笔：先平滑压力再算浓淡，逐顶点取 alpha 时才没有一段段的缓坡。
    if (st.brush == 2) {
      smoothPencilDarknessByPressure(
        seq,
        pencilDarknessSigmaFor(st, total),
        pp.pencilGrade,
      );
    }

    final List<Offset> positions = <Offset>[];
    final List<Color> colors = <Color>[];
    for (int k = 0; k < seq.length; k++) {
      final InkSample q = seq[k];
      // 法线取自重采样后的逐点方向（点间距 1.0–1.5px，切线本来连续）。
      // 不做中心线高斯平滑：平滑会把起笔/收笔的笔锋一起抹掉，而且
      // sigma 依赖整笔长度会让已落墨的笔迹持续变形（用户实测「往回缩」）。
      final double nx = -math.sin(q.angle);
      final double ny = math.cos(q.angle);
      // 非中心对称：中心线先沿法线挪 skew*halfWidth，再向两侧铺 halfWidth。
      final double cx = q.p.dx + nx * q.halfWidth * q.skew;
      final double cy = q.p.dy + ny * q.halfWidth * q.skew;
      positions.add(Offset(cx + nx * q.halfWidth, cy + ny * q.halfWidth));
      positions.add(Offset(cx - nx * q.halfWidth, cy - ny * q.halfWidth));
      colors.add(pp.ink.withValues(
        alpha: strokeAlphaAt(
          brush: st.brush,
          base: base,
          pressure: q.pressure,
          s: q.s,
          side: 0,
          ink: q.ink,
          darknessOverride: q.darkness,
        ),
      ));
      colors.add(pp.ink.withValues(
        alpha: strokeAlphaAt(
          brush: st.brush,
          base: base,
          pressure: q.pressure,
          s: q.s,
          side: 1,
          ink: q.ink,
          darknessOverride: q.darkness,
        ),
      ));
    }
    // 一条 strip：顶点按弧长严格递增，相邻三角形只共边、不重叠。
    final ui.Vertices v = ui.Vertices(
      ui.VertexMode.triangleStrip,
      positions,
      colors: colors,
    );
    // 层边界只包住本笔：positions 的 min/max + 2px，非有限值直接早退。
    double minX = positions.first.dx;
    double maxX = positions.first.dx;
    double minY = positions.first.dy;
    double maxY = positions.first.dy;
    for (final Offset p in positions) {
      if (!p.dx.isFinite || !p.dy.isFinite) return;
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    final Rect layerBounds = Rect.fromLTRB(
      minX - 2.0,
      minY - 2.0,
      maxX + 2.0,
      maxY + 2.0,
    );
    if (!layerBounds.isFinite || layerBounds.isEmpty) return;
    // 透明笔迹层：src 把折返 / 自重叠压回单层 alpha，restore 一次贴回纸面。
    // 铅笔改用 multiply 贴回：跨笔按「石墨密度」相乘变深、更快趋于饱和，
    // 不再是半透明薄膜一层层 srcOver 那种洗不深的叠色。
    final Paint layerPaint = Paint();
    // 铅笔：multiply 让石墨按密度叠深；荧光笔：multiply 才能透出下面的字
    // （srcOver 会把字盖住，那是「涂改」不是「高亮」）。
    if (st.brush == 2 || st.brush == 5) {
      layerPaint.blendMode = BlendMode.multiply;
    }
    canvas.saveLayer(layerBounds, layerPaint);
    canvas.drawVertices(
      v,
      BlendMode.dst,
      Paint()..blendMode = BlendMode.src,
    );
    // C 铅笔：层内 dstIn 啃出纸面麻点。只在透明层里做，restore 一次贴回
    // 纸面；层外的遮罩 clip 与它互不干扰（层内用 dstOut 会连纸一起擦掉）。
    final ui.Image? pencilGrain = _grainFor(pp);
    if (st.brush == 2 && pencilGrain != null) {
      canvas.drawRect(
        layerBounds,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.ImageShader(
            pencilGrain,
            ui.TileMode.repeated,
            ui.TileMode.repeated,
            kPencilGrainMatrix,
          ),
      );
    }
    // C 铅笔遮罩橡皮：真机 Skia 在 saveLayer(multiply) 与层外 clip 组合下，
    // 被裁区域未必回到纸色（headless 复现不出，用户实测「铅笔擦不掉」）。
    // 层内再用 BlendMode.clear 挖洞：只作用于本透明层 alpha，blend 无关、
    // 层外的纸不受影响（区别于会擦纸的 dstOut）。多遮罩天然求并集、无 XOR。
    if (st.brush == 2 && st.erased.isNotEmpty) {
      final Paint clear = Paint()..blendMode = BlendMode.clear;
      for (final PadEraseBlot b in st.erased) {
        if (b.radius > 0 &&
            b.center.dx.isFinite &&
            b.center.dy.isFinite) {
          canvas.drawCircle(b.center, b.radius + st.width * 0.5, clear);
        }
      }
    }
    canvas.restore();

    // E 老毛笔：主体之外再画一层分叉笔毫（飞白）。
    // 轮廓（A）用带身 clip：毫不会跑出笔画；band（B）不 clip —— 带身在收笔
    // 处比毫窄，clip 会把毫从中间切断。
    if (st.brush == 4) {
      final Path body = bandPane
          ? bandPathOf(
              st,
              pp.tiltGain,
              taperPx: taperLen,
              tune: pp.tune,
              smoothPx: pp.bandSmoothPx,
              taperEnd: !live,
            )
          : freehandPathOf(st, taperPx: taperLen, tune: pp.tune);
      canvas.save();
      if (!bandPane) {
        // clipPath 收到非法 Path 会让渲染后端崩在 native。
        final Rect bb = body.getBounds();
        if (bb.isFinite && !bb.isEmpty) canvas.clipPath(body);
      }
      _hairs(canvas, st, taperLen, bandPane, pp, taperEnd: !live);
      canvas.restore();
    }
  }



  /// 画一个椭圆接头：长轴按 [rot] 摆，短轴 = 长轴 × [ratio]。
  ///
  /// 不能用 drawCircle：圆是各向同性的，tilt 压扁时圆比椭圆宽，
  /// 会鼓出笔身，屏幕上就是边缘的锯齿凸起。


  /// 新毛笔：triangleStrip + 平滑中心线 + 非对称偏移。
  ///
  /// 两遍：
  /// 1. 沿弧长采样，收集中心点 / 压力 / 墨量 / tilt；
  /// 2. 对中心线做高斯平滑，**从平滑后的线**算切线法线，再施加 skew 偏移。
  ///
  /// 为什么必须两遍：法线如果取自原始段方向（8.7px 一个折角），
  /// 相邻段法线突变，strip 的边界就是一圈锯齿。平滑后的线切线连续，
  /// 法线也连续。
  ///
  /// 非对称（skew）不受影响：它是在**平滑后的中心点**上再叠加的偏移，
  /// 和法线来源无关。所以「平滑」和「不对称」不冲突。
  void _paintBrushSweep(
    Canvas canvas,
    PadStroke st,
    PadPaintParams pp,
    double taperLen, {
    required bool live,
  }) {
    final int n = st.pts.length;
    if (n == 0 || st.pres.length != n) return;
    final List<double> arc = arcOf(st);
    final double total = arc.last;
    if (!total.isFinite || total <= 0.5) return;
    final List<double> pressure = <double>[
      for (int i = 0; i < n; i++) pp.tune.at(_safePress(st.pres[i])),
    ];
    final List<double> ink = inkDepletionOf(
      st,
      arc,
      pressure,
      floor: widthTune.inkFloor[6],
      drain: widthTune.inkDrain[6],
    );
    final double base =
        (pp.alpha * _brushAlpha(st.brush, pp.pencilGrade)).clamp(0.0, 1.0);

    final double step = math.max(0.8, st.width * 0.06);
    final int steps = math.max(2, (total / step).ceil());
    // 速度因子按弧长插值到重采样网格（和压力同一套 seg/u 参数）。
    final List<double> speedF = speedFactorsOf(st);

    // ---- 第一遍：收集采样数据 ----
    final List<Offset> rawCenters = <Offset>[];
    final List<double> cum = <double>[];
    final List<double> presses = <double>[];
    final List<double> inks = <double>[];
    final List<double> tilts = <double>[];
    final List<double> azims = <double>[];
    final List<double> radii = <double>[];
    int seg = 1;
    for (int k = 0; k <= steps; k++) {
      final double s = math.min(k * step, total);
      while (seg < n - 1 && arc[seg] < s) {
        seg++;
      }
      final double len = arc[seg] - arc[seg - 1];
      final double u = len <= 1e-9
          ? 0.0
          : ((s - arc[seg - 1]) / len).clamp(0.0, 1.0);
      final Offset a = st.pts[seg - 1];
      final Offset b = st.pts[seg];
      rawCenters.add(Offset(
        a.dx + (b.dx - a.dx) * u,
        a.dy + (b.dy - a.dy) * u,
      ));
      cum.add(s);
      presses.add(pressure[seg - 1] + (pressure[seg] - pressure[seg - 1]) * u);
      inks.add(ink[seg - 1] + (ink[seg] - ink[seg - 1]) * u);
      tilts.add(st.tilts.length == n ? st.tilts[seg] : 0.0);
      azims.add(st.azims.length == n ? st.azims[seg] : double.nan);
      final double taper = taperAtArc(
        s,
        total,
        taperLen,
        floor: kBrushTaperFloor,
        taperEnd: !live,
      );
      final double sf = speedF[seg - 1] + (speedF[seg] - speedF[seg - 1]) * u;
      radii.add(math.max(BrushWidthTune.kSpeedThinFloorPx, st.width *
          0.5 *
          brushWidthFactor(6, presses.last, 0.0, ) *
          taper *
          sf));
    }
    if (rawCenters.length < 2) return;

    // 不做中心线平滑：重采样后点间距已经 0.8–1.5px，切线本来就连续。
    final List<Offset> centers = rawCenters;

    // ---- 第二遍：逐点水滴，全部合并成一个 Path 一次填充 ----
    //
    // ---- 第二遍：从平滑线算法线，施加 skew，生成 strip ----
    final List<Offset> positions = <Offset>[];
    final List<Color> colors = <Color>[];
    for (int k = 0; k < centers.length; k++) {
      final Offset c = centers[k];
      // 切线：用平滑线的相邻点中心差分（切线连续）。
      final Offset prev = centers[k == 0 ? 0 : k - 1];
      final Offset next =
          centers[k == centers.length - 1 ? centers.length - 1 : k + 1];
      final double tdx = next.dx - prev.dx;
      final double tdy = next.dy - prev.dy;
      final double tl = math.sqrt(tdx * tdx + tdy * tdy);
      final double nx = tl > 1e-9 ? -tdy / tl : 0.0;
      final double ny = tl > 1e-9 ? tdx / tl : 1.0;

      final double tilt = tilts[k];
      final double azim = azims[k];
      final double decl = (tilt / (math.pi / 4) * pp.tiltGain).clamp(0.0, 1.0);
      final double ratio = 1.0 - kNibRatioDrop * decl;
      final double rot = azim.isFinite ? azim : 0.0;
      final double radius = radii[k];
      // 椭圆在法线方向的半宽（保面积）。
      final double ct = math.cos(rot);
      final double stn = math.sin(rot);
      final double along = nx * ct + ny * stn;
      final double across = -nx * stn + ny * ct;
      final double k2 = 1.0 / math.sqrt(ratio.clamp(0.05, 1.0));
      final double halfN =
          math.sqrt(along * along * k2 * k2 + across * across / (k2 * k2)) *
              radius;
      // 非对称偏移：沿方位角方向。
      double skewX = 0.0;
      double skewY = 0.0;
      if (azim.isFinite && tilt > 0.0) {
        final double amt = widthTune.nibSkew * decl * radius;
        skewX = math.cos(azim) * amt;
        skewY = math.sin(azim) * amt;
      }
      final double cx = c.dx + skewX;
      final double cy = c.dy + skewY;
      positions.add(Offset(cx + nx * halfN, cy + ny * halfN));
      positions.add(Offset(cx - nx * halfN, cy - ny * halfN));
      final double inkAlpha = math.sqrt(inks[k].clamp(0.0, 1.0));
      final Color col = pp.ink.withValues(alpha: strokeAlphaAt(
        brush: 6,
        base: base,
        pressure: presses[k],
        s: cum[k],
        side: 0,
        ink: inkAlpha,
      ));
      colors.add(col);
      colors.add(col);
    }
    if (positions.length < 4) return;
    final ui.Vertices v = ui.Vertices(
      ui.VertexMode.triangleStrip,
      positions,
      colors: colors,
    );
    double minX = positions.first.dx;
    double maxX = positions.first.dx;
    double minY = positions.first.dy;
    double maxY = positions.first.dy;
    for (final Offset q in positions) {
      if (!q.dx.isFinite || !q.dy.isFinite) return;
      if (q.dx < minX) minX = q.dx;
      if (q.dx > maxX) maxX = q.dx;
      if (q.dy < minY) minY = q.dy;
      if (q.dy > maxY) maxY = q.dy;
    }
    final Rect layerBounds = Rect.fromLTRB(
      minX - 2.0,
      minY - 2.0,
      maxX + 2.0,
      maxY + 2.0,
    );
    if (!layerBounds.isFinite || layerBounds.isEmpty) return;
    canvas.saveLayer(layerBounds, Paint());
    canvas.drawVertices(v, BlendMode.dst, Paint()..blendMode = BlendMode.src);
    canvas.restore();
  }
  void _paintStroke(Canvas canvas, PadStroke st,
      {required bool bandPane, bool live = false}) {
    if (st.erased.isEmpty) {
      _compositeStroke(canvas, st, bandPane: bandPane, live: live);
      return;
    }
    // C 铅笔：遮罩改在 Wash 透明层内用 BlendMode.clear 挖洞（见 _compositeStroke）。
    // 层外 clip 会把层内 clear 圆一起裁掉，且在真机 multiply 合成下未必把被裁
    // 区域还原成纸色，所以铅笔不再叠 clip，交给 blend 无关的层内 clear。
    if (st.brush == 2) {
      _compositeStroke(canvas, st, bandPane: bandPane, live: live);
      return;
    }
    final ui.Rect box = _strokeBox(st);
    if (box.isEmpty) {
      _compositeStroke(canvas, st, bandPane: bandPane, live: live);
      return;
    }
    canvas.save();
    canvas.clipRect(box);
    for (final PadEraseBlot b in st.erased) {
      if (!(b.radius > 0) ||
          !b.center.dx.isFinite ||
          !b.center.dy.isFinite) {
        continue;
      }
      final ui.Path one = ui.Path()..fillType = ui.PathFillType.evenOdd;
      one.addRect(box);
      one.addOval(ui.Rect.fromCircle(
        center: b.center,
        radius: b.radius + st.width * 0.5,
      ));
      canvas.clipPath(one);
    }
    _compositeStroke(canvas, st, bandPane: bandPane, live: live);
    canvas.restore();
  }

  ui.Rect _strokeBox(PadStroke st) {
    double minX = double.infinity;
    double maxX = double.negativeInfinity;
    double minY = double.infinity;
    double maxY = double.negativeInfinity;
    for (final Offset p in st.pts) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    if (!minX.isFinite) return ui.Rect.zero;
    // 半宽 / 收锋 / 毛笔分叉都可能越过中心线，留足余量。
    final double pad = st.width * 2.0 + 24.0;
    return ui.Rect.fromLTRB(minX - pad, minY - pad, maxX + pad, maxY + pad);
  }

  void _paintBand(Canvas canvas, PadStroke st, {bool live = false}) =>
      _paintStroke(canvas, st, bandPane: true, live: live);

  double _brushAlpha(int brush, [int grade = kPencilGradeHb]) =>
      kBrushAlpha[brush.clamp(0, kBrushAlpha.length - 1)].clamp(0.0, 1.0);

  /// A 区（轮廓语义）与 B 区（band 语义）都吃侧锋：真笔锋是笔的属性，
  /// 不是某个 pane 的属性。
  /// 两区始终由同一个 CustomPainter 画完，见上方 :572-573 的白屏注释。
  void _paintOutline(Canvas canvas, PadStroke st, {bool live = false}) =>
      _paintStroke(canvas, st, bandPane: false, live: live);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(kPaper, BlendMode.src);
    final bool split = compare && size.height > 160;
    final double halfY = split ? size.height / 2 : 0;
    // 纸纹：所有笔共用一个明度贴图，包住整幅落墨，最后一次性乘上去。
    final bool hasPaper = paper != null;
    if (hasPaper) {
      canvas.saveLayer(Offset.zero & size, Paint());
    }
    // A/B 两区由同一个 CustomPainter 一次画完；各自只在本区矩形内落墨。
    if (split) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, size.width, halfY));
    }
    for (final PadStroke s in multi) {
      _paintOutline(canvas, s);
    }
    if (cur != null && !(curBand && split)) {
      _paintOutline(canvas, cur!, live: true);
    }
    if (split) canvas.restore();
    if (split) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, halfY, size.width, size.height - halfY));
      for (final PadStroke s in band) {
        _paintBand(canvas, s);
      }
      if (cur != null && curBand) {
        _paintBand(canvas, cur!, live: true);
      }
      canvas.restore();
    }
    if (hasPaper) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.ImageShader(
            paper!,
            ui.TileMode.repeated,
            ui.TileMode.repeated,
            Float64List.fromList(<double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
          ),
      );
      canvas.restore();
    }
    if (split) {
      canvas.drawRect(
        Rect.fromLTWH(0, halfY - 0.5, size.width, 1),
        Paint()..color = const Color(0x3A607A96),
      );
      _label(canvas, captionA, const Offset(10, 6), size.width - 20);
      _label(canvas, captionB, Offset(10, halfY + 6), size.width - 20);
    } else {
      _label(canvas, captionA, const Offset(10, 6), size.width - 20);
    }
  }

  @override
  bool shouldRepaint(InkPadPainter old) => true;
}

/// 方位名：由 orientation（弧度）换成「笔杆往哪边倒」。
String compassName(double rad) {
  final double deg = (rad * 180 / math.pi + 360) % 360;
  const List<String> names = <String>[
    '上',
    '右上',
    '右',
    '右下',
    '下',
    '左下',
    '左',
    '左上',
  ];
  return names[((deg + 22.5) ~/ 45).round() % 8];
}

/// 书写台本体：一张纸，上下两区画同一批点、两种画法。
class InkPadPage extends StatefulWidget {
  const InkPadPage({
    super.key,
    this.storeOverride,
    this.paperImagePath = kPaperImagePath,
  });

  /// 测试专用：把存档指到临时目录，不碰 exe 同目录的真实 lab 存档。
  final store.PadStore? storeOverride;

  /// 纸纹照片路径（明度贴图从它提取）。文件不存在时退回程序生成的无缝纹理。
  final String paperImagePath;

  @override
  State<InkPadPage> createState() => _InkPadPageState();
}

/// 存档策略（可单测）：开关关着且磁盘里有寄存的旧几何时，只把标志写成
/// false，几何一律用寄存的那份，绝不能被空白页或关着时画的一次性对照
/// 笔迹覆盖。开着 / 没有寄存档时写当前画布。
store.PadDoc padDocForSave({
  required bool persist,
  required List<store.PadStrokeDto> liveMulti,
  required List<store.PadStrokeDto> liveBand,
  store.PadDoc? parked,
}) {
  if (!persist && parked != null) {
    return store.PadDoc(
      multi: parked.multi,
      band: parked.band,
      persist: false,
    );
  }
  return store.PadDoc(multi: liveMulti, band: liveBand, persist: persist);
}

class _InkPadPageState extends State<InkPadPage>
    with WidgetsBindingObserver {
  final List<PadStroke> _multi = <PadStroke>[];
  final List<PadStroke> _band = <PadStroke>[];
  final StylusInputMachine _machine = StylusInputMachine();

  PadStroke? _cur;
  bool _curBand = false;
  Size _size = Size.zero;

  int _brush = 4;
  double _widthScale = 1.0;
  double _tiltGain = 1.2;

  /// 倾斜总开关：true = 吃硬件 tilt（侧锋跟笔杆倒向走）；
  /// false = 忽略硬件值，退回旧的 sin(2θ) 模拟侧锋，给读不到 tilt 的设备用。
  bool _tiltOn = true;

  /// 手动倾斜（度）：-1 = 用硬件值，0..75 = 强制这个倾斜角。
  /// 硬件读不到 tilt 的设备（或想直观对比效果时）靠它验证笔锋。
  double _tiltManual = -1.0;

  /// 手动倾斜的方位（弧度，屏幕空间）：笔杆往哪边倒。
  ///
  /// 默认 0°（笔杆朝笔画方向倒）而不是 90°：实测摆动笔迹在 45° 倾斜下
  ///   方位 0°  深色 39→109px（2.8 倍，最明显）
  ///   方位 90° 深色 35→51px（1.5 倍，几乎看不出）
  /// 因为 90° 时椭圆长轴垂直于笔画，笔画转向对投影影响最小。
  double _tiltManualAz = 0.0;
  double _fiberAngle = 0.0;

  // 防抖（Krita 加权稳定器）与压感曲线
  final Stabilizer _stab = Stabilizer();
  double _stabDist = 4.0;
  double _alpha = 1.0;
  // 橡皮模式：true = 遮罩擦除（几何不动），false = 旧行为整笔删除。
  bool _maskErase = true;

  // lab 笔迹存档开关：开 = 落笔 / 擦除后写 exe 同目录 JSON，重开自动载入。
  // 与正式链的 page_file 完全隔离，只为验证「重开显示会不会变」。
  late final store.PadStore _store =
      widget.storeOverride ?? store.PadStore();
  // 开关关着时磁盘上寄存的旧几何：只留档不显示，切回开时原样恢复。
  // 任何一次 _save 都不允许用空白 / 关着时画的新笔迹把它覆盖掉。
  store.PadDoc? _parked;
  bool _persist = true;
  bool _ready = false;
  bool _pendingSave = false;
  String _saveNote = '';
  Timer? _saveTimer;
  // 锥度（收锋比例 0~1）：实际收锋长度 = 笔迹宽度 × 这个值。
  // 以前是「绝对值 px」再叠加每笔的 kTaperRatio —— 同一个效果两个旋钮。
  // 现在合并：锥度就是收锋，单位是「笔宽的倍数」。
  double _taperRatio = kTaperRatio[0];

  /// 笔刷参数存档路径（名义宽 / 固有透明度 / 默认收锋 × 7 支笔）。
  /// 和 inkpad_strokes.json 同目录，但**单独一个文件**：笔迹是内容，
  /// 参数是配置，混在一起会让「清空笔迹」顺带把参数也清掉。
  String get _brushParamsPath {
    final String? env = Platform.environment['NC_LAB_BRUSH_PARAMS'];
    if (env != null && env.trim().isNotEmpty) return env.trim();
    return File(Platform.resolvedExecutable).parent.path +
        Platform.pathSeparator +
        'brush_params.json';
  }

  /// 读回上次编辑过的参数。坏文件一律忽略（用内置默认值），不阻断启动。
  void _loadBrushParams() {
    try {
      final File f = File(_brushParamsPath);
      if (!f.existsSync()) return;
      final Object? j = jsonDecode(f.readAsStringSync());
      if (j is! Map<String, dynamic>) return;
      void fill(String key, List<double> into) {
        final Object? arr = j[key];
        if (arr is! List) return;
        for (int i = 0; i < into.length && i < arr.length; i++) {
          final Object? v = arr[i];
          if (v is num && v.toDouble().isFinite) into[i] = v.toDouble();
        }
      }
      fill('baseWidth', kBaseWidth);
      fill('brushAlpha', kBrushAlpha);
      fill('taperRatio', kTaperRatio);
      // 切笔默认锥度取自这里，当前笔的滑块也要跟着刷新。
      _taperRatio = kTaperRatio[_brush.clamp(0, kTaperRatio.length - 1)];
      // 全局滑块（宽度/不透明度/防抖/侧锋/纸纹/B平滑/压感曲线）。
      final Map<String, double> sliders = <String, double>{
        'widthScale': _widthScale,
        'alpha': _alpha,
        'stabDist': _stabDist,
        'tiltGain': _tiltGain,
        'paperStrength': _paperStrength,
        'bandSmoothPx': _bandSmoothPx,
        'curveLo': _curveLo,
        'curveHi': _curveHi,
        'curveGamma': _curveGamma,
      };
      j.forEach((String k, Object? v) {
        if (sliders.containsKey(k) && v is num && v.toDouble().isFinite) {
          final double d = v.toDouble();
          switch (k) {
            case 'widthScale': _widthScale = d.clamp(0.5, 4.0); break;
            case 'alpha': _alpha = d.clamp(0.2, 1.0); break;
            case 'stabDist': _stabDist = d.clamp(0.0, 10.0); break;
            case 'tiltGain': _tiltGain = d.clamp(0.0, 3.0); break;
            case 'paperStrength': _paperStrength = d.clamp(0.0, 2.5); break;
            case 'bandSmoothPx': _bandSmoothPx = d.clamp(0.0, 24.0); break;
            case 'curveLo': _curveLo = d.clamp(0.0, 0.6); break;
            case 'curveHi': _curveHi = d.clamp(0.4, 1.0); break;
            case 'curveGamma': _curveGamma = d.clamp(0.3, 2.5); break;
          }
        }
      });
      // widthTune（笔刷 sensor 参数）。
      final Object? tw = j['widthTune'];
      if (tw is Map) {
        void tset(String k, void Function(double) put, double lo, double hi) {
          final Object? v = tw[k];
          if (v is num && v.toDouble().isFinite) {
            put(v.toDouble().clamp(lo, hi));
          }
        }
        tset('pencilLo', (double v) => widthTune.pencilLo = v, 0, 1);
        tset('pencilHi', (double v) => widthTune.pencilHi = v, 0, 1.5);
        tset('penThin', (double v) => widthTune.penThin = v, 0.02, 1);
        tset('penAngle', (double v) => widthTune.penAngle = v, 0, math.pi);
        tset('penPressLo', (double v) => widthTune.penPressLo = v, 0, 1);
        tset('brushSlope', (double v) => widthTune.brushSlope = v, 0, 3);
        tset('softGamma', (double v) => widthTune.softGamma = v, 0.3, 3);
        tset('pencilDarkLo', (double v) => widthTune.pencilDarkLo = v, 0, 1);
        tset('pencilDarkGamma',
            (double v) => widthTune.pencilDarkGamma = v, 0.3, 3);
        tset('speedThin', (double v) => widthTune.speedThin = v, 0, 1);
        tset('nibSkew', (double v) => widthTune.nibSkew = v, 0, 1.5);
        tset('brushDrag', (double v) => widthTune.brushDrag = v, 0, 1);
      }
      // 输入通道。
      final Object? api = j['inkApi'];
      if (api is String) {
        kInkInputApi = api == 'windowsInk'
            ? InkInputApi.windowsInk
            : InkInputApi.winTab;
      }
    } catch (_) {
      // 忽略：宁可回默认值，也不让一个坏 JSON 卡住整个 lab。
    }
  }

  /// 落盘。参数只有 21 个数，同步写足够快，不必防抖。
  void _saveBrushParams() {
    try {
      final File f = File(_brushParamsPath);
      final File tmp = File(_brushParamsPath + '.tmp');
      tmp.writeAsStringSync(
        jsonEncode(<String, Object>{
          'baseWidth': kBaseWidth,
          'brushAlpha': kBrushAlpha,
          'taperRatio': kTaperRatio,
          'widthScale': _widthScale,
          'alpha': _alpha,
          'stabDist': _stabDist,
          'tiltGain': _tiltGain,
          'paperStrength': _paperStrength,
          'bandSmoothPx': _bandSmoothPx,
          'curveLo': _curveLo,
          'curveHi': _curveHi,
          'curveGamma': _curveGamma,
          'inkApi': kInkInputApi == InkInputApi.winTab
              ? 'winTab'
              : 'windowsInk',
          'widthTune': <String, Object>{
            'pencilLo': widthTune.pencilLo,
            'pencilHi': widthTune.pencilHi,
            'penThin': widthTune.penThin,
            'penAngle': widthTune.penAngle,
            'penPressLo': widthTune.penPressLo,
            'brushSlope': widthTune.brushSlope,
            'softGamma': widthTune.softGamma,
            'pencilDarkLo': widthTune.pencilDarkLo,
            'pencilDarkGamma': widthTune.pencilDarkGamma,
            'speedThin': widthTune.speedThin,
            'nibSkew': widthTune.nibSkew,
            'brushDrag': widthTune.brushDrag,
          },
        }),
        flush: true,
      );
      if (f.existsSync()) f.deleteSync();
      tmp.renameSync(f.path);
    } catch (_) {
      // 写失败不影响当前会话（参数仍在内存里）。
    }
  }

  /// 还原默认值：把内存里的全部笔刷/滑块参数重置回**代码内置值**并落盘。
  ///
  /// 只动参数，不动笔迹；笔迹自带快照，重开渲染结果和还原前一模一样。
  void _resetBrushDefaults() {
    setState(() {
      kBaseWidth
        ..clear()
        ..addAll(<double>[1.6, 3.2, 2.2, 1.9, 7.0, 14.0, 9.0]);
      kBrushAlpha
        ..clear()
        ..addAll(<double>[1.0, 1.0, 0.82, 1.0, 0.95, 0.45, 1.0]);
      kTaperRatio
        ..clear()
        ..addAll(<double>[0.0, 0.0, 0.35, 0.50, 0.60, 0.0, 0.60]);
      widthTune = BrushWidthTune();
      _widthScale = 1.0;
      _alpha = 1.0;
      _stabDist = 4.0;
      _tiltGain = 1.2;
      _paperStrength = 1.0;
      _bandSmoothPx = 8.0;
      _curveLo = 0.0;
      _curveHi = 1.0;
      _curveGamma = 1.0;
      _taperRatio = kTaperRatio[_brush.clamp(0, kTaperRatio.length - 1)];
      _brushPanelFor = -1;
      _saveBrushParams();
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('已还原默认参数（笔迹不受影响）'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  /// 形状识别开关（默认关：不主动改用户的笔迹）。
  bool _shapeOn = false;

  /// 按住不动的时长（毫秒）：停笔超过它就把潦草笔迹换成规整图形。
  /// 900 是 inklus / Samsung Notes / Apple Notes 的默认值。
  int _shapeHoldMs = 900;

  /// 停笔判据：笔尖移动超过这么多像素就重新计时（inklus 用 3px）。
  double _shapeHoldSlop = 3.0;

  /// 接受阈值：识别分数低于它宁可不动，也不要「把字认成图形」。
  double _shapeMinScore = 0.80;

  /// 停笔计时器与锚点。
  Timer? _shapeTimer;
  Offset? _shapeAnchor;

  /// 这一笔已经被换成图形（抬笔时不再重复识别）。
  bool _shapeApplied = false;

  /// 最近一次识别结果，给 HUD 显示。
  String _shapeNote = '未识别';

  /// 「按住 ms」输入框的控制器（初值 = 当前时长）。
  late final TextEditingController _shapeHoldCtl =
      TextEditingController(text: _shapeHoldMs.toString());
  bool _compare = false;
  double _curveLo = 0.0;
  double _curveHi = 1.0;
  double _curveGamma = 1.0;

  /// 自动校准：记录用户实际画出的最低 / 最高压力。
  /// 数位板的最低压力往往不是 0（本机 XP-Pen 实测 91/1024 ≈ 0.09），
  /// 所以「最小出墨」永远到不了设定值。Krita 的做法是让用户手动拉
  /// 全局压力曲线；这里额外提供「按实测值自动填起点」。
  double _pressSeenLo = 1.0;
  double _pressSeenHi = 0.0;

  /// 光标截面预览：显示当前笔尖的实时形状（调试用）。
  bool _showNibCursor = false;

  /// 光标位置（屏幕坐标）。只由笔事件更新。
  Offset? _cursorAt;

  /// 光标处的**实时压力**（笔事件更新）。没落笔时用 1.0 预览满压形状。
  double _cursorPress = 1.0;

  /// 光标处的**运动方向**（弧度）。拖尾永远指向来路（-angle），
  /// 所以这个值决定水滴的尖朝哪。静止时沿用上一次的方向。
  double _cursorAngle = 0.0;

  /// 上一个光标位置，用来算运动方向。
  Offset? _cursorPrev;

  /// 落笔压力待回填：PointerDownEvent 的 pressure 常是 1.0（驱动还没报
  /// 真实值），等第一个 move 的真实压力到了再替换。
  bool _downPressPending = false;

  /// 这一帧橡皮擦在空白上（没有命中任何笔迹）：不该触发落盘。
  bool _eraseMissed = false;

  /// 笔数到顶被挡下过：HUD 提示用户清空。
  bool _strokeCapHit = false;
  PressureTune get _tune =>
      PressureTune(lo: _curveLo, hi: _curveHi, gamma: _curveGamma);

  ui.Image? _fibers;
  ui.Image? _grain;
  ui.Image? _paper;

  /// 明度底图（用户照片或程序生成的兜底）＋强度；滑块改强度只重烤贴图，不重读文件。
  PaperGrain? _paperGrain;
  double _paperStrength = 1.0;

  /// 四套铅笔颗粒（顺序同 kPencilTextureNames）；异步生成，没就绪的位是 null。
  List<ui.Image?> _grains = const <ui.Image?>[];

  /// B 区（band）法线平滑半径（px）：0 = 不平滑。A 区永远按 0 画，对照才公平。
  /// B 区宽度沿弧长的高斯平滑半径（px）。默认 8 就能压掉抖动，又不至于
  /// 让收锋变钝；只作用于 band（下半区），A 区 miss 全部平滑，对照才干净。
  double _bandSmoothPx = 8.0;

  /// 铅笔硬度档位：0 = 6H … 6 = HB … 12 = 6B。
  int _pencilGrade = kPencilGradeHb;

  /// 铅笔颗粒纹理序号。
  int _pencilTexture = 0;
  String _action = '';
  String _feat = '';
  double _press = 0;
  double _rawPress = 0;
  double? _tilt;
  double? _ori;
  int _buttons = 0;
  bool _eraser = false;

  double get _width => kBaseWidth[_brush] * _widthScale;

  int get _blotCount =>
      _multi.fold<int>(0, (int a, PadStroke s) => a + s.erased.length) +
      _band.fold<int>(0, (int a, PadStroke s) => a + s.erased.length);

  @override
  void initState() {
    super.initState();
    _loadBrushParams();
    WidgetsBinding.instance.addObserver(this);
    makeFiberMask().then((ui.Image i) {
      if (mounted) setState(() => _fibers = i);
    });
    makeGrainMask().then((ui.Image i) {
      if (mounted) setState(() => _grain = i);
    });
    _initPaper();
    if (kUseStylet) _initWintab();
    _initWinTabBridge();
    // 颗粒四套一次备齐：切换纹理不用等解码，笔迹也不会因为纹理没到而变样。
    final List<ui.Image?> grains =
        List<ui.Image?>.filled(kPencilTextureNames.length, null);
    _grains = grains;
    for (int i = 0; i < kPencilTextureNames.length; i++) {
      final int idx = i;
      makePencilGrainMask(idx).then((ui.Image img) {
        if (!mounted) return;
        setState(() {
          grains[idx] = img;
          _grains = List<ui.Image?>.of(grains);
        });
      });
    }
    // 同步读档：initState 里没有异步窗口，首帧就能显示真实存档状态；
    // 真实 IO 只有几 KB，不会卡首帧，也避免 widget 测试里的假异步陷阱。
    final store.PadDoc? doc = _store.loadSync();
    _ready = true;
    if (doc == null) {
      _saveNote = '无存档';
    } else {
      _persist = doc.persist;
      // 载入前用户已经动笔了就别覆盖，保住这一轮的新笔迹。
      if (_multi.isNotEmpty || _band.isNotEmpty || _cur != null) {
        _parked = doc;
        _saveNote = '跳过载入（已有新笔迹）';
      } else {
        final int n = doc.multi.length + doc.band.length;
        // 开关关掉时磁盘里仍寄存着旧几何，但重开按开关语义当空白页；
        // 切回开时原样恢复（切换不销毁数据），任何 _save 都写 _parked。
        if (!_persist) {
          _parked = doc;
          _saveNote = '存档关闭 · 寄存 ' + n.toString() + ' 笔';
        } else {
          _saveNote = '已载入 ' + n.toString() + ' 笔';
          for (final store.PadStrokeDto d in doc.multi) {
            _multi.add(_fromDto(d));
          }
          for (final store.PadStrokeDto d in doc.band) {
            _band.add(_fromDto(d));
          }
        }
      }
    }
    if (_pendingSave) {
      _pendingSave = false;
      _save(notify: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 关窗 / 切后台时也存一次，避免只靠 200ms debounce 丢最后一笔。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _save(notify: false);
    }
  }

  /// 纸纹：优先用用户自己的纸照片，没有就用程序生成的无缝兜底。
  Future<void> _initPaper() async {
    PaperGrain? g = await loadPaperImageFile(widget.paperImagePath);
    g ??= PaperGrain(512, 512, paperLuminancePixels());
    if (!mounted) return;
    _paperGrain = g;
    _rebakePaper();
  }

  void _rebakePaper() {
    final PaperGrain? g = _paperGrain;
    if (g == null) return;
    final Uint8List px = applyPaperStrength(g.rgba, _paperStrength);
    bakePaperImage(px, g.w, g.h).then((ui.Image i) {
      if (!mounted) return;
      setState(() => _paper = i);
    });
  }

  store.PadBrushSnapshot _snapshotNow() => store.PadBrushSnapshot.now(
        lo: _curveLo,
        hi: _curveHi,
        gamma: _curveGamma,
        alpha: _alpha,
        taperPx: _width * _taperRatio,
        tiltGain: _tiltGain,
        ink: kInk,
        bandSmoothPx: _bandSmoothPx,
        pencilGrade: _pencilGrade,
        pencilTexture: _pencilTexture,
      );

  store.PadStrokeDto _toDto(PadStroke s) => store.PadStrokeDto(
        pts: List<Offset>.of(s.pts),
        pres: List<double>.of(s.pres),
        tilts: List<double>.of(s.tilts),
        // NaN 不能进 JSON（jsonEncode 会直接抛异常，整个存档写不进去）。
        // 没有方位的点存 null，读回来按「无方位」处理。
        azims: s.azims.isEmpty
            ? null
            : <double>[for (final double a in s.azims) a.isFinite ? a : double.nan],
        erased: <store.PadEraseBlotDto>[
          for (final PadEraseBlot b in s.erased)
            store.PadEraseBlotDto(b.center, b.radius),
        ],
        width: s.width,
        brush: s.brush,
        snapshot: s.snap ?? store.PadBrushSnapshot.defaults,
        // 速度：0.01px/ms 整数（快写 ~3px/ms → 300）。
        // **存档重开的笔迹必须回存 spds 原值**：_fromDto 里 add() 会把
        // times 填成同一个时钟值，speedOf() 全 0 —— 用它重存等于每次
        // 开档再存一次就把速度数据洗掉（细丝逐次变粗）。
        spd: <int>[
          for (final double v in (s.spds.length == s.pts.length
              ? s.spds
              : s.speedOf())) (v * 100).round(),
        ],
      );

  PadStroke _fromDto(store.PadStrokeDto d) {
    final PadStroke s =
        PadStroke(width: d.width, brush: d.brush, snap: d.snapshot);
    final List<double>? az = d.azims;
    for (int i = 0; i < d.pts.length; i++) {
      s.add(d.pts[i], d.pres[i], d.tilts[i],
          az != null && i < az.length ? az[i] : null);
    }
    for (final store.PadEraseBlotDto b in d.erased) {
      s.erased.add(PadEraseBlot(b.center, b.radius));
    }
    final List<int>? sp = d.spd;
    if (sp != null && sp.length == d.pts.length) {
      s.spds = <double>[for (final int v in sp) v / 100.0];
    }
    return s;
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 200), () => _save());
  }

  /// 切换存档开关：开→关把当前几何寄存；关→开把寄存几何放回空白画布。
  /// 两条路径都不销毁磁盘上的老笔迹。
  void _setPersist(bool v) {
    if (v == _persist) return;
    final List<store.PadStrokeDto> beforeMulti = <store.PadStrokeDto>[
      for (final PadStroke s in _multi) _toDto(s),
    ];
    final List<store.PadStrokeDto> beforeBand = <store.PadStrokeDto>[
      for (final PadStroke s in _band) _toDto(s),
    ];
    setState(() {
      if (!v) {
        _parked = store.PadDoc(
            multi: beforeMulti, band: beforeBand, persist: true);
      } else if (_parked != null) {
        final store.PadDoc doc = _parked!;
        if (_multi.isEmpty && _band.isEmpty && _cur == null) {
          for (final store.PadStrokeDto d in doc.multi) {
            _multi.add(_fromDto(d));
          }
          for (final store.PadStrokeDto d in doc.band) {
            _band.add(_fromDto(d));
          }
        }
        _parked = null;
      }
      _persist = v;
    });
    _scheduleSave();
  }

  store.PadDoc _docNow() => padDocForSave(
        persist: _persist,
        liveMulti: <store.PadStrokeDto>[
          for (final PadStroke s in _multi) _toDto(s),
        ],
        liveBand: <store.PadStrokeDto>[
          for (final PadStroke s in _band) _toDto(s),
        ],
        parked: _parked,
      );

  /// 同步落盘（notify=false 给关窗 / 后台回调，那里不能 setState）。
  void _save({bool notify = true}) {
    _saveTimer?.cancel();
    if (!_ready) {
      _pendingSave = true;
      return;
    }
    try {
      final store.PadDoc doc = _docNow();
      _store.save(doc);
      if (notify && mounted) {
        setState(() => _saveNote = (_persist ? '已存 ' : '存档关闭 · 保留 ') +
            (doc.multi.length + doc.band.length).toString() +
            ' 笔');
      }
    } catch (e) {
      if (notify && mounted) {
        setState(() => _saveNote = '存失败 ' + e.toString());
      }
    }
  }

  @override
  void dispose() {
    _wtPollTimer?.cancel();
    input.WintabClient.instance.tick.removeListener(_syncFromWintabClient);
    input.WintabClient.instance.stop();
    _shapeTimer?.cancel();
    _shapeHoldCtl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _save(notify: false);
    super.dispose();
  }

  // 插件回调里抛异常会直接穿到 native 层 → 0xc000041d 整进程退出，必须兜住。
  void _onStylet(StylusMotionEvent e) {
    try {
      _handleStylet(e);
    } catch (err) {
      debugPrint('ink_pad: ' + err.toString());
    }
  }

  /// 唯一的落墨入口：stylet 事件与 Flutter 原始指针都汇到这里。
  void _applySample({
    required Offset raw,
    required double press,
    required double tilt,
    required int buttons,
    required bool inverted,
    required bool isDown,
    required bool isUp,
    required bool isCancel,
    required bool isHover,
    required int pointer,
    double? tiltReported,
    double? azimuth,
    double? oriReported,
    String feat = '',
  }) {
    // NaN / Inf 从入口就开始污染几何链（tilt → decl → ratio → halfN → 顶点）。
    if (!raw.dx.isFinite || !raw.dy.isFinite) return;
    // 时间戳 = Dart 侧事件到达的单调毫秒。**每个指针事件都取一次**，
    // 相邻事件必然不同。不能用桥的 pkTime：桥按 emit 节流（每 3 包推
    // 一次 sample），两个 8ms 间隔的 pointer 事件常读到同一个 pkTime，
    // dt=0 → speedOf 全 0 → 速度变细完全不生效（用户实测）。
    stylusClockMs = _clock.elapsedMilliseconds;
    double pressN = press.isFinite ? press : 0.0;
    // WinTab 模式下用桥推来的真实压力（8192 级）覆盖 Ink 的 1024 级。
    //
    // **只在压力 > 0 时覆盖**：笔悬停时桥也会推包（pressure=0），
    // 无条件覆盖会把真实压力冲成 0 —— 宽度直接归零，屏幕上就是
    // 「切到 WinTab 后完全不出墨」（实测踩过）。
    // 抬笔由 isUp 处理，不依赖这里。
    // **默认不接管压力**：桥目前还是硬编码 PACKET 索引，换设备/驱动就可能
    // 指错字段，喂错值直接表现为「切到 WinTab 后完全不出墨」。
    // 等运行时探测（自动定位压力字段）上线后，再把这里的开关打开。
    // 现在 WinTab 只用来**观测**（HUD 显示原始值），落墨仍走 Ink。
    final double? wtp = _wtPressure;
    if (kWintabDrivesPressure &&
        _wtActive &&
        wtp != null &&
        wtp.isFinite &&
        wtp > 0.001) {
      pressN = wtp.clamp(0.0, 1.0);
    }
    final double tiltN = tilt.isFinite ? tilt : 0.0;
    final double? azimN = (azimuth != null && azimuth.isFinite) ? azimuth : null;
    final StylusOutcome out = _machine.handle(
      pointer: pointer,
      buttons: buttons,
      inverted: inverted,
      isDown: isDown,
      isUp: isUp,
      isCancel: isCancel,
      isHover: isHover,
    );

    // 记录实测压力范围（落笔时才算，悬停的 0 不算）。
    if (isDown || (!isUp && !isHover && !isCancel)) {
      if (pressN < _pressSeenLo) _pressSeenLo = pressN;
      if (pressN > _pressSeenHi) _pressSeenHi = pressN;
    }


    // 笔样本比指针事件早到几毫秒，只吃刚落下的那一包。
    // 开关关掉时一律写 0：PadStroke.hasTilt 变假，宽度退回旧的 sin(2θ)
    // 模拟侧锋——这是给读不到 tilt 的设备留的退路。
    final TabSample? tab = _tiltOn ? _freshTab() : null;
    final bool tabTilt = tab != null && tab.tiltSupported;
    // 手动倾斜优先：滑块拉到 >=0 就完全忽略硬件值，方便直观对比。
    final bool manual = _tiltManual >= 0.0;
    final double manualRad = manual ? _tiltManual * math.pi / 180.0 : 0.0;
    // WinTab 桥给的倾斜（altitude → tiltDeg 已换算好，azimuth 直接是度）。
    // 优先级：手动滑块 > WinTab > 旧 penhid 桥 > Flutter 的 tilt。
    // 你这台机器的 Windows Ink 根本不上报 tilt（HUD 一直显示「未上报」），
    // 所以 WinTab 是唯一能拿到真实倾斜的通道。
    final bool wtTiltOk = _wtActive && _wtTiltDeg != null;
    final double wtTiltRad =
        wtTiltOk ? _wtTiltDeg! * math.pi / 180.0 : 0.0;
    final double wtAzRad = _wtAzimuthDeg * math.pi / 180.0;
    final double tiltEff = !_tiltOn
        ? 0.0
        : (manual
            ? manualRad
            : (wtTiltOk
                ? wtTiltRad
                : (tabTilt ? tab.tiltRad : tiltN)));
    // 手动模式下方位是「相对笔画方向的偏移」，真正的方位在 nibOf 里按
    // 每个点的笔画方向算出来（见 PadStroke.azimOffset）。
    final double? azEff = !_tiltOn
        ? null
        : (manual
            ? _tiltManualAz
            : (wtTiltOk
                ? wtAzRad
                : (tabTilt ? tab.azimuthRad : azimN)));

    // 光标截面预览：只记位置和压力。tilt / 方位 / 笔宽等全部在 painter
    // 里从**当前滑块值**实时读 —— 否则调滑块时光标不跟着变（用户实测：
    // 「怎么调这个光标都是那个位置」）。
    if (_showNibCursor) {
      // 运动方向：用相邻两点的位移算。位移太小就沿用上一次的方向，
      // 避免静止时方向乱跳。
      final Offset? prev = _cursorPrev;
      if (prev != null) {
        final double dx = raw.dx - prev.dx;
        final double dy = raw.dy - prev.dy;
        if (dx * dx + dy * dy > 0.25) {
          _cursorAngle = math.atan2(dy, dx);
        }
      }
      _cursorPrev = raw;
      _cursorAt = raw;
      _cursorPress = pressN;
    }

    final bool bandPane = raw.dy > _size.height / 2;
    // 防抖只作用于落墨点；橡皮用原始点，不然擦的位置会拖在笔尖后面。
    if (isDown) _stab.reset();
    // 滑块是 0..10 的「强度」，内部按 px 传给稳定器：10 ≈ 30px ≈ Krita 默认。
    _stab.distance = _stabDist * 3.0;
    final Offset p = out.eraser ? raw : _stab.push(raw);

    setState(() {
      _press = pressN;
      // HUD 显示和落墨几何（tiltEff/azEff）必须同源：之前这里没接
      // WinTab 分支，几何在用真实 tilt 而 HUD 还显示「未上报」，
      // 用户看到的参数永远是空的。
      _tilt = !_tiltOn
          ? null
          : (manual
              ? manualRad
              : (wtTiltOk
                  ? wtTiltRad
                  : (tabTilt ? tab.tiltRad : tiltReported)));
      _ori = !_tiltOn
          ? null
          : (manual
              ? _tiltManualAz
              : (wtTiltOk
                  ? wtAzRad
                  : (tabTilt ? tab.azimuthRad : oriReported)));
      _buttons = buttons;
      _eraser = out.eraser;
      _feat = feat;
      if (out.eraser) {
        _cur = null;
        final int hit = _eraseAt(p, 9.0);
        // 擦在空白上：没有命中就不落盘（避免每帧写一次存档）。
        // setState 已经在外面这个闭包里，无害；但要跳过 _scheduleSave。
        if (hit == 0) _eraseMissed = true;
      } else if (isDown) {
        _curBand = _compare && bandPane;
        _resetShapeHold();
        // 落笔瞬间的 pressure 常是 1.0（驱动还没报真实值），先记下来，
        // 等第一个 move 的真实压力到了再回填 —— 否则起笔永远是满压，
        // 屏幕上就是「一落笔就很粗」。
        _downPressPending = pressN >= 0.999;
        _cur = PadStroke(width: _width, brush: _brush, snap: _snapshotNow())
          ..add(p, pressN, tiltEff, azEff);
      } else if (_cur != null) {
        // 回填落笔压力：第一个真实压力到了就替换掉那个假的 1.0。
        if (_downPressPending && _cur!.pres.isNotEmpty) {
          _cur!.pres[0] = pressN;
          _downPressPending = false;
        }
        // 形状一旦落定就锁定到抬笔：此后再追加点会在规整图形末尾拖出
        // 一条多余的线（笔尖还在动，但形状已经不该变了）。
        if (!_shapeApplied) {
          _cur!.add(p, pressN, tiltEff, azEff);
          _trackShapeHold(p);
        }
      }
      if ((isUp || isCancel) && _cur != null) {
        // 抬笔压力是笔尖离板前最后一次真实读数：点一下没有任何 move
        // 来回填压力（_downPressPending 等不到第二样本），不并进来的话
        // 单点 dab 只有 down 瞬间的假值 —— 忽大忽小（用户实测）。
        final PadStroke cur0 = _cur!;
        if (cur0.pres.isNotEmpty) {
          if (pressN > cur0.pres.last) {
            cur0.pres[cur0.pres.length - 1] = pressN;
          }
          if (cur0.tilts.isNotEmpty && tiltEff.isFinite) {
            cur0.tilts[cur0.tilts.length - 1] = tiltEff;
          }
        }
        final PadStroke done = _cur!;
        _cur = null;
        _resetShapeHold();
        // 单点也落盘：点一下 = 一个墨点（dab 分支专门画它）。
        // 旧判据 length>1 || total>0.5 会把它整个丢掉 —— 用户实测
        // 「点一个点不被记录落到纸上」的第一半。
        if (done.pts.isNotEmpty) {
          final List<PadStroke> pane = _curBand ? _band : _multi;
          // 笔数上限：到顶就不再加，HUD 会提示「笔迹超上限，建议清空」。
          // 静默删最早的一笔会让撤销栈和画布不一致，所以只挡新增。
          if (pane.length < kMaxStrokesPerPane) {
            pane.add(done);
          } else {
            _strokeCapHit = true;
          }
        }
      }
      // 橡皮擦在空白上不落盘；其余情况正常保存。
      if (out.eraser && _eraseMissed) {
        _eraseMissed = false;
      } else if (isUp || isCancel || out.eraser) {
        _scheduleSave();
      }
    });
  }

  /// 停笔计时：笔尖在 [_shapeHoldSlop] 内不动超过 [_shapeHoldMs] 就把这一笔
  /// 换成规整图形。移动超过 slop 就重新计时（inklus 的 _trackHold 同一套判据）。
  void _trackShapeHold(Offset p) {
    if (!_shapeOn || _shapeApplied) return;
    final PadStroke? cur = _cur;
    if (cur == null || cur.pts.length < 4) return;
    final Offset? a = _shapeAnchor;
    if (a == null || (p - a).distance > _shapeHoldSlop) {
      _shapeAnchor = p;
      _shapeTimer?.cancel();
      _shapeTimer = Timer(Duration(milliseconds: _shapeHoldMs), _applyShape);
    }
  }

  void _resetShapeHold() {
    _shapeTimer?.cancel();
    _shapeTimer = null;
    _shapeAnchor = null;
    _shapeApplied = false;
  }

  /// 到点：识别当前这一笔，命中就把点列换成规整图形。
  void _applyShape() {
    if (!mounted) return;
    final PadStroke? cur = _cur;
    if (cur == null || cur.pts.length < 4) return;
    final PadShapeHit? hit =
        detectPadShape(cur.pts, minScore: _shapeMinScore);
    if (hit == null) {
      setState(() => _shapeNote = '不像图形，保持原样');
      return;
    }
    setState(() {
      // 只换几何，压力 / tilt / 方位按原笔迹首点铺满，笔锋与浓淡不变。
      final double press = cur.pres.isEmpty ? 1.0 : cur.pres.first;
      final double tilt = cur.tilts.isEmpty ? 0.0 : cur.tilts.first;
      final double az = cur.azims.isEmpty ? double.nan : cur.azims.first;
      cur.pts
        ..clear()
        ..addAll(hit.points);
      cur.pres
        ..clear()
        ..addAll(List<double>.filled(hit.points.length, press));
      cur.tilts
        ..clear()
        ..addAll(List<double>.filled(hit.points.length, tilt));
      cur.azims
        ..clear()
        ..addAll(List<double>.filled(hit.points.length, az));
      // 时间戳与点数必须同步重建：形状替换后旧 times 长度对不上，
      // speedOf() 会错位（times.length != pts.length 时按 0 处理，
      // 整笔速度归零 = 粗细突变）。按均速铺一个合理序列。
      cur.spds = <double>[];
      final int t0 = cur.times.isNotEmpty ? cur.times.first : stylusClockMs;
      final int t1 = cur.times.isNotEmpty && cur.times.length > 1
          ? cur.times.last
          : t0 + (hit.points.length * 5).clamp(1, 100000);
      cur.times
        ..clear()
        ..addAll(List<int>.generate(hit.points.length,
            (int i) => t0 + ((t1 - t0) * i / math.max(1, hit.points.length - 1)).round()));
      _shapeApplied = true;
      _shapeNote = hit.shape.name +
          '  score ' +
          hit.score.toStringAsFixed(2) +
          '  ' +
          hit.points.length.toString() +
          ' 点';
    });
  }

  /// HID 桥（windows/runner/pen_hid_bridge.cpp）送来的实时朝向：直接读数位板 HID 报文的 X/Y Tilt。
  static const MethodChannel _wintabChannel = MethodChannel('notecraft/penhid');

  /// 笔刷二级参数面板：展开的笔号（-1 = 收起）。页内展开，不用
  /// showDialog —— 这个页面嵌在三页签壳里，对话框关闭时整进程会退。
  int _brushPanelFor = -1;

  /// 单调毫秒时钟（Ink 模式的速度基准；WinTab 用包自带的 pkTime）。
  final Stopwatch _clock = Stopwatch()..start();

  // ---- WinTab 桥（8192 级压力 + 毫秒时间戳）----
  static const MethodChannel _wtChannel = MethodChannel('notecraft/wintab');
  /// 桥自检后的可用状态（null = 还没问过）。
  bool? _wtOk;
  /// 字段是否已锁定（探测成功，压力/时间/倾斜索引都定位了）。
  bool _wtLocked = false;
  /// 上下文是否打开成功（open 与 locked 分开，才能说清卡在哪一步）。
  bool _wtOpen = false;
  int _wtPackets = 0;
  int _wtMaxSeen = 0;
  String _wtStatus = '未连接';
  /// 最近一包的真实压力（0..1，按 8191 归一化）。
  double? _wtPressure;
  /// 最近一包的压力原始值（0..8191），HUD 用来看精度。
  int _wtPressureRaw = 0;
  /// 最近一包的时间戳（毫秒）。用来做速度。
  int _wtTimeMs = 0;
  /// 最近一包的倾斜（度）。
  double _wtAltitudeDeg = 0;
  /// 桥换算好的 tilt（90 - altitude，度）。null = 桥没给这个字段。
  double? _wtTiltDeg;
  double _wtAzimuthDeg = 0;
  // _wtSamples 字段已删（状态改由 status 轮询刷新）。
  // _wtUiTick 已删（节流 setState 改由 WintabClient.tick 通知驱动）。

  bool get _wtActive =>
      kInkInputApi == InkInputApi.winTab && (_wtOk ?? false);
  TabSample? _tab;
  int _tabCount = 0;
  String _tabStatus = '未初始化';

  /// 只有刚落到的样本才可信：笔停下后旧朝向不能继续污染新的一笔。
  TabSample? _freshTab() {
    final TabSample? s = _tab;
    if (s == null) return null;
    if (DateTime.now().difference(s.at).inMilliseconds > 150) return null;
    return s;
  }

  Future<void> _onWintabCall(MethodCall m) async {
    if (m.method != 'sample') return;
    final TabSample? s = TabSample.fromMap(m.arguments);
    if (s == null || !mounted) return;
    setState(() {
      _tab = s;
      _tabCount++;
    });
  }

  /// 接上 C++ 的 WinTab 桥，问一次自检结果。
  ///
  /// 桥那边会先验证「压力 <= 8191 且时间戳接近系统时钟」，不通过就不启用，
  /// 所以这里拿到的 ok=false 是可信的「本机没有可用 WinTab」。
  /// 探测期间的状态轮询：锁定前桥不会发 sample（enabled 要等 locked），
  /// 所以 HUD 只能主动拉 status 才能看到「收到几包 / 峰值压力」。
  Timer? _wtPollTimer;

  /// 把 WintabClient 的单例快照抄进 lab 自己的字段。
  ///
  /// 通道 handler 只能挂一个：正式链（paged_ink_layer）现在用同一个
  /// WintabClient 取压力，lab 再挂自己的 handler 会把它的抢掉 —— 于是
  /// 「lab 一开，阅读区就没压感；lab 一关才有」，两边互相踢。现在数据
  // 源只有一个，lab 只做显示与调试。
  void _syncFromWintabClient() {
    final input.WintabSample s = input.WintabClient.instance.sample;
    if (!mounted) return;
    setState(() {
      _wtOk = s.ok;
      _wtLocked = s.locked;
      _wtOpen = s.open;
      _wtPackets = s.packets;
      _wtMaxSeen = s.maxSeen;
      _wtStatus = s.status;
      _wtPressure = s.pressure;
      _wtPressureRaw = s.pressureRaw;
      _wtTimeMs = s.timeMs;
      _wtAltitudeDeg = s.altitudeDeg;
      _wtTiltDeg = s.tiltDeg;
      _wtAzimuthDeg = s.azimuthDeg;
      // 注意：stylusClockMs 不从这里写。速度用的时钟必须是「每个指针事件
      // 取一次」的单调毫秒（见 _applySample），桥的 pkTime 是驱动自己的
      // 时基、且 sample 推送晚于 pointer 事件，写回去会让 dt 打架。
    });
  }

  void _startWtPolling() {
    _wtPollTimer?.cancel();
    if (kInkInputApi != InkInputApi.winTab) return;
    // 订阅单例通知即可：WintabClient 自带 2 秒 status 轮询与每包 tick，
    // lab 再发一遍 IPC 是重复劳动（也是以前「包数恒 0」那类不同步的源头）。
    input.WintabClient.instance.tick.addListener(_syncFromWintabClient);
  }

  Future<void> _initWinTabBridge() async {
    // handler 归 WintabClient（见 _syncFromWintabClient 注释）；lab 只启动单例。
    await input.WintabClient.instance.start();
    try {
      final Object? r = await _wtChannel.invokeMethod<Object>('status');
      if (!mounted) return;
      if (r is Map) {
        setState(() {
          _wtOk = r['ok'] == true;
          _wtLocked = r['locked'] == true;
          _wtOpen = r['open'] == true;
          _wtPackets = (r['samples'] as num?)?.toInt() ?? 0;
          _wtMaxSeen = (r['maxSeen'] as num?)?.toInt() ?? 0;
          _wtStatus = (r['status'] ?? '').toString();
        });
      } else {
        setState(() {
          _wtOk = false;
          _wtStatus = '桥未响应';
        });
      }
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _wtOk = false;
        _wtStatus = '不可用：' + err.toString();
      });
    }
    _startWtPolling();
    // enable 已由 WintabClient.start() 按偏好设置，lab 不再重复发。
  }

  Future<void> _initWintab() async {
    _wintabChannel.setMethodCallHandler(_onWintabCall);
    // 首包要等第一份输入报告解析完才有设备表：先问几轮，拿到 ready 就停。
    for (int attempt = 0; attempt < 20; attempt++) {
      try {
        final Object? info = await _wintabChannel.invokeMethod<Object>('info');
        if (!mounted) return;
        final String text = info is String ? info : info.toString();
        setState(() => _tabStatus = text);
        if (text.contains('ready')) return;
      } catch (err) {
        if (!mounted) return;
        setState(() => _tabStatus = '不可用 ' + err.toString());
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }



  int _styCount = 0;
  String _styNote = '';

  static String _deg(double? rad) =>
      rad == null ? '未上报' : (rad * 180 / math.pi).toStringAsFixed(1) + '°';

  static String _num(double? v) => v == null ? '未上报' : v.toStringAsFixed(3);

  void _handleStylet(StylusMotionEvent e) {
    _styCount++;
    _styNote = e.phase.name +
        '  tilt ' +
        _deg(e.tilt) +
        ' (x ' +
        _deg(e.tiltX) +
        ' y ' +
        _deg(e.tiltY) +
        ')' +
        '  方位 ' +
        _deg(e.orientation) +
        '  旋转 ' +
        _deg(e.barrelRotation) +
        '  切向压 ' +
        _num(e.tangentialPressure) +
        '  压力 ' +
        _num(e.normalizedPressure) +
        (e.features.isEmpty
            ? ''
            : '  [' +
                e.features.map((StylusFeature f) => f.name).join(',') +
                ']');
    _applySample(
      raw: e.localPosition,
      press: e.normalizedPressure ?? 1.0,
      tilt: e.tilt ?? 0.0,
      buttons: e.buttons,
      inverted: e.tool == StylusTool.eraser,
      isDown: e.phase == StylusPhase.down,
      isUp: e.phase == StylusPhase.up || e.phase == StylusPhase.removed,
      isCancel: e.phase == StylusPhase.cancel,
      isHover: e.phase == StylusPhase.hover,
      pointer: e.pointerIdentifier ?? 0,
      tiltReported: e.tilt,
      oriReported: e.orientation,
      feat: e.features.isEmpty
          ? ''
          : e.features.map((StylusFeature f) => f.name).join(','),
    );
  }

  /// 直接吃 Flutter 的 PointerEvent（kUseStylet=false 时走这条）。
  void _fromPointer(
    PointerEvent e, {
    bool down = false,
    bool up = false,
    bool cancel = false,
    bool hover = false,
  }) {
    // WinTab 模式（驱动勾掉 Windows Ink）下，笔是靠 CXO_SYSTEM 驱动
    // **鼠标**的：Flutter 的 embedder 只认 WM_POINTER，收不到笔事件，
    // 只能收到鼠标事件。所以这里必须放行 mouse —— 但只在桥已锁定
    // （_wtActive）时放行，普通鼠标不会被误当成笔。
    // **不能要求 _wtActive（已锁定）才放行鼠标**：锁定需要收到包，
    // 收包需要用户画，画又要求先放行 —— 死锁（用户实测「画了好多笔
    // 包数还是 0，根本没墨」）。只要切到了 WinTab 通道就放行鼠标，
    // 压力在锁定前用 0.5 兜底，锁定后自动换成桥的真实值。
    final bool wtMousePen =
        kInkInputApi == InkInputApi.winTab &&
        e.kind == ui.PointerDeviceKind.mouse;
    if (e.kind != ui.PointerDeviceKind.stylus &&
        e.kind != ui.PointerDeviceKind.invertedStylus &&
        !wtMousePen) {
      return;
    }
    // **WinTab 鼠标模式只认「按住」的事件**：驱动把笔映射成鼠标后，
    // 笔一抬鼠标就开始空移动（hover / 无按键 move）。这些事件原来也
    // 会走到 _applySample 更新 _press / 光标 —— 用户实测「没下笔
    // 黄色参数都在乱跑」。抬笔（up）必须放行，否则笔画永远不提交。
    final bool mouseHeld = (e.buttons & kPrimaryMouseButton) != 0;
    if (wtMousePen && !down && !up && !cancel && !mouseHeld) {
      return;
    }
    double press = normalizedPointerPressure(e);
    if (wtMousePen) {
      // 鼠标的 pressure 恒为 1.0，没有意义；真实压力来自桥的包。
      // 桥还没锁定时压力未知 —— 用 0.5 兜底，保证至少能画出线。
      press = _wtPressure ?? 0.5;
    }
    _rawPress = e.pressure;
    _applySample(
      raw: e.localPosition,
      press: press,
      tilt: e.tilt,
      buttons: e.buttons,
      inverted: e.kind == ui.PointerDeviceKind.invertedStylus,
      isDown: down,
      isUp: up,
      isCancel: cancel,
      isHover: hover,
      pointer: e.pointer,
      tiltReported: e.tilt > 0 ? e.tilt : null,
      oriReported: null,
      feat: '',
    );
  }

  /// 返回真正被擦到的笔数：0 = 擦在空白上，调用方不该刷新 / 落盘。
  int _eraseAt(Offset p, double r) {
    int hit = padApplyErase(_multi, p, r, mask: _maskErase);
    hit += padApplyErase(_band, p, r, mask: _maskErase);
    return hit;
  }

  Widget _chip(int i) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(kBrushNames[i], style: const TextStyle(fontSize: 12)),
        selected: _brush == i,
        onSelected: (_) => setState(() {
          _brush = i;
          // 切笔时把锥度填成该笔的默认收锋比例：面板上的数字从此就是
          // 实际落墨用的数字，不再有「面板显示 0.6、实际又叠一次基线」。
          _taperRatio =
              kTaperRatio[i.clamp(0, kTaperRatio.length - 1)];
        }),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _slider(
    String name,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged, {
    String? valueText,
    double width = 218,
  }) {
    return SizedBox(
      width: width,
      child: Row(
        children: <Widget>[
          // 标签固定宽度 + 省略号：长标签（「倾斜·手动 关」）以前会把
          // 滑块和数值挤到行外，屏幕上就是一坨方块。
          SizedBox(
            width: 66,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFFB9BDC4), fontSize: 12),
            ),
          ),
          Expanded(
            child: Slider(
              value: value,
              min: min,
              max: max,
              onChanged: (double v) => setState(() => onChanged(v)),
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              valueText ?? value.toStringAsFixed(2),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFFB9BDC4), fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }

  /// 一个小号下拉：铅笔硬度档位 / 颗粒纹理这类「枚举」参数用它，
  /// 比滑块好点也不占地方（工具栏是 Wrap，会自动换行）。
  /// 一个小号下拉：铅笔硬度档位 / 颗粒纹理这类「枚举」参数用它，
  /// 比滑块好点也不占地方（工具栏是 Wrap，会自动换行）。
  /// 用 isExpanded 撑满固定宽度，避免 Row 里给 DropdownButton 无限宽约束。
  Widget _picker(
    String name,
    List<String> items,
    int index,
    ValueChanged<int> onChanged, {
    double width = 132,
  }) {
    return SizedBox(
      width: width,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: index.clamp(0, items.length - 1),
          isDense: true,
          isExpanded: true,
          dropdownColor: const Color(0xFF2B2F36),
          style: const TextStyle(color: Color(0xFFE6E8EB), fontSize: 12),
          items: <DropdownMenuItem<int>>[
            for (int i = 0; i < items.length; i++)
              DropdownMenuItem<int>(
                value: i,
                child: Text(
                  name + " " + items[i],
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (int? v) {
            if (v == null) return;
            setState(() => onChanged(v));
          },
        ),
      ),
    );
  }

  Widget _curvePreview() {
    return SizedBox(
      width: 54,
      height: 34,
      child: CustomPaint(painter: _CurvePainter(_tune)),
    );
  }

  Widget _toolbar() {
    return Container(
      color: const Color(0xFF212328),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 2,
        runSpacing: 4,
        children: <Widget>[
          for (int i = 0; i < kBrushNames.length; i++) _chip(i),
          const SizedBox(width: 8),
          _slider('宽度', _widthScale, 0.5, 4.0, (double v) => _widthScale = v),
          _slider('锥度', _taperRatio, 0.0, 1.0, (double v) => _taperRatio = v),
          _slider('防抖', _stabDist, 0.0, 10.0, (double v) => _stabDist = v),
          _slider('不透明度', _alpha, 0.2, 1.0, (double v) => _alpha = v),
          _slider('纸纹', _paperStrength, 0.0, 2.5, (double v) {
            _paperStrength = v;
            _rebakePaper();
          }),
          _slider('B 平滑', _bandSmoothPx, 0.0, 24.0, (double v) => _bandSmoothPx = v),
          _slider('侧锋', _tiltGain, 0.0, 3.0, (double v) => _tiltGain = v),
          // 形状识别：开关 + 按住时长（可直接输入毫秒）+ 接受阈值。
          SizedBox(
            width: 132,
            child: Row(
              children: <Widget>[
                const Text('形状',
                    style: TextStyle(color: Color(0xFFB9BDC4), fontSize: 12)),
                Switch(
                  value: _shapeOn,
                  onChanged: (bool v) => setState(() {
                    _shapeOn = v;
                    if (!v) _resetShapeHold();
                  }),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 128,
            child: TextField(
              controller: _shapeHoldCtl,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: Color(0xFFE6E8EB), fontSize: 12),
              decoration: const InputDecoration(
                labelText: '按住 ms',
                labelStyle: TextStyle(color: Color(0xFFB9BDC4), fontSize: 11),
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              ),
              onSubmitted: (String v) {
                final int? ms = int.tryParse(v.trim());
                if (ms != null && ms >= 100 && ms <= 5000) {
                  setState(() => _shapeHoldMs = ms);
                }
              },
            ),
          ),
          _slider('识别阈值', _shapeMinScore, 0.5, 0.99,
              (double v) => _shapeMinScore = v),
          // 笔刷个性参数（铅笔粗细/钢笔角度/毛笔斜率/笔尖偏移/速度变细/
          // 压感曲线）收进二级菜单 —— 用户要求「参数集成到每个笔刷的
          // 二级菜单」：第一屏只留笔记常用，这里一个按钮进当前笔的面板。
          TextButton.icon(
            onPressed: () => setState(() => _brushPanelFor =
                _brushPanelFor == _brush ? -1 : _brush),
            icon: const Icon(Icons.tune, size: 15),
            label: Text('笔刷参数 · ' +
                kBrushNames[_brush.clamp(0, kBrushNames.length - 1)],
                style: const TextStyle(fontSize: 12)),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF9AB0C8),
            ),
          ),
          // 光标截面预览：把笔尖实时形状画在光标位置。
          SizedBox(
            width: 150,
            child: Row(
              children: <Widget>[
                Text(
                  _showNibCursor ? '截面光标·开' : '截面光标·关',
                  style: const TextStyle(
                      color: Color(0xFFB9BDC4), fontSize: 12),
                ),
                Switch(
                  value: _showNibCursor,
                  onChanged: (bool v) => setState(() {
                    _showNibCursor = v;
                    if (!v) _cursorAt = null;
                  }),
                ),
              ],
            ),
          ),
          // 笔输入通道：WinTab 能拿到 8192 级压力 + 毫秒时间戳，
          // Windows Ink 硬上限 1024 级。切换需要重启（和 Krita 一样）。
          Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text('输入',
                    style: TextStyle(color: Color(0xFFB9BDC4), fontSize: 12)),
                const SizedBox(width: 6),
                DropdownButton<InkInputApi>(
                  value: kInkInputApi,
                  dropdownColor: const Color(0xFF232426),
                  style: const TextStyle(color: Color(0xFFE8E8E8), fontSize: 12),
                  underline: const SizedBox.shrink(),
                  items: const <DropdownMenuItem<InkInputApi>>[
                    DropdownMenuItem<InkInputApi>(
                      value: InkInputApi.windowsInk,
                      child: Text('Ink (1024级)'),
                    ),
                    DropdownMenuItem<InkInputApi>(
                      value: InkInputApi.winTab,
                      child: Text('WinTab (8192级)'),
                    ),
                  ],
                  onChanged: (InkInputApi? v) async {
                    if (v == null || v == kInkInputApi) return;
                    setState(() => kInkInputApi = v);
                    // 切换后必须（重新）启动状态轮询：之前只有 init 时
                    // 调过一次，而 init 时通道还是 Ink —— 定时器根本没开，
                    // HUD 的「探测中 N 包」永远是 0（用户实测）。
                    _startWtPolling();
                    try {
                      await _wtChannel.invokeMethod<Object>('enable',
                          <String, Object>{'on': v == InkInputApi.winTab});
                    } catch (_) {}
                    if (!mounted) return;
                    // **热切换**：桥的 enable 立刻生效，不用重启。
                    // （Krita 那个界面标着「需要重启」，是因为它重建整套
                    //  Qt 输入后端；我们的桥只有一个开关。）
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(
                        content: Text(v == InkInputApi.winTab
                            ? '已切到 WinTab：画一笔让它自动识别压力字段'
                            : '已切到 Windows Ink（1024 级）'),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                ),
              ],
            ),
          SizedBox(
            width: 150,
            child: Row(
              children: <Widget>[
                Text(
                  _tiltOn ? '倾斜·硬件' : '倾斜·模拟',
                  style: const TextStyle(
                      color: Color(0xFFB9BDC4), fontSize: 12),
                ),
                Switch(
                  value: _tiltOn,
                  onChanged: (bool v) => setState(() => _tiltOn = v),
                ),
              ],
            ),
          ),
          // 手动倾斜：-1 表示用硬件值。拉到 0..75 就强制这个角度，
          // 用来直观验证「倾斜到底怎么影响笔锋」，也照顾读不到 tilt 的笔。
          _slider(
            '手动倾斜',
            _tiltManual,
            -1.0,
            75.0,
            (double v) => _tiltManual = v,
            valueText: _tiltManual < 0
                ? '关'
                : _tiltManual.toStringAsFixed(0) + '°',
          ),
          _slider(
            '倾斜方位',
            _tiltManualAz * 180 / math.pi,
            0.0,
            360.0,
            (double v) => _tiltManualAz = v * math.pi / 180.0,
            valueText: (_tiltManualAz * 180 / math.pi).toStringAsFixed(0) + '°',
          ),
          _picker('铅笔', kPencilGrades, _pencilGrade,
              (int i) => _pencilGrade = i),
          _picker('颗粒', kPencilTextureNames, _pencilTexture,
              (int i) => _pencilTexture = i),
          SizedBox(
            width: 150,
            child: Row(
              children: <Widget>[
                const Text(
                  'A/B 对照',
                  style: TextStyle(color: Color(0xFFB9BDC4), fontSize: 12),
                ),
                Switch(
                  value: _compare,
                  onChanged: (bool v) => setState(() => _compare = v),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 160,
            child: Row(
              children: <Widget>[
                Text(
                  _maskErase ? '橡皮·遮罩' : '橡皮·整笔',
                  style: const TextStyle(
                      color: Color(0xFFB9BDC4), fontSize: 12),
                ),
                Switch(
                  value: _maskErase,
                  onChanged: (bool v) => setState(() => _maskErase = v),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 158,
            child: Row(
              children: <Widget>[
                Text(
                  _persist ? '笔迹存档·开' : '笔迹存档·关',
                  style: const TextStyle(
                      color: Color(0xFFB9BDC4), fontSize: 12),
                ),
                Switch(
                  value: _persist,
                  onChanged: _setPersist,
                ),
              ],
            ),
          ),
          // 自动校准：把实测到的最低压力填进起点。数位板最低压力往往
          // 不是 0（本机实测 91/1024 ≈ 0.09），不校准的话「最小出墨」
          // 永远到不了设定值，画不出细线。
          Tooltip(
            message: '实测压力范围 ' +
                _pressSeenLo.toStringAsFixed(3) +
                ' ~ ' +
                _pressSeenHi.toStringAsFixed(3) +
                '\n点一下把最低值填进「压感起点」',
            child: ActionChip(
              label: Text(
                '校准 ' + _pressSeenLo.toStringAsFixed(2),
                style: const TextStyle(fontSize: 11),
              ),
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() {
                if (_pressSeenHi > _pressSeenLo) {
                  _curveLo = _pressSeenLo.clamp(0.0, 0.6);
                  _curveHi = _pressSeenHi.clamp(0.4, 1.0);
                }
              }),
            ),
          ),
          // 压感曲线三件套搬进二级菜单；这里留一个直达按钮。
          TextButton(
            onPressed: () => setState(() => _brushPanelFor = _brush),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF9AB0C8),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: Size.zero,
            ),
            child: Text('压感曲线 ' + _tune.label,
                style: const TextStyle(fontSize: 12)),
          ),
          _curvePreview(),
          for (final _CurvePreset p in kCurvePresets)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: ActionChip(
                label: Text(p.name, style: const TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _curveLo = p.lo;
                  _curveHi = p.hi;
                  _curveGamma = p.gamma;
                }),
              ),
            ),
          TextButton(
            onPressed: () => setState(() {
              _multi.clear();
              _band.clear();
              _cur = null;
              // 立即同步落盘，不走 200ms debounce：用户点清空后常常马上关窗，
              // 等 debounce 会丢，下次打开旧笔迹又回来。
              _save();
            }),
            child: const Text('清空'),
          ),
          TextButton(
            onPressed: () => setState(() {
              if (_multi.isNotEmpty) _multi.removeLast();
              if (_band.isNotEmpty) _band.removeLast();
              _scheduleSave();
            }),
            child: const Text('各撤一笔'),
          ),
          TextButton.icon(
            onPressed: _showHelp,
            icon: const Icon(Icons.help_outline, size: 15),
            label: const Text('参数说明'),
          ),
          TextButton.icon(
            onPressed: _resetBrushDefaults,
            icon: const Icon(Icons.restore, size: 15),
            label: const Text('还原默认值'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFC8A080),
            ),
          ),
        ],
      ),
    );
  }

  /// 每支笔的宽度公式文本（给人看的，和 brushWidthFactor 的实现一一对应）。
  ///
  /// 改公式实现时必须同步改这里 —— 面板是用户「亲眼核对」的唯一入口，
  /// 显示和实际不一致比不显示更糟。
  String _widthFormulaText(int brush) {
    final double lo = widthTune.inkFloor[brush.clamp(0, 6)];
    switch (brush) {
      case 0:
        return '1.0  （不吃压感）';
      case 1:
        return lo.toStringAsFixed(2) +
            ' + ' +
            (1 - lo).toStringAsFixed(2) +
            '·p^' +
            widthTune.softGamma.toStringAsFixed(2);
      case 2:
        return widthTune.pencilLo.toStringAsFixed(2) +
            ' + ' +
            (widthTune.pencilHi - widthTune.pencilLo).toStringAsFixed(2) +
            '·p';
      case 3:
        return 'nib(θ) · (' +
            widthTune.penPressLo.toStringAsFixed(2) +
            ' + ' +
            (1 - widthTune.penPressLo).toStringAsFixed(2) +
            '·p)';
      case 4:
        return lo.toStringAsFixed(2) +
            ' + ' +
            (1 - lo).toStringAsFixed(2) +
            '·p^' +
            widthTune.brushSlope.toStringAsFixed(2);
      case 5:
        return '1.0  （不吃压感）';
      default:
        return lo.toStringAsFixed(2) +
            ' + ' +
            (1 - lo).toStringAsFixed(2) +
            '·p';
    }
  }

  /// 二级菜单：当前笔的全部个性参数，页内展开（不用对话框，见 _showHelp 注释）。
  ///
  /// 用户要求「参数集成到每个笔刷的二级菜单」：工具栏第一屏只留
  /// 笔记常用（宽度/锥度/防抖/不透明度/侧锋…），笔刷个性（钢笔角度、
  /// 铅笔浓淡曲线、毛笔斜率、速度变细、压感曲线三件套）收进这里，
  /// 且**按笔独立** —— 每支笔打开看到的是它自己的值。
  Widget _brushParamsPanel() {
    final int b = _brushPanelFor;
    if (b < 0) return const SizedBox.shrink();
    Widget row(String name, Widget child) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 92,
                child: Text(name,
                    style: const TextStyle(
                        color: Color(0xFFB9BDC4), fontSize: 12)),
              ),
              child,
            ],
          ),
        );
    return Container(
      width: double.infinity,
      color: const Color(0xFF1B1D20),
      // 限高 + 滚动：内容再多重叠行也不会把画布挤出屏幕。
      constraints: const BoxConstraints(maxHeight: 230),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Wrap(
          spacing: 4,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(kBrushNames[b],
              style: const TextStyle(
                  color: Color(0xFFE8E8E8),
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
          TextButton(
            onPressed: () => setState(() => _brushPanelFor = -1),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: Size.zero,
              foregroundColor: const Color(0xFF9AB0C8),
            ),
            child: const Text('收起', style: TextStyle(fontSize: 12)),
          ),
          row('名义宽', SizedBox(
            width: 180,
            child: Slider(
              value: kBaseWidth[b].clamp(0.2, 30.0),
              min: 0.2,
              max: 30.0,
              onChanged: (double v) => setState(() => kBaseWidth[b] = v),
            ),
          )),
          row('固有透明度', SizedBox(
            width: 180,
            child: Slider(
              value: kBrushAlpha[b],
              min: 0.05,
              max: 1.0,
              onChanged: (double v) => setState(() => kBrushAlpha[b] = v),
            ),
          )),
          row('收锋比例', SizedBox(
            width: 180,
            child: Slider(
              value: kTaperRatio[b],
              min: 0.0,
              max: 1.5,
              onChanged: (double v) => setState(() {
                kTaperRatio[b] = v;
                if (b == _brush) _taperRatio = v;
              }),
            ),
          )),
          row('速度变细', SizedBox(
            width: 180,
            child: Slider(
              value: widthTune.speedThin,
              min: 0.0,
              max: 1.0,
              onChanged: (double v) =>
                  setState(() => widthTune.speedThin = v),
            ),
          )),
          row('压感起点', _slider('', _curveLo, 0.0, 0.6,
              (double v) => _curveLo = v, width: 180)),
          row('压感终点', _slider('', _curveHi, 0.4, 1.0,
              (double v) => _curveHi = v, width: 180)),
          row('压感曲率', _slider('', _curveGamma, 0.3, 2.5,
              (double v) => _curveGamma = v, width: 180)),
          if (b == 1)
            row('软头曲率', _slider('', widthTune.softGamma, 0.3, 3.0,
                (double v) => widthTune.softGamma = v, width: 180)),
          if (b == 2) ...<Widget>[
            row('铅笔细', _slider('', widthTune.pencilLo, 0.0, 1.0,
                (double v) => widthTune.pencilLo = v, width: 180)),
            row('铅笔粗', _slider('', widthTune.pencilHi, 0.0, 1.5,
                (double v) => widthTune.pencilHi = v, width: 180)),
            row('铅笔淡', _slider('', widthTune.pencilDarkLo, 0.0, 1.0,
                (double v) => widthTune.pencilDarkLo = v, width: 180)),
            row('浓淡曲率', _slider('', widthTune.pencilDarkGamma, 0.3, 3.0,
                (double v) => widthTune.pencilDarkGamma = v, width: 180)),
          ],
          if (b == 3) ...<Widget>[
            row('钢笔角度', _slider('', widthTune.penAngle, 0.0, math.pi,
                (double v) => widthTune.penAngle = v, width: 180)),
            row('薄边比', _slider('', widthTune.penThin, 0.02, 1.0,
                (double v) => widthTune.penThin = v, width: 180)),
            row('压感份额', _slider('', widthTune.penPressLo, 0.0, 1.0,
                (double v) => widthTune.penPressLo = v, width: 180)),
          ],
          if (b == 4 || b == 6)
            row('毛笔斜率', _slider('', widthTune.brushSlope, 0.0, 3.0,
                (double v) => widthTune.brushSlope = v, width: 180)),
          if (b == 4 || b == 6)
            row('笔尖偏移', _slider('', widthTune.nibSkew, 0.0, 1.5,
                (double v) => widthTune.nibSkew = v, width: 180)),
        ],
      ),
      ),
    );
  }

  /// 笔刷参数面板：**名义宽 / 宽度公式 / 不透明度 / 收锋**，前三项可直接编辑。
  ///
  /// 用户要求「亲眼看到公式和计算结果，并且能手动改」：
  /// 滑块只给一个范围，看不出这一笔到底用了什么数。这里把每一项拆成
  /// 「输入框 + 实时结果」，改完立刻影响下一笔（已落墨的笔迹吃自己的快照）。
  Widget _brushFormulaPanel() {
    final int b = _brush.clamp(0, kBrushNames.length - 1);
    final double pressNow = _press.isFinite ? _press.clamp(0.0, 1.0) : 0.0;
    final double pTuned = _tune.at(pressNow);
    final double coef = brushWidthFactor(
      b,
      pTuned,
      0.0,
      inkFloor: widthTune.inkFloor[b],
    );
    final double nameW = kBaseWidth[b];
    final double effW = nameW * _widthScale;
    final double radius = effW * 0.5 * coef;
    final double taperPx = effW * _taperRatio;
    final double alphaEff =
        (_alpha * kBrushAlpha[b]).clamp(0.0, 1.0);

    Widget numBox({
      required String key,
      required double value,
      required ValueChanged<double> onEdit,
      double lo = 0.0,
      double hi = 999.0,
      String unit = '',
    }) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 54,
            height: 24,
            child: TextFormField(
              key: ValueKey<String>(key + '_' + b.toString()),
              initialValue: value.toStringAsFixed(2),
              style: const TextStyle(fontSize: 11, color: Color(0xFFE8E8E8)),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                border: OutlineInputBorder(),
              ),
              onFieldSubmitted: (String s) {
                final double? v = double.tryParse(s.trim());
                if (v != null && v.isFinite) {
                  setState(() => onEdit(v.clamp(lo, hi)));
                }
              },
            ),
          ),
          if (unit.isNotEmpty)
            Text(' ' + unit,
                style: const TextStyle(fontSize: 10, color: Color(0xFF8A8A8A))),
        ],
      );
    }

    Widget label(String s) => Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text(s,
              style: const TextStyle(fontSize: 11, color: Color(0xFF8A8A8A))),
        );

    Widget result(String s, {bool strong = false}) => Text(
          s,
          style: TextStyle(
            fontSize: 11,
            color: strong ? const Color(0xFF7EC8E3) : const Color(0xFFB0B0B0),
            fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
          ),
        );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      color: const Color(0xFF1E1F22),
      child: Wrap(
        spacing: 18,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Text(
            '笔刷参数 · ' + kBrushNames[b],
            style: const TextStyle(
                fontSize: 11,
                color: Color(0xFFEFEFEF),
                fontWeight: FontWeight.w600),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            label('名义宽'),
            numBox(
              key: 'namew',
              value: nameW,
              lo: 0.2,
              hi: 64.0,
              onEdit: (double v) {
                kBaseWidth[b] = v;
                _saveBrushParams();
              },
            ),
            const SizedBox(width: 4),
            result('→ ' + effW.toStringAsFixed(1) + 'px × 宽度 ' +
                _widthScale.toStringAsFixed(2)),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            label('宽度公式'),
            result(_widthFormulaText(b)),
            const SizedBox(width: 4),
            result('p=' + pTuned.toStringAsFixed(2) +
                ' → ' + coef.toStringAsFixed(3) +
                ' → ' + radius.toStringAsFixed(2) + 'px', strong: true),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            label('不透明度'),
            numBox(
              key: 'alpha',
              value: kBrushAlpha[b],
              lo: 0.0,
              hi: 1.0,
              onEdit: (double v) {
                kBrushAlpha[b] = v;
                _saveBrushParams();
              },
            ),
            const SizedBox(width: 4),
            result('× 滑块 ' + _alpha.toStringAsFixed(2) +
                ' → ' + alphaEff.toStringAsFixed(2), strong: true),
          ]),
          Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            label('收锋'),
            numBox(
              key: 'taper',
              value: _taperRatio,
              lo: 0.0,
              hi: 3.0,
              onEdit: (double v) {
                _taperRatio = v;
                kTaperRatio[b] = v;
                _saveBrushParams();
              },
            ),
            const SizedBox(width: 4),
            result('× 笔宽 ' + effW.toStringAsFixed(1) +
                ' → ' + taperPx.toStringAsFixed(1) + 'px', strong: true),
          ]),
        ],
      ),
    );
  }

  Widget _hudPanel() {
    final String styLine = 'stylet ' +
        (_styCount == 0
            ? '还没收到笔事件（用笔在画布上画一下）'
            : _styCount.toString() + ' 条  ' + _styNote);
    // WinTab 桥的状态与实时值。这一行是「8192 级到底生效没有」的唯一入口：
    // 原始值应该能出现 1000 以上（Ink 的 1024 级不可能超过 1023）。
    final String wtLine = () {
      // 三态要说清楚，之前只显示「[启用]/[未启用]」，用户根本不知道
      // 卡在哪一步（DLL？WTOpen？探测锁定？）。
      final String state;
      if (kInkInputApi != InkInputApi.winTab) {
        state = '[未启用]';
      } else if (_wtOk == null) {
        state = '[询问中]';
      } else if (!_wtOpen) {
        state = '[不可用]';
      } else if (!_wtLocked) {
        state = '[探测中 ' + _wtPackets.toString() + ' 包，画一笔]'
            ' 峰值 ' + _wtMaxSeen.toString();
      } else {
        state = '[已锁定]';
      }
      final String head = 'WinTab ' + state + '  ' + _wtStatus;
      if (_wtActive && _wtLocked) {
        return head +
            '  原始 ' +
            _wtPressureRaw.toString() +
            '/8191  方位 ' +
            _wtAzimuthDeg.toStringAsFixed(0) +
            '°  仰角 ' +
            _wtAltitudeDeg.toStringAsFixed(1) +
            '°  t ' +
            _wtTimeMs.toString() +
            'ms';
      }
      return head;
    }();
    final String tabLine = _tab == null
        ? 'penhid ' + _tabStatus
        : 'penhid ' +
            _tabCount.toString() +
            ' 包  x ' +
            _tab!.tiltX.toStringAsFixed(1) +
            '°  y ' +
            _tab!.tiltY.toStringAsFixed(1) +
            '°  方位 ' +
            _tab!.azimuthDeg.toStringAsFixed(0) +
            '°  altitude ' +
            _tab!.altitudeDeg.toStringAsFixed(1) +
            '°  旋转 ' +
            _tab!.rotationDeg.toStringAsFixed(0) +
            '°  压 ' +
            _tab!.pressure.toStringAsFixed(3) +
            (_tab!.tiltSupported ? '' : '  (驱动未给倾斜)') +
            '   ' +
            _tabStatus;
    // 这一笔实际生效的笔锋：ratio（1=圆）、长轴方位、以及法线方向的半宽系数。
    // 用户「看不见笔锋」时，这一行能直接区分「tilt 没进来」与「进来了但没生效」。
    final String nibLine = () {
      // 明确区分「正在写的这一笔」和「上一笔」：之前两者混在一起，
      // 抬笔后 HUD 显示的是旧笔迹的 ratio，和当前 tilt 对不上，看起来像 bug。
      final bool live = _cur != null;
      final PadStroke? st = _cur ??
          (_multi.isNotEmpty
              ? _multi.last
              : (_band.isNotEmpty ? _band.last : null));
      if (st == null) return '笔锋 —（还没落笔）';
      final String tag = live ? '当前笔' : '上一笔';
      if (!st.hasTilt) {
        return '笔锋 $tag 无 tilt（设备没上报，或开关在「模拟」）';
      }
      final int i = st.pts.length ~/ 2;
      final double ang = strokeAngleAt(st, i);
      final NibShape nib = nibOf(st, i, ang, _tiltGain);
      return '笔锋 $tag ratio ' +
          nib.ratio.toStringAsFixed(2) +
          '  长轴 ' +
          (nib.rotation * 180 / math.pi).toStringAsFixed(0) +
          '°  法向系数 ' +
          nibFactor(nib, ang).toStringAsFixed(2) +
          '  侧锋 ' +
          _tiltGain.toStringAsFixed(1);
    }();
    // 压力 → 宽度映射的实时显示：调「最小出墨 / 压感曲线」时能直接看到
    // 当前压力会画出多粗的线，不用画一笔再猜。
    final String pressMapLine = () {
      final double raw = _press;
      final double tuned = _tune.at(raw);
      final double wf = brushWidthFactor(
        _brush,
        tuned,
        0.0,
        inkFloor: widthTune.inkFloor[_brush.clamp(0, 6)],
      );
      final double r = _width * 0.5 * wf;
      // WinTab 已锁定时第一段显示**原始压感值 0..8191**（用户明确不要
      // 百分比）；Ink 或没锁定时显示归一化值。
      final String pressHead = _wtActive && _wtLocked
          ? '压感 ' + _wtPressureRaw.toString() + '/8191'
          : '压力 ' + raw.toStringAsFixed(3);
      return pressHead +
          ' → 曲线 ' +
          tuned.toStringAsFixed(3) +
          ' → 宽度 ' +
          (wf * 100).toStringAsFixed(0) +
          '% → 半径 ' +
          r.toStringAsFixed(1) +
          'px';
    }();
    final String tiltText = _tilt == null
        ? '未上报'
        : (_tilt! * 180 / math.pi).toStringAsFixed(1) + '°';
    final String oriText = _ori == null
        ? '未上报'
        : (_ori! * 180 / math.pi).toStringAsFixed(0) +
              '° ' +
              compassName(_ori!);
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xE6FFFFFF),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0x22000000)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_ori != null)
              Transform.rotate(
                angle: _ori!,
                child: const Icon(
                  Icons.arrow_upward,
                  size: 18,
                  color: Color(0xFF2F6DB5),
                ),
              ),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                   '压感 ' +
                       _press.toStringAsFixed(3) +
                       ' (raw ' +
                       _rawPress.toStringAsFixed(0) +
                       ')   tilt ' +
                      tiltText +
                      '   方位 ' +
                      oriText,
                  style: const TextStyle(
                    color: Color(0xFF3A4048),
                    fontSize: 12,
                  ),
                ),
                Text(
                  styLine,
                  style: const TextStyle(
                    color: Color(0xFF2F6DB5),
                    fontSize: 12,
                  ),
                ),
                Text(
                  tabLine,
                  style: const TextStyle(
                    color: Color(0xFF7A4BB5),
                    fontSize: 12,
                  ),
                ),
                Text(
                  wtLine,
                  style: const TextStyle(
                    color: Color(0xFF1F7A5C),
                    fontSize: 12,
                  ),
                ),
                Text(
                  nibLine,
                  style: const TextStyle(
                    color: Color(0xFF1F7A3D),
                    fontSize: 12,
                  ),
                ),
                Text(
                  pressMapLine,
                  style: const TextStyle(
                    color: Color(0xFFB8860B),
                    fontSize: 12,
                  ),
                ),
                Text(
                  '形状 ' +
                      (_shapeOn
                          ? '开  按住 ' +
                              _shapeHoldMs.toString() +
                              'ms  阈值 ' +
                              _shapeMinScore.toStringAsFixed(2) +
                              '  ' +
                              _shapeNote
                          : '关'),
                  style: const TextStyle(
                    color: Color(0xFFB5651D),
                    fontSize: 12,
                  ),
                ),
                Text(
                  'buttons 0x' +
                      _buttons.toRadixString(16) +
                      '   橡皮 ' +
                      (_eraser ? '按住' : '否') +
                      '   区 ' +
                      (_curBand ? 'band' : '轮廓') +
                          '   擦法 ' +
                          (_maskErase ? '遮罩' : '整笔') +
                          '   遮罩 ' +
                          _blotCount.toString() +
                          '   存档 ' +
                          (_persist ? '开' : '关') +
                          '   笔 ' +
                          kBrushNames[_brush.clamp(0, kBrushNames.length - 1)] +
                          (_brush == 2
                              ? ' ' +
                                  kPencilGrades[_pencilGrade.clamp(
                                      0, kPencilGrades.length - 1)] +
                                  ' ' +
                                  kPencilTextureNames[_pencilTexture.clamp(
                                      0, kPencilTextureNames.length - 1)]
                              : '') +
                          '  B平滑 ' +
                          _bandSmoothPx.toStringAsFixed(1) +
                          '   笔迹 ' +
                          (_multi.length + _band.length).toString() +
                          (_parked == null
                              ? ''
                              : '   寄存 ' +
                                  (_parked!.multi.length + _parked!.band.length)
                                      .toString()),
                  style: const TextStyle(
                    color: Color(0xFF6F7680),
                    fontSize: 12,
                  ),
                ),
                if (_saveNote.isNotEmpty)
                  Text(
                    _saveNote +
                      (_multi.length + _band.length >
                              kMaxStrokesPerPane * 9 ~/ 10
                          ? ' ⚠ 笔迹接近上限 ' +
                              (kMaxStrokesPerPane * 2).toString() +
                              '，建议清空'
                          : '') +
                      (_strokeCapHit ? ' ⚠ 已到笔数上限，新笔迹不再记录' : '') +
                      ' · ' +
                      _store.name,
                    style: const TextStyle(
                      color: Color(0xFF6F7680),
                      fontSize: 11,
                    ),
                  ),
                if (_feat.isNotEmpty)
                  Text(
                    'features ' + _feat,
                    style: const TextStyle(
                      color: Color(0xFF6F7680),
                      fontSize: 11,
                    ),
                  ),
                if (_action.isNotEmpty)
                  Text(
                    _action,
                    style: const TextStyle(
                      color: Color(0xFF6F7680),
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _canvasStack() {
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: CustomPaint(
            painter: InkPadPainter(
              multi: _multi,
              band: _band,
              cur: _cur,
              curBand: _curBand,
              tiltGain: _tiltGain,
              fibers: _fibers,
              fiberAngle: _fiberAngle,
               tune: _tune,
               alpha: _alpha,
               taperPx: _width * _taperRatio,
               compare: _compare,
              bandSmoothPx: _bandSmoothPx,
              pencilGrade: _pencilGrade,
              pencilTexture: _pencilTexture,
              grains: _grains.isEmpty ? null : _grains,
              grain: _grain,
    paper: _paper,
            ),
          ),
        ),
        if (_showNibCursor && _cursorAt != null)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _NibCursorPainter(
                  at: _cursorAt!,
                  press: _cursorPress,
                  tune: _tune,
                  width: _width,
                  brush: _brush,
                  tiltGain: _tiltGain,
                  inkFloor: widthTune.inkFloor[_brush.clamp(0, 6)],
                  skew: widthTune.nibSkew,
                  drag: widthTune.brushDrag,
                  tiltOn: _tiltOn,
                  manualTilt: _tiltManual,
                  manualAzim: _tiltManualAz,
                  angle: _cursorAngle,
                ),
              ),
            ),
          ),
        Positioned(left: 10, bottom: 10, child: _hudPanel()),
      ],
    );
  }

  Widget _styletSurface() {
    return StyletListener(
      behavior: HitTestBehavior.opaque,
      onEvent: _onStylet,
      onAction: (StylusActionEvent a) => setState(
        () => _action = '原生动作 ' + a.action.name + ' / ' + a.phase.name,
      ),
      child: _canvasStack(),
    );
  }

  /// 参数说明面板是否展开。
  ///
  /// 不用 showDialog：这个页面嵌在 lab 的三页签壳里，对话框关闭时
  /// 整进程会退出（原生层崩溃，Dart 异常捕获不到）。改成页面内嵌面板，
  /// 完全不碰 Navigator。
  /// 打开参数说明弹窗。
  ///
  /// 之前闪退的两个原因都已排除：
  /// 1. 工具栏 24 个 Tooltip 各自往 Overlay 塞 entry，和 Dialog 的 Overlay
  ///    entry 清理冲突 —— Tooltip 已全部移除；
  /// 2. Dialog 内用 Expanded + ListView，在无限高度约束下布局异常 ——
  ///    现在用固定 SizedBox 撑开高度，滚动交给 SingleChildScrollView。
  void _showHelp() {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => const ParamHelpDialog(),
    );
  }

  @override
  Widget build(BuildContext context) => _buildScaffold();

  Widget _buildScaffold() {
    return Scaffold(
      backgroundColor: const Color(0xFF17181A),
      body: Column(
        children: <Widget>[
          // 顶部控制区（工具栏 + 公式行 + 二级菜单）整体限高可滚动。
          //
          // 「点一下就闪退」根因链：二级菜单展开后自然高度把 Column
          // 撑爆（widget 测试实测溢出 192px）→ 画布 Expanded 被挤成
          // 0 高 → 0 尺寸喂给原生光栅化 → flutter_windows.dll+0x1e220
          // 崩溃（c0000005，和 11-03 那批同偏移）。限死控制区高度，
          // 画布永远至少拿到剩余空间，这条链就断了。
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  _toolbar(),
                  _brushFormulaPanel(),
                  _brushParamsPanel(),
                ],
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints cs) {
                _size = Size(cs.maxWidth, cs.maxHeight);
                return Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (PointerDownEvent e) =>
                      _fromPointer(e, down: true),
                  onPointerMove: (PointerMoveEvent e) => _fromPointer(e),
                  onPointerUp: (PointerUpEvent e) => _fromPointer(e, up: true),
                  onPointerCancel: (PointerCancelEvent e) =>
                      _fromPointer(e, up: true, cancel: true),
                  onPointerHover: (PointerHoverEvent e) =>
                      _fromPointer(e, hover: true),
                  child: kUseStylet ? _styletSurface() : _canvasStack(),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 压感曲线预设（起点 / 终点 / 曲率）。
class _CurvePreset {
  const _CurvePreset(this.name, this.lo, this.hi, this.gamma);

  final String name;
  final double lo;
  final double hi;
  final double gamma;
}

const List<_CurvePreset> kCurvePresets = <_CurvePreset>[
  _CurvePreset('线性', 0.0, 1.0, 1.0),
  _CurvePreset('轻压出墨', 0.18, 1.0, 1.35),
  _CurvePreset('软头笔', 0.0, 0.92, 0.70),
  _CurvePreset('钢笔', 0.05, 0.85, 1.60),
  _CurvePreset('短行程', 0.0, 0.70, 1.0),
];

/// 曲线缩略图：横轴 = 设备原始压力，纵轴 = 落墨权重。
/// 光标截面预览：把当前笔尖的实时形状画在光标位置。
///
/// 所有参数都从**当前滑块值**实时读，不缓存 —— 调任何滑块光标立刻变。
/// 形状算法和落纸用的 brushDabPath 完全一致，所见即所得。
class _NibCursorPainter extends CustomPainter {
  const _NibCursorPainter({
    required this.at,
    required this.press,
    required this.tune,
    required this.width,
    required this.brush,
    required this.tiltGain,
    required this.inkFloor,
    required this.skew,
    required this.drag,
    required this.tiltOn,
    required this.manualTilt,
    required this.manualAzim,
    required this.angle,
  });

  final Offset at;
  final double press;
  final PressureTune tune;
  final double width;
  final int brush;
  final double tiltGain;
  final double inkFloor;
  final double skew;
  final double drag;
  final bool tiltOn;
  final double manualTilt;
  final double manualAzim;

  /// 光标处的运动方向（弧度）。拖尾指向 -angle。
  final double angle;

  @override
  void paint(Canvas canvas, Size size) {
    // 所有数值必须有限：NaN < 0.3 是 false，下面那句 radius 判断挡不住 NaN。
    if (!at.dx.isFinite || !at.dy.isFinite) return;
    if (!press.isFinite || !width.isFinite || width <= 0) return;
    if (!angle.isFinite || !skew.isFinite || !drag.isFinite) return;
    final double tuned = tune.at(press.clamp(0.0, 1.0));
    if (!tuned.isFinite) return;
    final double radius =
        width * 0.5 * brushWidthFactor(brush, tuned, 0.0, inkFloor: inkFloor);
    if (!radius.isFinite || radius < 0.3) return;
    // tilt / 方位：和落纸用同一套来源。
    final double tiltRad = !tiltOn
        ? 0.0
        : (manualTilt >= 0.0 ? manualTilt * math.pi / 180.0 : 0.0);
    final double? azimRad = !tiltOn
        ? null
        : (manualTilt >= 0.0 ? manualAzim : null);
    final double decl = (tiltRad / (math.pi / 4) * tiltGain).clamp(0.0, 1.0);
    final double ratio = 1.0 - kNibRatioDrop * decl;
    final double rot = azimRad ?? 0.0;
    if (!rot.isFinite || !decl.isFinite || !ratio.isFinite) return;
    final double sk = azimRad != null && tiltRad > 0.0 ? skew * decl : 0.0;
    if (!sk.isFinite) return;
    // 和落纸完全同一套：真实运动方向 + 真实拖尾。
    final Path p = brushDabPath(
      center: at,
      radius: radius,
      angle: angle,
      tiltRatio: ratio,
      tiltRot: rot,
      skew: sk,
      drag: drag,
    );
    canvas.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFFE05A5A),
    );
    // 中心点
    canvas.drawCircle(at, 1.6, Paint()..color = const Color(0xFFE05A5A));

    // 旋转标记：在椭圆长轴方向画一个醒目的小圆点（离中心 radius 远）。
    // 调「倾斜方位」时看这个点转到哪，就知道长轴朝向。
    final double markR = radius * 1.15;
    final Offset mark = at + Offset(math.cos(rot) * markR, math.sin(rot) * markR);
    canvas.drawCircle(mark, 3.5, Paint()..color = const Color(0xFFFF3B30));
    // 从中心到标记点画一条细线，方向一目了然。
    canvas.drawLine(
      at,
      mark,
      Paint()
        ..strokeWidth = 1.0
        ..color = const Color(0xFFFF3B30),
    );

    // 运动方向标记：在 -angle 方向（来路）画一个小三角，指示拖尾朝向。
    final double backR = radius * 1.5;
    final Offset back =
        at + Offset(-math.cos(angle) * backR, -math.sin(angle) * backR);
    canvas.drawCircle(back, 2.5, Paint()..color = const Color(0xFF2E8B57));
  }

  @override
  bool shouldRepaint(_NibCursorPainter old) => true;
}

class _CurvePainter extends CustomPainter {
  _CurvePainter(this.tune);

  final PressureTune tune;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect box = Offset.zero & size;
    canvas.drawRect(box, Paint()..color = const Color(0xFF2C2F35));
    final Paint grid = Paint()
      ..color = const Color(0x33FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawLine(box.centerLeft, box.centerRight, grid);
    canvas.drawLine(box.topCenter, box.bottomCenter, grid);
    canvas.drawRect(box.deflate(0.5), grid);
    const int n = 24;
    final Path p = Path();
    for (int i = 0; i <= n; i++) {
      final double x = i / n;
      final double y = tune.at(x);
      final Offset pt = Offset(
        box.left + x * box.width,
        box.bottom - y * box.height,
      );
      if (i == 0) {
        p.moveTo(pt.dx, pt.dy);
      } else {
        p.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      p,
      Paint()
        ..color = const Color(0xFF7FB2FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(_CurvePainter old) => old.tune.label != tune.label;
}
