import 'package:flutter/material.dart';

/// 一个参数的说明：短提示（tooltip）+ 长说明（F1 帮助面板）。
class ParamHelp {
  const ParamHelp({
    required this.group,
    required this.brief,
    required this.detail,
  });

  /// 分组：笔刷 / 压感 / 倾斜 / 纸面 / 识别 / 存档。
  final String group;

  /// 鼠标悬停时的一行提示。
  final String brief;

  /// F1 帮助面板里的完整说明（可多行）。
  final String detail;
}

/// 所有可调参数的说明。键就是界面上显示的名字（动态后缀会被剥掉）。
const Map<String, ParamHelp> kParamHelp = <String, ParamHelp>{
  // ---- 笔刷 ----
  '宽度': ParamHelp(
    group: '笔刷',
    brief: '笔迹的基础粗细（px）',
    detail: '笔迹的基础粗细，单位是逻辑像素。\n'
        '实际落墨宽度 = 宽度 × 压感系数 × 笔锋系数 × 收锋系数。\n'
        '压感为 0 时不会完全消失，最小保留 25%。',
  ),
  '锥度': ParamHelp(
    group: '笔刷',
    brief: '两端收锋的长度（px）',
    detail: '起笔和收笔时笔尖逐渐变细的长度。\n'
        '0 = 不收锋，笔迹两端是方的；\n'
        '越大两端越尖。短笔会自动缩短收锋，不会超过整笔长度的 30%。',
  ),
  '防抖': ParamHelp(
    group: '笔刷',
    brief: '平滑手抖的强度（0–10）',
    detail: 'Krita「重量（加权）」稳定器的移植：对最近若干采样点按高斯权重求平均。\n'
        '0 = 完全跟手，手抖会原样画出来；\n'
        '10 ≈ 30px 平滑半径 ≈ Krita 默认值。\n'
        '代价是笔尖会略微滞后于实际位置。',
  ),
  '不透明度': ParamHelp(
    group: '笔刷',
    brief: '整笔的透明度（0–1）',
    detail: '这一笔落墨的整体不透明度。\n'
        '1.0 = 完全不透明；0.5 = 半透明，能看到下面的纸纹和其他笔迹。\n'
        '荧光笔固定 0.45，不受这个滑块影响。',
  ),
  '侧锋': ParamHelp(
    group: '倾斜',
    brief: '倾斜对笔锋的影响强度（0–3）',
    detail: '倾斜角换算成笔尖压扁程度的增益。\n'
        '0 = 完全忽略倾斜，笔尖永远是圆的；\n'
        '1.2 = 默认值，倾斜 45° 时笔尖压到 27%；\n'
        '越大倾斜一点点就明显变扁。\n'
        '公式：decl = clamp(倾斜角 / 45° × 侧锋, 0, 1)，ratio = 1 − 0.734 × decl。',
  ),
  'B 平滑': ParamHelp(
    group: '笔刷',
    brief: '下半区（band）的宽度平滑半径（px）',
    detail: '只作用于下半区 band 渲染。沿弧长对半宽做高斯平滑，\n'
        '消除相邻段宽度突变造成的「笔迹边缘在抖」。\n'
        '0 = 不平滑（上半区轮廓一直是不平滑的）。',
  ),
  '软头曲率': ParamHelp(
    group: '笔刷',
    brief: '软头笔的压感响应曲线（0.3–3）',
    detail: '软头笔的宽度随压力变化的曲线指数。\n'
        '< 1 = 轻按就很快变粗（灵敏）；\n'
        '1 = 线性；\n'
        '> 1 = 要重按才变粗（迟钝）。',
  ),
  '铅笔细': ParamHelp(
    group: '笔刷',
    brief: '铅笔最细处的宽度比例（0–1）',
    detail: '铅笔在轻按时的最小宽度，相对「宽度」滑块的比例。\n'
        '0.35 = 轻按只有 35% 宽。\n'
        '铅笔的浓淡也跟压力走：轻按是浅灰，重按是深黑。',
  ),
  '铅笔粗': ParamHelp(
    group: '笔刷',
    brief: '铅笔最粗处的宽度比例（0–1）',
    detail: '铅笔在重按时的最大宽度，相对「宽度」滑块的比例。\n'
        '1.0 = 重按达到完整宽度。',
  ),
  '铅笔淡': ParamHelp(
    group: '笔刷',
    brief: '铅笔最淡处的明度（0–1）',
    detail: '铅笔轻按时最淡的灰度。\n'
        '0.28 = 很淡的灰；1.0 = 和重按一样黑（没有浓淡变化）。',
  ),
  '铅笔浓曲': ParamHelp(
    group: '笔刷',
    brief: '铅笔浓淡随压力变化的曲线（0.3–3）',
    detail: '铅笔从淡到浓的过渡曲线指数。\n'
        '< 1 = 轻轻一按就变浓；> 1 = 要重按才变浓。',
  ),
  '钢笔压感': ParamHelp(
    group: '笔刷',
    brief: '钢笔宽度随压力变化的强度（0–1）',
    detail: '钢笔的宽度对压力的敏感度。\n'
        '0 = 宽度恒定（像针管笔）；\n'
        '0.45 = 默认，重按明显变粗。',
  ),
  '钢笔薄边': ParamHelp(
    group: '笔刷',
    brief: '钢笔方头笔尖的薄边比例（0–1）',
    detail: '钢笔是方头（nib），不是圆头。这个值控制方头短边相对长边的比例。\n'
        '0.18 = 很扁的方头，转向时粗细变化明显；\n'
        '1.0 = 正方形，转向时粗细不变。',
  ),
  '钢笔角度': ParamHelp(
    group: '笔刷',
    brief: '钢笔方头的固定朝向（弧度）',
    detail: '钢笔方头笔尖在屏幕上的固定朝向。\n'
        '0.79 rad ≈ 45°，这是最常见的握笔角度。\n'
        '笔画方向与方头长边平行时最细，垂直时最粗。',
  ),
  '毛笔底宽': ParamHelp(
    group: '笔刷',
    brief: '毛笔的基础宽度比例（0–1）',
    detail: '毛笔在墨量充足时的基础宽度，相对「宽度」滑块的比例。\n'
        '毛笔还会按墨量逐渐变细、变淡（飞白效果）。',
  ),
  '毛笔斜率': ParamHelp(
    group: '笔刷',
    brief: '毛笔宽度随墨量衰减的斜率（0–3）',
    detail: '毛笔墨量减少时宽度收缩的速率。\n'
        '越大，墨快用完时笔迹越细。\n'
        '墨量按累计弧长扣减，压力大出墨多也耗得快。',
  ),
  '颗粒': ParamHelp(
    group: '纸面',
    brief: '铅笔的颗粒纹理类型',
    detail: '铅笔笔迹的颗粒噪点样式。\n'
        '噪点种子是弧长格号（不是屏幕坐标），所以同一笔重绘结果一致，\n'
        '快画和慢画得到同样的颗粒密度。',
  ),
  '铅笔': ParamHelp(
    group: '笔刷',
    brief: '铅笔硬度（9H 到 6B）',
    detail: '铅笔硬度等级。\n'
        'H 侧（9H…H）越硬越淡越细；\n'
        'B 侧（B…6B）越软越浓越粗。\n'
        'HB 是中间值。',
  ),

  // ---- 倾斜 ----
  '倾斜·手动': ParamHelp(
    group: '倾斜',
    brief: '手动指定倾斜角，覆盖硬件值',
    detail: '拉到「关」= 用硬件上报的倾斜值。\n'
        '拉到 0–75° = 强制用这个倾斜角，完全忽略硬件。\n\n'
        '用途：\n'
        '· 笔不报 tilt 时也能看到笔锋效果；\n'
        '· 直观对比不同倾斜角下的粗细变化。\n\n'
        '实测（宽度 24，软头笔，波浪线）：\n'
        '  倾斜 0°  → 粗细不变\n'
        '  倾斜 45° → 粗细变化 2.8 倍',
  ),
  '倾斜方位': ParamHelp(
    group: '倾斜',
    brief: '笔杆往哪边倒（0–360°）',
    detail: '笔杆倒向的方位角，决定椭圆笔尖的长轴朝向。\n\n'
        '0° = 笔杆朝笔画方向倒（长轴顺着笔画）→ 笔画转向时粗细变化最大；\n'
        '90° = 笔杆横着倒（长轴垂直于笔画）→ 粗细变化最小。\n\n'
        '实测（倾斜 45°，波浪线，软头笔）：\n'
        '  方位 0°  → 深色 39→109px（2.8 倍）\n'
        '  方位 30° → 深色 19→115px（6 倍，但极值很细）\n'
        '  方位 90° → 深色 35→51px（1.5 倍，几乎看不出）\n\n'
        '默认 0°，因为这是最常见的握笔姿势。',
  ),
  '倾斜·硬件': ParamHelp(
    group: '倾斜',
    brief: '倾斜数据来源：硬件 / 模拟',
    detail: '开 = 吃硬件上报的 tilt（侧锋跟笔杆倒向走）。\n'
        '关 = 忽略硬件值，退回 sin(2θ) 模拟侧锋，给读不到 tilt 的设备用。\n\n'
        '注意：很多笔的驱动不报 PEN_MASK_TILT_X/Y，\n'
        '这时硬件值恒为 0，看起来就像「倾斜没生效」。\n'
        'HUD 里 tilt 显示「未上报」就是这个情况。',
  ),

  // ---- 压感 ----
  '压感起点': ParamHelp(
    group: '压感',
    brief: '压力映射的下限（0–0.6）',
    detail: '把原始压力重新映射到 0–1 时的起点。\n'
        '原始压力低于这个值一律当 0（避免悬停时的微小压力画出痕迹）。\n'
        '笔很敏感、轻轻一碰就出粗线时，把这个调高。',
  ),
  '压感终点': ParamHelp(
    group: '压感',
    brief: '压力映射的上限（0.4–1.0）',
    detail: '把原始压力重新映射到 0–1 时的终点。\n'
        '原始压力高于这个值一律当 1（满压）。\n'
        '要很用力才画得粗时，把这个调低。',
  ),
  '压感曲率': ParamHelp(
    group: '压感',
    brief: '压力响应的曲线指数（0.3–2.5）',
    detail: '压力映射的伽马曲线。\n'
        '< 1 = 轻按就很快变粗（灵敏）；\n'
        '1 = 线性；\n'
        '> 1 = 要重按才变粗（迟钝）。\n\n'
        '工具栏那几个预设（线性 / 轻压出墨 / 软头笔 / 钢笔 / 短行程）\n'
        '就是三组常用参数的组合。',
  ),

  // ---- 纸面 ----
  '纸纹': ParamHelp(
    group: '纸面',
    brief: '纸纹强度（0–1）',
    detail: '纸纹贴图对落墨的影响强度。\n'
        '0 = 纯色纸，没有纹理；\n'
        '1 = 纸纹完全显现。\n'
        '纸纹是整幅一次性乘上去的，不会让笔迹边缘变毛。',
  ),

  // ---- 识别 ----
  '识别阈值': ParamHelp(
    group: '识别',
    brief: '形状识别的最低分数（0–1）',
    detail: '形状识别（矩形 / 三角形 / 圆 / 直线）的最低匹配分数。\n'
        '0.80 = 默认，比较严格；\n'
        '调低会更容易识别成形状，但也更容易误判。\n\n'
        '识别用的是 one_dollar_unistroke_recognizer（\$1 算法）。',
  ),
  '按住 ms': ParamHelp(
    group: '识别',
    brief: '停笔多久触发形状识别（ms）',
    detail: '笔尖停住不动超过这个时间，就把当前这一笔换成规整图形。\n'
        '500ms = 默认。\n'
        '移动超过 3px 会重新计时。\n\n'
        '形状一旦落定就锁定到抬笔，之后笔尖再动也不会改变形状。',
  ),
};

