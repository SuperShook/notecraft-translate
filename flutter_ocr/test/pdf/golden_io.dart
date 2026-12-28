// golden 夹具读取（纯 Dart，flutter test 与 dart test 都能用）。
import 'dart:convert';
import 'dart:io';

/// 夹具目录候选：flutter test 的 cwd 是包根（flutter_ocr/），所以 ../.tmp/fixtures
/// 先命中；另外两个候选是绝对路径与仓库根启动时的相对路径。
const List<String> _fixtureRoots = <String>[
  '../.tmp/fixtures',
  'G:/OCRPDF/.tmp/fixtures',
  '.tmp/fixtures',
];

String fixturePath(String name) {
  for (final root in _fixtureRoots) {
    final f = File(root + '/' + name);
    if (f.existsSync()) return f.absolute.path;
  }
  throw StateError('fixture not found: ' +
      name +
      ' (cwd=' +
      Directory.current.path +
      ')');
}

Object? loadFixtureJson(String name) {
  return jsonDecode(File(fixturePath(name)).readAsStringSync());
}

Map<String, dynamic> loadFixtureMap(String name) {
  final v = loadFixtureJson(name);
  if (v is! Map<String, dynamic>) {
    throw StateError('fixture ' + name + ' is not a JSON object');
  }
  return v;
}

/// 与 loadFixtureMap 相同，但夹具缺失时返回 null 而不是抛错。
///
/// golden 夹具是私有导出的，没有入库。原来在 main() 顶层直接 load，文件一
/// clone 下来就整份测试失败，把同文件里与夹具无关的纯数学用例一起屏蔽掉。
/// 需要夹具的用例用这个函数配合 skip，其余照常跑。
Map<String, dynamic>? tryLoadFixtureMap(String name) {
  try {
    return loadFixtureMap(name);
  } on StateError {
    return null;
  }
}
