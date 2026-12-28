// 目录 / 书签面板的外壳与行。
//
// 三种目录（分页 EPUB / 连续流 EPUB / PDF 书签）**共用这一套壳与行**：
// 它们只在「数据从哪来」和「点了跳到哪」两点上不同，长相必须一致。
// 所以壳和行提到这里，宿主只负责喂数据、接跳转回调。
library;

import 'package:flutter/material.dart';

import '../theme/reader_chrome.dart' show Chrome;

/// 目录面板的宽度。定宽而不是按内容撑：目录长短差别很大，
/// 宽度跟着变会让舞台在开关目录时横向跳一下。
const double kTocPanelWidth = 272;

/// 目录面板外壳：标题 + 可选「导入到笔记」+ 关闭 + 内容区。
///
/// [onClose] 走回调而不是直接改宿主状态 —— 面板不该知道宿主怎么存这个开关。
class TocPanelShell extends StatelessWidget {
  const TocPanelShell({
    super.key,
    required this.chrome,
    required this.header,
    required this.child,
    required this.onClose,
    this.onImport,
  });

  final Chrome chrome;

  /// 标题行文字（「目录 · 12 条」/「书签」…）。
  final String header;

  final Widget child;

  /// 关闭面板。
  final VoidCallback onClose;

  /// 「导入到笔记」。null = 目录为空，不显示这个按钮。
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: kTocPanelWidth,
      decoration: BoxDecoration(
        color: chrome.panel2,
        border: Border(right: BorderSide(color: chrome.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(header,
                      style: TextStyle(
                          fontSize: 12,
                          color: chrome.muted,
                          fontWeight: FontWeight.w600)),
                ),
                if (onImport != null)
                  Tooltip(
                    message: '导入到笔记',
                    child: InkWell(
                      onTap: onImport,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(Icons.playlist_add,
                            size: 16, color: chrome.muted),
                      ),
                    ),
                  ),
                if (onImport != null) const SizedBox(width: 8),
                InkWell(
                  onTap: onClose,
                  child: Icon(Icons.close, size: 15, color: chrome.muted),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: chrome.line),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// 目录里的一行：按 [level] 缩进，当前项用强调色加粗。
///
/// 缩进是 `14 + level * 13`：13 是「一眼能看出层级、又不至于把长标题挤没」的
/// 折中值，与 BookxNote 的目录缩进同量级。
class TocRow extends StatelessWidget {
  const TocRow({
    super.key,
    required this.chrome,
    required this.label,
    required this.level,
    required this.current,
    required this.onTap,
  });

  final Chrome chrome;
  final String label;
  final int level;

  /// 是不是「当前读到的那一条」。
  final bool current;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.fromLTRB(14 + level * 13.0, 7, 12, 7),
        color: current ? chrome.accent.withValues(alpha: 0.16) : null,
        child: Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.35,
            color: current ? chrome.accent : chrome.ink,
            fontWeight: current ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}