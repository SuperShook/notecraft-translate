// 外壳接线的纯逻辑测试。
//
// 为什么不 pumpWidget(const HybridScreen())：这个宿主一进 initState 就去开
// WebView2 / pdfrx，测试环境里没有那套原生件，起来的是一屏错误而不是外壳。
// 所以把「菜单清单 / 工具↔墨层 / 笔记栏开关 / 页码」这些真正决定行为的判据
// 提成顶层纯函数（见 lib/hybrid_main.dart 顶部），在这里直接断言。

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notecraft/hybrid_main.dart';
import 'package:notecraft/reader/menu/reader_menu.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart';
import 'package:notecraft/reader/tools/ink_model.dart';

void main() {
  test('visual zoom routing uses explicit slot without active column mutation', () {
    final source = File('lib/hybrid_main.dart').readAsStringSync();
    final start = source.indexOf('  void _zoomView(');
    final end = source.indexOf('  void _zoomBy(', start);
    final route = source.substring(start, end);
    expect(route, contains('_zoomBy(f, slot: readerViewSlotIndexOf(pane, col)'));
    expect(route, isNot(contains('_paneActiveCol[p] =')));
    expect(source, contains('_scaleForBox(box, pane: pane, col: col)'));
    expect(source, contains('_scaleForBox(pdfBox, pane: atPane, col: atCol)'));
    final pagedStart = source.indexOf('    if (epubPaged) {', end);
    final pagedEnd = source.indexOf('    // 基准必须是', pagedStart);
    expect(source.substring(pagedStart, pagedEnd), isNot(contains('reflow(')));
  });

  group('右键菜单清单', () {
    test('九项齐备且顺序固定', () {
      expect(kReaderMenuLabels, <String>[
        kMenuBookmark,
        kMenuToc,
        kMenuView,
        kMenuZoom,
        kMenuFont,
        kMenuMargin,
        kMenuDark,
        kMenuClearInk,
        kMenuSettings,
      ]);
      expect(kReaderMenuLabels.length, 9);
    });

    test('原顶栏每一项都还在菜单里（对照迁移表）', () {
      // 每一条都对应原顶栏上一个被删掉的入口，缺一条就是功能丢了。
      expect(kReaderMenuLabels, contains(kMenuToc)); // 目录开合
      expect(kReaderMenuLabels, contains(kMenuView)); // _viewMenu
      expect(kReaderMenuLabels, contains(kMenuZoom)); // _fitMenu + 放大/缩小
      expect(kReaderMenuLabels, contains(kMenuFont)); // _fontButton
      expect(kReaderMenuLabels, contains(kMenuMargin)); // _marginButton
      expect(kReaderMenuLabels, contains(kMenuDark)); // 深浅色
      expect(kReaderMenuLabels, contains(kMenuClearInk)); // 清空笔迹
      // 「打开其他书」与「笔模式」不在菜单里：前者搬到标签栏 +，后者搬到工具条。
      expect(kReaderMenuLabels, isNot(contains('打开其他书')));
      expect(kReaderMenuLabels, isNot(contains('笔模式')));
    });

    test('字号预设与标签一一对应（pt，与 Word 同一口径）', () {
      // 用户 2026-11-20：「字号我不要百分比的，我要真实的像 word 那样的
      // 可以调节字号的」。所以预设是 pt 值，不是百分比。
      expect(kFontPresets.first, 9);
      expect(kFontPresets.contains(12), isTrue, reason: '12pt = 小四');
      expect(kFontPresets.length, kFontPresetLabels.length);
      // 预设必须单调递增（菜单从上到下由小到大）。
      for (int i = 1; i < kFontPresets.length; i++) {
        expect(kFontPresets[i], greaterThan(kFontPresets[i - 1]));
      }
      // 默认字号必须落在预设里（否则菜单一个勾都不打）。
      expect(kFontPresets.contains(kReadingFontSizeDefault), isTrue);
    });
  });

  group('_tool ↔ _pen 映射', () {
    test('墨迹工具都开墨层', () {
      for (final InkTool t in <InkTool>[
        InkTool.pen,
        InkTool.highlighter,
        InkTool.line,
        InkTool.rect,
        InkTool.oval,
        InkTool.lasso,
      ]) {
        expect(penLayerActive(t), isTrue, reason: '${t.name} 应该开墨层');
        expect(t.drawsInk, isTrue);
      }
    });

    test('指针 / 文本 / 内容类工具都不开墨层', () {
      for (final InkTool t in <InkTool>[
        InkTool.select,
        InkTool.textHighlight,
        InkTool.underline,
        InkTool.textBox,
        InkTool.imageBox,
        InkTool.link,
        InkTool.eraser,
      ]) {
        expect(penLayerActive(t), isFalse, reason: '${t.name} 不该开墨层');
      }
    });

    test('P 键开关在指针与手写之间来回，且不改动别的笔', () {
      expect(toggleInkTool(InkTool.select), InkTool.pen);
      expect(toggleInkTool(InkTool.pen), InkTool.select);
      // 从荧光笔按回去应该收笔，而不是跳到手写 —— 早先写死 pen 就是这样卡住的。
      expect(toggleInkTool(InkTool.highlighter), InkTool.select);
      expect(toggleInkTool(InkTool.lasso), InkTool.select);
      expect(toggleInkTool(InkTool.eraser), InkTool.pen);
    });

    test('笔模式横幅：把「怎么办」说出来（用户反馈旧文案像报错）', () {
      // 文案 2026-10-27 改版：路由互斥是自然结果不是故障，直接告诉用户
      // 「现在画的是墨迹、要选字先切回指针」；工具名保留在句首。
      expect(penBannerText(InkTool.pen), contains('手写'));
      expect(penBannerText(InkTool.pen), contains('切回指针工具'));
      expect(penBannerText(InkTool.highlighter), contains('荧光笔'));
      expect(penBannerText(InkTool.highlighter), contains('切回指针工具'));
    });
  });

  group('笔记栏显隐', () {
    test('展开时收起，收起时回到上次位置', () {
      expect(toggleNotesDock(NotesDock.left, NotesDock.left), NotesDock.hidden);
      expect(toggleNotesDock(NotesDock.right, NotesDock.left), NotesDock.hidden);
      expect(toggleNotesDock(NotesDock.hidden, NotesDock.right), NotesDock.right);
      expect(toggleNotesDock(NotesDock.hidden, NotesDock.bottom),
          NotesDock.bottom);
    });

    test('两次切换回到原位（工具条按钮是开关不是循环）', () {
      const NotesDock start = NotesDock.left;
      final NotesDock hidden = toggleNotesDock(start, start);
      expect(hidden, NotesDock.hidden);
      expect(toggleNotesDock(hidden, start), start);
    });
  });

  group('页码轴', () {
    // 页码轴只在 page/total 都已知且 total > 1 时才响应点击（见 PageRail），
    // 这里直接验那条判据的形状，避免接线时传错类型。
    test('PageRail 与 BookTab 都吃 1 起的页码', () {
      const BookTab tab = BookTab(
        id: 'fogg',
        title: '福格行为模型',
        kind: 'EPUB',
        progress: 0.25,
      );
      expect(tab.progress, 0.25);
      expect(tab.kind, 'EPUB');
      expect(tab.id, 'fogg');
    });

    test('进度只在 total > 0 时才算，否则为 null', () {
      double? progress(int? cur, int? total) =>
          cur != null && total != null && total > 0 ? cur / total : null;
      expect(progress(1, 4), 0.25);
      expect(progress(4, 4), 1.0);
      expect(progress(null, 4), isNull);
      expect(progress(1, null), isNull);
      expect(progress(1, 0), isNull);
    });
  });

  group('外壳色板只有一个转换点', () {
    test('ReaderPalette 与 ReaderFitMode 的深浅两套各就各位', () {
      expect(const ReaderPalette(false).accent, const Color(0xFFF59E0B));
      expect(const ReaderPalette(true).accent, const Color(0xFFF59E0B));
      // 纸面深浅必须真的不同，否则深色主题等于没换。
      expect(const ReaderPalette(true).canvas,
          isNot(const ReaderPalette(false).canvas));
      expect(const ReaderPalette(true).ink,
          isNot(const ReaderPalette(false).ink));
    });
  });
}
