// 非交互（跑批）模式：自动化无人值守跑时，**一个模态对话框都不许弹**。
//
// 为什么单独一个文件：这段逻辑是纯函数，能脱离界面单测；toc_page.dart 里只需要
// 调 [isNonInteractive] 与 [uniqueOutputPath] 两处。
//
// 两条硬规则：
//   1. 需要人拍板的地方一律走安全默认（不问、不覆盖、按最少破坏性的选项继续）；
//   2. 绝不覆盖任何已有文件——输出名自动唯一化，最终路径写进日志。
//
// 环境变量（只给自动化用，普通使用不会碰到）：
//   TOC_APP_NONINTERACTIVE=1  -> 显式开启
//   TOC_APP_AUTO=<mode>       -> 非空时隐含开启（自动化本来就不该有人点弹框）
//   TOC_APP_NONINTERACTIVE=0  -> 即使 TOC_APP_AUTO 非空也强制交互（取证反例用）
import 'dart:io';

import 'output_path.dart';

/// 显式开关的名字。
const String kNonInteractiveEnv = 'TOC_APP_NONINTERACTIVE';

/// 是否是非交互（跑批）模式。
///
/// 优先级：TOC_APP_NONINTERACTIVE 明确写 true/false 时以它为准（写 0 可以覆盖
/// TOC_APP_AUTO 的隐含开启，方便取证「交互模式不受影响」）；没写时，只要
/// TOC_APP_AUTO 非空就隐含开启——自动化跑到第二次输出已存在，弹框没人点会
/// 永远卡住，这条隐含规则就是为那个场景兜底。
bool isNonInteractive(Map<String, String> env) {
  final String flag = (env[kNonInteractiveEnv] ?? '').trim().toLowerCase();
  if (flag == '1' || flag == 'true' || flag == 'yes' || flag == 'on') {
    return true;
  }
  if (flag == '0' || flag == 'false' || flag == 'no' || flag == 'off') {
    return false;
  }
  return (env['TOC_APP_AUTO'] ?? '').trim().isNotEmpty;
}

/// 非交互模式下的唯一输出路径：原名词干 + 减号 + token + .pdf（如 book_bookmarked-1234.pdf）。
///
/// token 默认是本进程 pid（多个自动化实例各自不同，不会互相覆盖）；同一进程
/// 内连续跑两次会撞名，于是继续加 -2、-3…… 直到磁盘上确实没有这个文件。
/// [exists] 只为单测注入，产品路径就是 File(p).existsSync()。
String uniqueOutputPath(
  String path, {
  String? token,
  bool Function(String path)? exists,
}) {
  final String p = path.trim();
  if (p.isEmpty) {
    return p;
  }
  final bool Function(String) taken =
      exists ?? (String candidate) => File(candidate).existsSync();
  final String tag = (token ?? '').trim().isEmpty ? '$pid' : token!.trim();
  final String dir = parentDirectory(p);
  final String stem = pdfStem(baseName(p));
  String candidate = joinPath(dir, '$stem-$tag.pdf');
  int n = 2;
  while (taken(candidate)) {
    candidate = joinPath(dir, '$stem-$tag-$n.pdf');
    n++;
  }
  return candidate;
}
