// 「磁盘剩余空间 = dart:ffi 调 kernel32!GetDiskFreeSpaceExW」的验收测试。
//
// 规范化部分是纯字符串运算，任何平台都跑；真实取值只在 Windows 上跑，并把每个卷
// 的实测字节数打进测试输出。功能断言就三条：非 null、> 0、free <= total。
import 'dart:io';

import 'package:flutter_ocr/pdf/disk_space_ffi.dart';
import 'package:flutter_ocr/toc/toc_full_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

/// 反斜杠。Dart 的 raw 字符串不能以反斜杠结尾，所以测试里的 Windows 路径统一写成
/// 正斜杠再用 [_w] 折回来，避免在字面量里拼反斜杠。
const String _bs = '\u005C';

String _w(String slashPath) => slashPath.replaceAll('/', _bs);

/// 本机第一个存在的卷（优先 E:，再 C:、G:）；都没有返回 null。
String? _existingVolume() {
  for (final String d in <String>['E:', 'C:', 'G:']) {
    if (Directory(d + _bs).existsSync()) {
      return d;
    }
  }
  return null;
}

void main() {
  group('路径规范化：文件 / 目录 / 根 -> 同卷目录（末尾带反斜杠）', () {
    test('带扩展名的文件：取父目录', () {
      expect(volumeDirectoryOfPath(_w('E:/书/a.pdf')), _w('E:/书/'));
      expect(
        volumeDirectoryOfPath(_w('G:/OCRPDF/.tmp/x.pdf')),
        _w('G:/OCRPDF/.tmp/'),
      );
    });

    test('无扩展名：本身就是目录', () {
      expect(volumeDirectoryOfPath(_w('E:/书')), _w('E:/书/'));
    });

    test('磁盘根本身（带 / 不带反斜杠、只有盘符）', () {
      expect(volumeDirectoryOfPath(_w('E:/')), _w('E:/'));
      expect(volumeDirectoryOfPath('E:'), _w('E:/'));
    });

    test('正斜杠归一成反斜杠', () {
      expect(
        volumeDirectoryOfPath('C:/Windows/System32/x.dll'),
        _w('C:/Windows/System32/'),
      );
    });

    test('UNC / 当前盘根 / 相对路径 / 空串 -> null（跳过检查，不崩）', () {
      expect(volumeDirectoryOfPath(_w('//server/share/x.pdf')), isNull);
      expect(volumeDirectoryOfPath(_w('/server/x.pdf')), isNull);
      expect(volumeDirectoryOfPath(_w('relative/x.pdf')), isNull);
      expect(volumeDirectoryOfPath(''), isNull);
    });
  });

  group('真机取值（Windows）', () {
    test('第一次调用（冷启动，含 DynamicLibrary/lookupFunction）也是微秒级', () {
      final String? vol = _existingVolume();
      if (vol == null) {
        return;
      }
      final Stopwatch sw = Stopwatch()..start();
      final int? cold = freeBytesAvailableOfPath(_w('$vol/书/a.pdf'));
      sw.stop();
      expect(cold, isNotNull);
      // ignore: avoid_print
      print('[disk-space-cold] first call = ${sw.elapsedMicroseconds} us');
      // 老实现 spawn 一个外壳进程要 300–500ms；这里必须低三个数量级。
      expect(sw.elapsedMicroseconds, lessThan(50 * 1000));
    });

    test('E:/C:/G: 各查一次：非 null、> 0、free <= total，并报实测字节', () {
      final List<String> report = <String>[];
      for (final String d in <String>['E:', 'C:', 'G:']) {
        if (!Directory(d + _bs).existsSync()) {
          report.add('$d 本机没有这个卷，跳过');
          continue;
        }
        final DiskSpace? s = diskSpaceOfPath(_w('$d/书/a.pdf'));
        expect(s, isNotNull, reason: '$d 应该拿得到（非 null）');
        final DiskSpace space = s!;
        expect(space.freeBytesAvailable, greaterThan(0), reason: '$d 剩余 > 0');
        expect(space.totalBytes, greaterThan(0), reason: '$d 总量 > 0');
        expect(
          space.freeBytesAvailable,
          lessThanOrEqualTo(space.totalBytes),
          reason: '$d free <= total',
        );
        expect(space.totalFreeBytes, lessThanOrEqualTo(space.totalBytes));
        report.add(
          '$d freeAvailable=${space.freeBytesAvailable} '
          'total=${space.totalBytes} totalFree=${space.totalFreeBytes}',
        );
      }
      // ignore: avoid_print
      print('[disk-space-facts]\n${report.join('\n')}');
      expect(report.length, 3);
    });

    test('三种路径形式（文件 / 无扩展名目录 / 根）拿到同一个卷的数字', () {
      final String? vol = _existingVolume();
      if (vol == null) {
        return;
      }
      final int? byFile = freeBytesAvailableOfPath(_w('$vol/书/a.pdf'));
      expect(byFile, isNotNull);
      expect(freeBytesAvailableOfPath(_w('$vol/书')), byFile, reason: '无扩展名目录');
      expect(freeBytesAvailableOfPath(vol + _bs), byFile, reason: '卷根');
    });

    test('UNC：返回 null，不抛（故意不探测网络卷）', () {
      expect(diskSpaceOfPath(_w('//server/share/x.pdf')), isNull);
      expect(freeBytesAvailableOfPath(_w('//server/share/x.pdf')), isNull);
    });

    test('目录还不存在：退到盘符根，仍然拿得到', () {
      final String? vol = _existingVolume();
      if (vol == null) {
        return;
      }
      final int? ghost = freeBytesAvailableOfPath(
        _w('$vol/ocrpdf-no-such-dir-9487/x.pdf'),
      );
      expect(ghost, isNotNull);
      expect(ghost, freeBytesAvailableOfPath(vol + _bs));
    });

    test('按卷缓存：同卷第二次不涨 syscall 计数', () {
      final String? vol = _existingVolume();
      if (vol == null) {
        return;
      }
      freeBytesAvailableOfPath(_w('$vol/warmup/x.pdf'));
      final int before = diskSpaceQueryCount;
      freeBytesAvailableOfPath(_w('$vol/a/x.pdf'));
      freeBytesAvailableOfPath(_w('$vol/b/y.pdf'));
      expect(diskSpaceQueryCount, before, reason: '缓存命中不该再调 Win32');
    });

    test('取值是微秒级（不建进程、不开窗口）：缓存命中 100 次 < 100ms', () {
      final String? vol = _existingVolume();
      if (vol == null) {
        return;
      }
      freeBytesAvailableOfPath(_w('$vol/warmup2/x.pdf'));
      final Stopwatch sw = Stopwatch()..start();
      int? last;
      for (int i = 0; i < 100; i++) {
        last = freeBytesAvailableOfPath(_w('$vol/书/p$i.pdf'));
      }
      sw.stop();
      expect(last, isNotNull);
      // ignore: avoid_print
      print('[disk-space-timing] 100 cached lookups = ${sw.elapsedMicroseconds} us');
      expect(sw.elapsedMicroseconds, lessThan(100 * 1000));
    });
    test('整段预检（建目录 + 探测写 + 查空间）毫秒级，且拿到真实剩余空间', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('preflight_timing');
      addTearDown(() {
        if (tmp.existsSync()) {
          tmp.deleteSync(recursive: true);
        }
      });
      final String sep = Platform.pathSeparator;
      final File input = File(tmp.path + sep + 'in.pdf')
        ..writeAsBytesSync(List<int>.filled(1024 * 1024, 7));
      final Stopwatch sw = Stopwatch()..start();
      final OutputPreflight pre = await preflightOutput(
        inputPath: input.path,
        outputPath: tmp.path + sep + 'out.pdf',
      );
      sw.stop();
      // ignore: avoid_print
      print('[preflight-timing] full preflight = ${sw.elapsedMilliseconds} ms, '
          'freeBytes=${pre.freeBytes}');
      expect(pre.freeBytes, isNotNull, reason: '单测里也必须真拿到剩余空间');
      // 老实现光起那一个外壳进程就要 300–500ms；整段预检现在必须远低于它。
      expect(sw.elapsedMilliseconds, lessThan(50));
    });
  }, skip: Platform.isWindows ? false : '仅 Windows：kernel32 不在这里');
}
