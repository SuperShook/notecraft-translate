// 阅读器底栏（页码 · 翻页 · 跳转 · 视图提示）。
//
// 纯展示：只读传入的值，动作全走回调。宿主那边只算「当前页 / 总页 / 提示」
// 三样，其余不碰 —— 这样底栏可以直接在 widget 测试里泵起来，不用开引擎。
library;

import 'package:flutter/material.dart';

import '../theme/reader_chrome.dart' show Chrome;

/// 外壳里反复出现的小图标按钮（34×34 圆角、Tooltip、可点亮）。
///
/// 提出来是为了**只有一个实现**：底栏、竖工具栏、笔记栏都长这个样子，
/// 各写一遍迟早会出现「这个按钮比邻座宽 1px」这种事。
class ReaderIconButton extends StatelessWidget {
  const ReaderIconButton({
    super.key,
    required this.chrome,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.size = 34,
    this.iconSize = 17,
  });

  final Chrome chrome;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? chrome.accent.withValues(alpha: 0.18) : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(icon,
              size: iconSize, color: active ? chrome.accent : chrome.ink),
        ),
      ),
    );
  }
}

/// 底部状态条：翻页、页码、跳转入口、当前视图档的提示。
///
/// **页码只在一处算** —— 底栏与右缘页码轴读同一份（宿主 `_pageNumbers()`），
/// 各算一次必然漂。所以这里收的是算好的两个 int?，不是算它们要的东西。
class ReaderBottomBar extends StatelessWidget {
  const ReaderBottomBar({
    super.key,
    required this.chrome,
    required this.currentPage,
    required this.totalPages,
    required this.hint,
    required this.onPrev,
    required this.onNext,
    required this.onJump,
  });

  final Chrome chrome;

  /// 1 起的当前页；null = 还不知道（启动中 / 没有文档）。
  final int? currentPage;

  /// 总页数；null = 同上。
  final int? totalPages;

  /// 当前激活格那个视图档的提示语（双书两格档可以不同）。
  final String hint;

  final VoidCallback onPrev;
  final VoidCallback onNext;

  /// 打开「跳转到页」对话框。PDF / EPUB 两条路各自弹框，本组件不关心哪一条。
  final VoidCallback onJump;

  @override
  Widget build(BuildContext context) {
    final int? cur = currentPage;
    final int? total = totalPages;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: chrome.panel,
        border: Border(top: BorderSide(color: chrome.line)),
      ),
      child: Row(
        children: <Widget>[
          ReaderIconButton(
            chrome: chrome,
            icon: Icons.chevron_left,
            tooltip: '上一页',
            onTap: onPrev,
          ),
          ReaderIconButton(
            chrome: chrome,
            icon: Icons.chevron_right,
            tooltip: '下一页',
            onTap: onNext,
          ),
          const SizedBox(width: 10),
          Text(
            cur != null && total != null ? '$cur / $total' : '—',
            style: TextStyle(
                color: chrome.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 14),
          GestureDetector(
            onTap: onJump,
            child: Text('跳转到页…',
                style: TextStyle(color: chrome.accent, fontSize: 12)),
          ),
          const Spacer(),
          Text(hint,
              style: TextStyle(color: chrome.muted, fontSize: 11.5)),
        ],
      ),
    );
  }
}