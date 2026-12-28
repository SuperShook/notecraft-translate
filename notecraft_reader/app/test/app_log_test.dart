import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/app/log.dart';

void main() {
  test('Log.init(force) 建目录、写文件、面包屑能落盘', () async {
    final Directory tmp = await Directory.systemTemp.createTemp('nc_log_');
    await Log.init(dir: tmp.path, force: true);
    Log.instance.info('test', 'hello');
    Log.instance.crumb('点了一下');
    Log.instance.dumpCrumbs('测试');

    final File f = File('${tmp.path}${Platform.pathSeparator}notecraft.log');
    expect(f.existsSync(), isTrue, reason: '日志文件必须被创建出来');
    final String body = f.readAsStringSync();
    expect(body, contains('hello'));
    expect(body, contains('点了一下'), reason: '面包屑必须能落盘');
  });

  test('默认关闭：不 force 时不该在临时目录里建任何东西', () async {
    // 这条钉住「平时不留痕迹」这个契约 —— 用户双击快捷方式使用时，机器上
    // 不该因为他曾经帮我们排查过一个 bug 而永久多一份日志。
    final Directory tmp = await Directory.systemTemp.createTemp('nc_log_off_');
    await Log.init(dir: tmp.path);
    final File f = File('${tmp.path}${Platform.pathSeparator}notecraft.log');
    expect(f.existsSync(), isFalse,
        reason: '开关没开就不该落盘（NC_LOG=1 才开）');
  });
}