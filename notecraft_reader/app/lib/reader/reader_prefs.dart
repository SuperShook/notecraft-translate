// Notecraft · 阅读器偏好
//
// 跟着**人**走，不跟着书走。
//
// 「字号多大」「书里的分页符要不要生效」这类选择是「我习惯怎么读」，换一本书
// 不该再问一遍 —— 所以它们存本机，不进笔记库。库是要同步、要导出的，把
// 「我习惯把分页符关掉」塞进去会跟着书一起跑到别人机器上，那不是偏好，是污染。
//
// 与排版规格（EbookTypo / BookStyle）的分工：那边是「这一页怎么排」，这边是
// 「人想要哪种排法」。中间那一步翻译在 `EpubBookSource.reflow` 里做，界面因此
// 永远不会看到 EPUB 专用参数。
import 'package:shared_preferences/shared_preferences.dart';

class ReaderPrefs {
  const ReaderPrefs({this.honorPageBreak = true});

  /// 书里写的分页符（`break-before: always`）要不要生效。
  ///
  /// 默认**要**：作者写它多半就是想把这一节另起一页，那是排版意图，不是噪音。
  /// 关掉之后一章里被拆成几个半页的碎节会顺着往下流。
  final bool honorPageBreak;

  ReaderPrefs copyWith({bool? honorPageBreak}) =>
      ReaderPrefs(honorPageBreak: honorPageBreak ?? this.honorPageBreak);

  static const String _kPageBreak = 'notecraft.reader.honorPageBreak.v1';

  /// 进程内缓存。
  ///
  /// 为什么要缓存：`ReaderController` 在构造函数里就要拿到这个值（`_styleFrom`
  /// 是同步的），而 `SharedPreferences.getInstance()` 是异步的。让控制器去 await
  /// 就意味着「先按默认值排一遍、读到偏好之后再重排一遍」—— 开一本书白多一次
  /// 重排。所以在入口处 hydrate 一次，之后全程同步读。
  static ReaderPrefs _current = const ReaderPrefs();
  static ReaderPrefs get current => _current;

  /// 启动时调一次（`main()` / `reader_main()`）。读不到就用默认值。
  static Future<void> hydrate() async {
    try {
      final p = await SharedPreferences.getInstance();
      _current = ReaderPrefs(honorPageBreak: p.getBool(_kPageBreak) ?? true);
    } catch (_) {
      // 读不到偏好不算错误：桌面版在受限目录下起不来时也会走到这里，
      // 用默认值照常开书才是对的。
    }
  }

  /// 只改分页符开关并落盘。
  ///
  /// 写失败**不抛**：偏好丢了是小事，不能让它把切换开关这个动作打断。
  static Future<void> setHonorPageBreak(bool value) async {
    _current = _current.copyWith(honorPageBreak: value);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kPageBreak, value);
    } catch (_) {
      // 见上。
    }
  }
}
