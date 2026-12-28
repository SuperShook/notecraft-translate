import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/proto/ink_pad.dart';
import 'package:notecraft/proto/ink_pad_store.dart';

const int kW = 320;
const int kH = 120;

Future<Uint8List> _shot(
  List<PadStroke> strokes, {
  PressureTune tune = const PressureTune(),
  double alpha = 1.0,
  double taperPx = 0.0,
  double tiltGain = 0.0,
}) async {
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final Canvas c = Canvas(rec);
  InkPadPainter(
    multi: strokes,
    band: <PadStroke>[],
    cur: null,
    curBand: false,
    tiltGain: tiltGain,
    fibers: null,
    fiberAngle: 0.0,
    compare: false,
    tune: tune,
    alpha: alpha,
    taperPx: taperPx,
    captionA: '',
    captionB: '',
  ).paint(c, Size(kW.toDouble(), kH.toDouble()));
  final ui.Image img = await rec.endRecording().toImage(kW, kH);
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return bd!.buffer.asUint8List();
}

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

const PressureTune kChangedTune =
    PressureTune(lo: 0.55, hi: 1.0, gamma: 2.2);

PadStroke _line({PadBrushSnapshot? snap}) =>
    PadStroke(width: 18.0, brush: 0, snap: snap)
      ..add(const Offset(40, 60), 0.30, 0.0)
      ..add(const Offset(120, 60), 0.90, 0.0)
      ..add(const Offset(200, 60), 0.35, 0.0)
      ..add(const Offset(280, 60), 0.85, 0.0);

PadStrokeDto _dtoOf(PadStroke s) => PadStrokeDto(
      pts: List<Offset>.of(s.pts),
      pres: List<double>.of(s.pres),
      tilts: List<double>.of(s.tilts),
      erased: <PadEraseBlotDto>[
        for (final PadEraseBlot b in s.erased)
          PadEraseBlotDto(b.center, b.radius),
      ],
      width: s.width,
      brush: s.brush,
      snapshot: s.snap ?? PadBrushSnapshot.defaults,
    );

PadStroke _fromDto(PadStrokeDto d) {
  final PadStroke s =
      PadStroke(width: d.width, brush: d.brush, snap: d.snapshot);
  for (int i = 0; i < d.pts.length; i++) {
    s.add(d.pts[i], d.pres[i], d.tilts[i]);
  }
  for (final PadEraseBlotDto b in d.erased) {
    s.erased.add(PadEraseBlot(b.center, b.radius));
  }
  return s;
}