/// 按界面名字查说明。动态后缀（如「倾斜·手动 45°」）会被剥掉。
ParamHelp? helpFor(String label) {
  if (kParamHelp.containsKey(label)) return kParamHelp[label];
  // 从长到短试前缀，处理「倾斜·手动 45°」这类带动态后缀的名字。
  final List<String> keys = kParamHelp.keys.toList()
    ..sort((String a, String b) => b.length.compareTo(a.length));
  for (final String k in keys) {
    if (label.startsWith(k)) return kParamHelp[k];
  }
  return null;
}

/// 参数说明弹窗。
///
/// 之前用 Dialog + ConstrainedBox + Expanded + ListView 会闪退，原因是
/// Dialog 给子树的约束在高度上是无限的，Expanded 在无限约束里布局异常；
/// 加上当时工具栏还有 24 个 Tooltip 各自往 Overlay 里塞 entry，关闭
/// 对话框时 Overlay 清理冲突，整进程退出。
/// 现在：Tooltip 已全部移除，对话框内不用 Expanded / ListView，
/// 高度用固定 SizedBox 撑开，滚动交给 SingleChildScrollView。
class ParamHelpDialog extends StatefulWidget {
  const ParamHelpDialog({super.key});

  @override
  State<ParamHelpDialog> createState() => _ParamHelpDialogState();
}

