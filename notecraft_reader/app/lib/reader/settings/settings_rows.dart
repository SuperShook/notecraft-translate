// 设置面板里的两种行：毫秒步进器、百分比滑轨。
//
// 为什么单独成文件：这两个都是**纯展示 + 回调**，只读色板、不碰状态。
// 留在宿主里时它们只能靠实机点开设置面板看；提出来之后能直接断言
// 「到下限时减号禁用」「0 显示成『关闭』而不是 0 ms」这类判据。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/reader_chrome.dart' show Chrome;

/// 毫秒步进器的一行：标签 + 当前值 + 减/加两个按钮 + 说明。
///
/// [zeroOff] 为真时 0 表示「关闭」而不是 0 毫秒 —— 用户裁定 2026-11-05：
/// 滑轨再往下不该突然变成关闭，所以「关闭」是独立的一档，不是 0 的副作用。
class DwellStepRow extends StatelessWidget {
  const DwellStepRow({
    super.key,
    required this.chrome,
    required this.label,
    required this.hint,
    required this.value,
    required this.minMs,
    required this.maxMs,
    required this.zeroOff,
    required this.onChange,
    this.step = 50,
  });

  final Chrome chrome;
  final String label;
  final String hint;
  final int value;
  final int minMs;
  final int maxMs;
  final bool zeroOff;
  final void Function(int) onChange;
  final int step;

  /// 减一档之后的值。到下限就停在原地（按钮随之禁用）。
  int get _dec {
    if (value <= (zeroOff ? 0 : minMs)) return value;
    return value - step < minMs ? (zeroOff ? 0 : minMs) : value - step;
  }

  /// 加一档之后的值。从「关闭」往上加时直接跳到下限，不停在 0 与下限之间。
  int get _inc {
    if (value >= maxMs) return value;
    return zeroOff && value < minMs ? minMs : math.min(maxMs, value + step);
  }

  @override
  Widget build(BuildContext context) {
    final bool off = zeroOff && value == 0;
    final String shown = off ? '关闭' : '$value ms';
    final TextStyle labelStyle = TextStyle(fontSize: 12, color: chrome.ink);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text(label, style: labelStyle)),
              SizedBox(
                  width: 64,
                  child: Text(shown,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: chrome.accent))),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.remove_circle_outline, size: 17),
                color: _dec == value ? chrome.muted : chrome.ink,
                onPressed: _dec == value ? null : () => onChange(_dec),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.add_circle_outline, size: 17),
                color: _inc == value ? chrome.muted : chrome.ink,
                onPressed: _inc == value ? null : () => onChange(_inc),
              ),
            ],
          ),
          Text(hint, style: TextStyle(fontSize: 10.5, color: chrome.muted)),
        ],
      ),
    );
  }
}

/// 百分比滑轨的一行：标签 + 当前百分比 + 滑轨 + 说明。
///
/// 上限 0.6（60%）：再暗就看不清底下的原文了，那正是这个开关要避免的事。
class PercentSliderRow extends StatelessWidget {
  const PercentSliderRow({
    super.key,
    required this.chrome,
    required this.value,
    required this.onChange,
    this.label = '背景变暗',
    this.help = '弹窗背后压一层黑，图本身不变暗（0 = 全透，可看清底下原文）',
    this.max = 0.6,
    this.divisions = 12,
  });

  final Chrome chrome;
  final double value;
  final void Function(double) onChange;
  final String label;
  final String help;
  final double max;
  final int divisions;

  @override
  Widget build(BuildContext context) {
    final int pct = (value * 100).round();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                  child: Text(label,
                      style: TextStyle(fontSize: 12, color: chrome.ink))),
              Text(pct == 0 ? '不压暗' : '$pct%',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: pct == 0 ? chrome.muted : chrome.accent)),
            ],
          ),
          Slider(
            value: value,
            min: 0,
            max: max,
            divisions: divisions,
            activeColor: chrome.accent,
            label: '$pct%',
            onChanged: onChange,
          ),
          Text(help, style: TextStyle(fontSize: 10.5, color: chrome.muted)),
        ],
      ),
    );
  }
}