void main() {
  setUp(() => kUseStylet = false);
  tearDown(() => kUseStylet = true);

  test('快照 JSON 往返 + copyWith(color:) / recolor 只改 inkArgb', () {
    final PadBrushSnapshot s = PadBrushSnapshot.now(
      lo: 0.12,
      hi: 0.93,
      gamma: 1.35,
      alpha: 0.66,
      taperPx: 7.5,
      tiltGain: 1.2,
    );
    final PadBrushSnapshot? back =
        PadBrushSnapshot.fromJson(jsonDecode(jsonEncode(s.toJson())));
    expect(back, isNotNull);
    expect(back!.tuneLo, s.tuneLo);
    expect(back.tuneHi, s.tuneHi);
    expect(back.tuneGamma, s.tuneGamma);
    expect(back.alpha, s.alpha);
    expect(back.taperPx, s.taperPx);
    expect(back.tiltGain, s.tiltGain);
    expect(back.inkArgb, s.inkArgb);

    final PadBrushSnapshot red = s.copyWith(color: const Color(0xFFFF0000));
    expect(red.color, const Color(0xFFFF0000));
    expect(red.tuneLo, s.tuneLo);
    expect(red.tuneHi, s.tuneHi);
    expect(red.tuneGamma, s.tuneGamma);
    expect(red.alpha, s.alpha);
    expect(red.taperPx, s.taperPx);
    expect(red.tiltGain, s.tiltGain);
    expect(red.signature, isNot(s.signature));

    final PadStroke st = PadStroke(width: 4.0, brush: 0, snap: s);
    st.recolor(const Color(0xFF0000FF));
    expect(st.snap!.inkArgb, 0xFF0000FF);
    expect(st.snap!.alpha, s.alpha);
    expect(st.snap!.taperPx, s.taperPx);
    expect(st.snap!.tuneGamma, s.tuneGamma);

    final PadStroke fresh = PadStroke(width: 4.0, brush: 0);
    fresh.recolor(const Color(0xFF00FF00));
    expect(fresh.snap, isNotNull, reason: '没快照的旧笔迹也能改色');
    expect(fresh.snap!.inkArgb, 0xFF00FF00);
    expect(fresh.snap!.tuneLo, 0.0);

    expect(PadBrushSnapshot.fromJson(<String, Object?>{'alpha': double.nan}),
        isNull, reason: '非有限值不能进快照');
  });

  test('笔迹 DTO：tilt>1、压力、遮罩、刷型、快照全部往返保真', () {
    final PadBrushSnapshot snap = PadBrushSnapshot.now(
      lo: 0.2,
      hi: 0.8,
      gamma: 0.7,
      alpha: 0.55,
      taperPx: 2.0,
      tiltGain: 0.4,
      ink: const Color(0xFF123456),
    );
    final PadStrokeDto dto = PadStrokeDto(
      pts: <Offset>[const Offset(10.5, 20.25), const Offset(30.75, 40.5)],
      pres: <double>[0.25, 0.875],
      tilts: <double>[0.0, 1.35],
      erased: <PadEraseBlotDto>[
        const PadEraseBlotDto(Offset(15, 22), 9.0),
        const PadEraseBlotDto(Offset(31, 41), 4.5),
      ],
      width: 6.5,
      brush: 3,
      snapshot: snap,
    );
    final PadStrokeDto? back =
        PadStrokeDto.fromJson(jsonDecode(jsonEncode(dto.toJson())));
    expect(back, isNotNull);
    expect(back!.pts.length, 2);
    expect(back.pts[1].dx, 30.75);
    // v2 量化：压力存 0..8191 整数，往返误差上限 1/8192 ≈ 1.2e-4。
    expect(back.pres[1], closeTo(0.875, 1.3e-4));
    // v2 量化：倾斜存 0.1° 整数，往返误差上限 0.05° ≈ 8.7e-4 rad。
    expect(back.tilts[1], closeTo(1.35, 9e-4),
        reason: 'tilt 是弧度，旧实现 clamp 0..1 会把 1.35 截成 1.0');
    expect(back.erased.length, 2);
    expect(back.erased.first.radius, 9.0);
    expect(back.erased.last.center.dx, 31.0);
    expect(back.width, 6.5);
    expect(back.brush, 3);
    expect(back.snapshot.inkArgb, snap.inkArgb);
    expect(back.snapshot.tiltGain, snap.tiltGain);

    expect(PadStrokeDto.fromJson(<String, Object?>{'pts': <Object?>[]}), isNull);
    expect(
        PadStrokeDto.fromJson(<String, Object?>{
          'pts': <Object?>[
            <double>[1.0, 2.0]
          ],
          'pres': <double>[0.5],
          'tilts': <double>[double.infinity],
          'width': 3.0,
        }),
        isNull,
        reason: '非有限 tilt 不能带进渲染');
  });

  test('PadStore：同步写盘 / 开关只改标志不销毁几何 / 坏文件返 null',
      () async {
    final Directory dir =
        Directory.systemTemp.createTempSync('ink_pad_persist_');
    try {
      final String p =
          dir.path + Platform.pathSeparator + 'inkpad_strokes.json';
      final PadStore st = PadStore(path: p);
      final PadStrokeDto s = _dtoOf(_line(snap: PadBrushSnapshot.defaults));
      final PadDoc on = PadDoc(
        multi: <PadStrokeDto>[s],
        band: <PadStrokeDto>[],
        persist: true,
      );
      st.save(on);
      expect(File(p).existsSync(), isTrue, reason: 'save 是同步的，返回即落盘');
      expect(File(p + '.tmp').existsSync(), isFalse, reason: 'tmp 已 rename');
      final PadDoc? loaded = await st.load();
      expect(loaded, isNotNull);
      expect(loaded!.persist, isTrue);
      expect(loaded.multi.length, 1);
      expect(loaded.multi.single.pts.length, 4);
      expect(loaded.multi.single.snapshot.inkArgb, 0xFF202020);

      st.save(PadDoc(
        multi: <PadStrokeDto>[s],
        band: <PadStrokeDto>[],
        persist: false,
      ));
      final PadDoc? off = await st.load();
      expect(off!.persist, isFalse);
      expect(off.multi.length, 1, reason: '关掉开关不销毁已有几何');
      expect(off.multi.single.tilts.length, 4);

      File(p).writeAsStringSync('{bad json');
      expect(await st.load(), isNull);
      File(p).writeAsStringSync('{"kind":"other"}');
      expect(await st.load(), isNull, reason: 'kind 不匹配不误读');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('像素冻结：改滑块 / 重开载入都不改旧笔迹，改色才变',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      final Uint8List frozenA =
          await _shot(<PadStroke>[_line(snap: PadBrushSnapshot.defaults)]);
      final Uint8List frozenB = await _shot(
        <PadStroke>[_line(snap: PadBrushSnapshot.defaults)],
        tune: kChangedTune,
        alpha: 0.35,
        taperPx: 12.0,
        tiltGain: 2.0,
      );
      expect(_same(frozenA, frozenB), isTrue,
          reason: '带快照的笔迹必须无视后来的全局滑块，逐字节一致');

      final Uint8List liveA = await _shot(<PadStroke>[_line()]);
      final Uint8List liveB = await _shot(
        <PadStroke>[_line()],
        tune: kChangedTune,
        alpha: 0.35,
        taperPx: 12.0,
        tiltGain: 2.0,
      );
      expect(_same(liveA, liveB), isFalse,
          reason: '不带快照的笔迹（既有测试）仍应跟随 painter 全局参数');

      final PadStrokeDto? back = PadStrokeDto.fromJson(
          jsonDecode(jsonEncode(_dtoOf(
                  _line(snap: PadBrushSnapshot.defaults))
              .toJson())));
      expect(back, isNotNull, reason: '模拟关窗存档 → 下次打开解码');
      final Uint8List reopened = await _shot(
        <PadStroke>[_fromDto(back!)],
        tune: kChangedTune,
        alpha: 0.35,
        taperPx: 12.0,
        tiltGain: 2.0,
      );
      expect(_same(frozenA, reopened), isTrue,
          reason: '重开 + 全局参数已改，旧笔迹像素仍逐字节不变');

      final Uint8List recolored = await _shot(<PadStroke>[
        _line(snap: PadBrushSnapshot.defaults)
          ..recolor(const Color(0xFFFF0000))
      ]);
      expect(_same(frozenA, recolored), isFalse,
          reason: 'recolor 改色接口必须真的改变像素');
    });
  });

  test('存档策略：关着时只写寄存几何，开着时忽略寄存档', () {
    final PadStrokeDto s = _dtoOf(_line(snap: PadBrushSnapshot.defaults));
    final PadDoc parked = PadDoc(
      multi: <PadStrokeDto>[s],
      band: <PadStrokeDto>[],
      persist: false,
    );
    final PadDoc off = padDocForSave(
      persist: false,
      liveMulti: <PadStrokeDto>[],
      liveBand: <PadStrokeDto>[],
      parked: parked,
    );
    expect(off.persist, isFalse);
    expect(off.multi.length, 1, reason: '空白页 / 一次性笔迹不能覆盖寄存档');
    expect(off.multi.single.pts.length, 4);

    final PadDoc offNoPark = padDocForSave(
      persist: false,
      liveMulti: <PadStrokeDto>[s],
      liveBand: <PadStrokeDto>[],
    );
    expect(offNoPark.multi.length, 1, reason: '无寄存档时按当前画布写');

    final PadDoc on = padDocForSave(
      persist: true,
      liveMulti: <PadStrokeDto>[],
      liveBand: <PadStrokeDto>[],
      parked: parked,
    );
    expect(on.persist, isTrue);
    expect(on.multi.isEmpty, isTrue, reason: '开关打开后以当前画布为准');
  });

  testWidgets('关 → 重开空白页 → 切回开：旧笔迹原样回来',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final Directory dir = Directory.systemTemp.createTempSync('ink_pad_toggle_');
    final String p = dir.path + Platform.pathSeparator + 'inkpad_strokes.json';
    try {
      final PadStore st = PadStore(path: p);
      st.save(PadDoc(
        multi: <PadStrokeDto>[_dtoOf(_line(snap: PadBrushSnapshot.defaults))],
        band: <PadStrokeDto>[],
        persist: true,
      ));

      Widget page() => MaterialApp(
            home: InkPadPage(storeOverride: PadStore(path: p)),
          );

      await tester.pumpWidget(page());
      // 存档读取是真实 dart:io，必须在真异步区里给它时间完成。
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump();
      expect(find.text('笔迹存档·开'), findsOneWidget);
      // 6 个开关：A/B 对照、橡皮模式、笔迹存档、倾斜（硬件/模拟）、
      // 形状识别、截面光标。
      expect(find.byType(Switch), findsNWidgets(6));
      expect(find.textContaining('笔迹 1'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 开 → 关：当前几何寄存，磁盘只改标志。
      await tester.tap(find.byType(Switch).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('笔迹存档·关'), findsOneWidget);
      final PadDoc? offDoc = await tester.runAsync<PadDoc>(
          () async => (await st.load())!);
      expect(offDoc!.persist, isFalse);
      expect(offDoc.multi.length, 1, reason: '关开关不销毁已有几何');

      // 模拟关窗重开：空白页，但磁盘仍寄存 1 笔。
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pumpWidget(page());
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump();
      expect(find.text('笔迹存档·关'), findsOneWidget);
      expect(find.textContaining('笔迹 0'), findsOneWidget);
      // HUD 第二行与 _saveNote 各写一次「寄存 1」，两处都要在。
      expect(find.textContaining('寄存 1'), findsNWidgets(2));
      final PadDoc? rebootDoc = await tester.runAsync<PadDoc>(
          () async => (await st.load())!);
      expect(rebootDoc!.multi.length, 1,
          reason: '关着的时候 _save 不能用空列表覆盖旧档');

      // 关 → 开：寄存几何回到画布，重新写回磁盘。
      await tester.tap(find.byType(Switch).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('笔迹存档·开'), findsOneWidget);
      expect(find.textContaining('笔迹 1'), findsOneWidget);
      expect(find.textContaining('寄存'), findsNothing);
      final PadDoc? onDoc = await tester.runAsync<PadDoc>(
          () async => (await st.load())!);
      expect(onDoc!.persist, isTrue);
      expect(onDoc.multi.length, 1);
      expect(onDoc.multi.single.pts.length, 4);
      expect(onDoc.multi.single.pts.last.dx, 280.0);
      expect(tester.takeException(), isNull);
    } finally {
      // 先卸载页面让 dispose 完成同步落盘并取消 Timer；Windows 会短暂锁住刚写的
      // json，给真实 dart:io 一点时间释放句柄，清理失败也不该把通过的断言变失败。
      try {
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        for (int i = 0; i < 3 && dir.existsSync(); i++) {
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 60));
          });
          try {
            dir.deleteSync(recursive: true);
          } catch (_) {
            // 交给系统回收临时目录。
          }
        }
      } catch (_) {
        // 清理是尽力而为。
      }
    }
  });
}