class _ParamHelpDialogState extends State<ParamHelpDialog> {
  static const List<String> _order = <String>['笔刷', '倾斜', '压感', '纸面', '识别'];

  String _group = '笔刷';

  @override
  Widget build(BuildContext context) {
    final Map<String, List<MapEntry<String, ParamHelp>>> groups =
        <String, List<MapEntry<String, ParamHelp>>>{};
    for (final MapEntry<String, ParamHelp> e in kParamHelp.entries) {
      groups.putIfAbsent(e.value.group, () => <MapEntry<String, ParamHelp>>[])
          .add(e);
    }
    final List<String> keys = <String>[
      ..._order.where(groups.containsKey),
      ...groups.keys.where((String g) => !_order.contains(g)),
    ];
    final List<MapEntry<String, ParamHelp>> items =
        groups[_group] ?? <MapEntry<String, ParamHelp>>[];
    return Dialog(
      backgroundColor: const Color(0xFF23272E),
      insetPadding: const EdgeInsets.all(48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: SizedBox(
        width: 880,
        height: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // 标题栏
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 10, 12),
              child: Row(
                children: <Widget>[
                  const Text('参数说明',
                      style: TextStyle(
                          color: Color(0xFFE6E8EB),
                          fontSize: 17,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  const Text('左侧选分组 · Esc 或点右上角关闭',
                      style: TextStyle(
                          color: Color(0xFF8A9099), fontSize: 12)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    color: const Color(0xFFB9BDC4),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFF3A4048)),
            // 主体：左导航 + 右内容
            SizedBox(
              height: 480,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    width: 104,
                    color: const Color(0xFF1B1E23),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (final String g in keys)
                          InkWell(
                            onTap: () => setState(() => _group = g),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 11),
                              color: g == _group
                                  ? const Color(0xFF2B3A4D)
                                  : const Color(0x00000000),
                              child: Text(
                                g,
                                style: TextStyle(
                                  color: g == _group
                                      ? const Color(0xFF8FB8E8)
                                      : const Color(0xFF8A9099),
                                  fontSize: 13,
                                  fontWeight: g == _group
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          for (final MapEntry<String, ParamHelp> e in items)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: <Widget>[
                                      Text(e.key,
                                          style: const TextStyle(
                                              color: Color(0xFFE6E8EB),
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600)),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(e.value.brief,
                                            style: const TextStyle(
                                                color: Color(0xFF8A9099),
                                                fontSize: 12)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Text(e.value.detail,
                                      style: const TextStyle(
                                          color: Color(0xFFB9BDC4),
                                          fontSize: 12,
                                          height: 1.55)),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
