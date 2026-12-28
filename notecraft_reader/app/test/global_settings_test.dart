// 全局设置：坏值不采信、旧存档迁移、往返一致。
//
// 这些判据以前只能靠实机试（改坏存档再启动）。现在可以直接喂 JSON。

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/notes/annotation_layout.dart';
import 'package:notecraft/reader/settings/global_settings.dart';
import 'package:notecraft/reader/shell/shell_chrome.dart' show RailLabelMode;

void main() {
  test('空 JSON 全部退回默认，不抛', () {
    final GlobalSettings s = GlobalSettings.fromJson(<String, Object?>{});
    const GlobalSettings d = GlobalSettings();
    expect(s.lowRender, d.lowRender);
    expect(s.nestDwellMs, d.nestDwellMs);
    expect(s.captureDwellMs, d.captureDwellMs);
    expect(s.captureHoldOn, d.captureHoldOn);
    expect(s.pdfPaperDark.toARGB32(), d.pdfPaperDark.toARGB32());
    expect(s.notePopupFontSize, d.notePopupFontSize);
  });

  test('往返一致', () {
    const GlobalSettings a = GlobalSettings(
      lowRender: true,
      railLabelMode: RailLabelMode.always,
      annoSide: AnnotationSideMode.left,
      nestDwellMs: 900,
      captureDwellMs: 1200,
      captureHoldOn: false,
      imgViewerDim: 0.4,
      pdfDim: true,
      pdfDimK: 0.3,
      pdfPaperDark: ui.Color(0xFF112233),
      pdfInkDark: ui.Color(0xFFAABBCC),
      notePopupFontSize: 19.5,
    );
    final GlobalSettings b = GlobalSettings.fromJson(a.toJson());
    expect(b.lowRender, a.lowRender);
    expect(b.railLabelMode, a.railLabelMode);
    expect(b.annoSide, a.annoSide);
    expect(b.nestDwellMs, a.nestDwellMs);
    expect(b.captureDwellMs, a.captureDwellMs);
    expect(b.captureHoldOn, a.captureHoldOn);
    expect(b.imgViewerDim, a.imgViewerDim);
    expect(b.pdfDim, a.pdfDim);
    expect(b.pdfDimK, a.pdfDimK);
    expect(b.pdfPaperDark.toARGB32(), a.pdfPaperDark.toARGB32());
    expect(b.pdfInkDark.toARGB32(), a.pdfInkDark.toARGB32());
    expect(b.notePopupFontSize, a.notePopupFontSize);
  });

  test('旧存档把「关闭」存成 captureDwellMs=0 → 迁到开关上，数值回 500', () {
    final GlobalSettings s = GlobalSettings.fromJson(<String, Object?>{
      'captureDwellMs': 0,
    });
    expect(s.captureHoldOn, isFalse);
    expect(s.captureDwellMs, 500);
  });

  test('停留毫秒越界被夹进合法区间', () {
    expect(
      GlobalSettings.fromJson(<String, Object?>{'nestDwellMs': 99999})
          .nestDwellMs,
      2000,
    );
    expect(
      GlobalSettings.fromJson(<String, Object?>{'nestDwellMs': 1}).nestDwellMs,
      300,
    );
    expect(
      GlobalSettings.fromJson(<String, Object?>{'captureDwellMs': 99999})
          .captureDwellMs,
      3000,
    );
  });

  test('类型不对的键一律退回默认（不抛、不采信）', () {
    final GlobalSettings s = GlobalSettings.fromJson(<String, Object?>{
      'lowRender': 'yes',
      'nestDwellMs': 'abc',
      'pdfPaper': 'red',
      'railLabelMode': 42,
      'annoSide': null,
    });
    const GlobalSettings d = GlobalSettings();
    expect(s.lowRender, d.lowRender);
    expect(s.nestDwellMs, d.nestDwellMs);
    expect(s.pdfPaperDark.toARGB32(), d.pdfPaperDark.toARGB32());
    expect(s.railLabelMode, d.railLabelMode);
    expect(s.annoSide, d.annoSide);
  });

  test('note popup字号独立夹值', () {
    expect(
      GlobalSettings.fromJson(<String, Object?>{'notePopupFontSize': 100})
          .notePopupFontSize,
      48,
    );
    expect(
      GlobalSettings.fromJson(<String, Object?>{'notePopupFontSize': 1})
          .notePopupFontSize,
      8,
    );
    expect(
      GlobalSettings.fromJson(<String, Object?>{'notePopupFontSize': 'large'})
          .notePopupFontSize,
      13.5,
    );
  });

  test('未知的枚举名退回默认', () {
    final GlobalSettings s = GlobalSettings.fromJson(<String, Object?>{
      'railLabelMode': 'nope',
      'annoSide': 'nope',
    });
    expect(s.railLabelMode, RailLabelMode.onHover);
    expect(s.annoSide, AnnotationSideMode.nearest);
  });

  test('存盘键名与旧存档逐字一致（改名等于丢设置）', () {
    expect(GlobalSettings.storageKey, 'nc.global.settings');
  });

  test('首行缩进开关：默认开、往返一致、坏值退回默认开', () {
    expect(const GlobalSettings().firstLineIndent, isTrue);
    final GlobalSettings off = GlobalSettings.fromJson(
      const GlobalSettings(firstLineIndent: false).toJson(),
    );
    expect(off.firstLineIndent, isFalse);
    expect(
      GlobalSettings.fromJson(<String, Object?>{'firstLineIndent': 'no'})
          .firstLineIndent,
      isTrue,
    );
  });

  test('同书两格各自记位置开关：默认关、往返一致、坏值退回关', () {
    expect(const GlobalSettings().sameBookSeparatePositions, isFalse);
    final GlobalSettings on = GlobalSettings.fromJson(
      const GlobalSettings(sameBookSeparatePositions: true).toJson(),
    );
    expect(on.sameBookSeparatePositions, isTrue);
    expect(
      GlobalSettings.fromJson(<String, Object?>{
        'sameBookSeparatePositions': 'yes',
      }).sameBookSeparatePositions,
      isFalse,
    );
  });

  test('注释跳转打开书开关：默认开、往返一致、坏值退回默认开', () {
    expect(const GlobalSettings().noteJumpOpensBook, isTrue);
    final GlobalSettings off = GlobalSettings.fromJson(
      const GlobalSettings(noteJumpOpensBook: false).toJson(),
    );
    expect(off.noteJumpOpensBook, isFalse);
    expect(
      GlobalSettings.fromJson(<String, Object?>{'noteJumpOpensBook': 'no'})
          .noteJumpOpensBook,
      isTrue,
    );
  });
}
