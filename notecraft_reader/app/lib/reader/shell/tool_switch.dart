// 工具条最底端的那一排小开关（触摸分离 / 批注框显示…）。
//
// 提出来是因为这两个开关**结构完全一样**：分隔线 + 36×36 图标方块 + Tooltip，
// 开关状态只靠图标变橙表达（用户裁定：不带底色块、不换图标 —— 换图标会让人
// 以为这是两个不同的按钮）。各写一遍迟早有一个多出一个像素的间距。
library;

import 'package:flutter/material.dart';

import '../theme/reader_chrome.dart' show Chrome;

/// 工具条底部的单个开关。
///
/// [active] 为真时图标用强调色，否则用次要色 —— **只有颜色变化**，
/// 尺寸、位置、图标本身都不变（这是用户 2026-11-14 的明确裁定）。
class ReaderToolSwitch extends StatelessWidget {
  const ReaderToolSwitch({
    super.key,
    required this.chrome,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onTap,
  });

  final Chrome chrome;
  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 分隔线（同 ToolStrip 内 _StripDivider 规格：22 宽、1 高、主题线色）。
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Container(width: 22, height: 1, color: chrome.line),
          ),
          Tooltip(
            message: tooltip,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(6),
              hoverColor: chrome.accent.withValues(alpha: 0.18),
              // 36×36 只是点击区尺寸，不是视觉方块 —— 所以用 SizedBox 而不是
              // 带 decoration 的 Container。
              child: SizedBox(
                width: 36,
                height: 36,
                child: Icon(
                  icon,
                  size: 18,
                  color: active ? chrome.accent : chrome.muted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}