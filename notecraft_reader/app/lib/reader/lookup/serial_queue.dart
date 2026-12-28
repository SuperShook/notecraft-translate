/// 把异步操作**串成一条链**执行（同一时刻只有一个在跑，其余排队）。
///
/// 为什么需要（T07 Q22）：翻译缓存的"写条目 → 读整张索引 → 追加 → 写回"
/// 是**读改写**。两个请求并发时会各自读到旧索引、各写一份，后写的那份把另一条
/// key 抹掉 —— 条目还在磁盘上，但索引里没有，于是 500 条上限与"清缓存"再也
/// 找不到它（泄漏）。清空与写入交错时还会留下"清完又被旧请求写回"的条目。
///
/// 体积控制：不引依赖、不建线程，就是一条 Future 链。
library;

import 'dart:async';

class SerialQueue {
  Future<void> _tail = Future<void>.value();

  /// 当前排队/执行中的操作数（测试断言用）。
  int get pending => _pending;
  int _pending = 0;

  /// 排队执行 [action]；异常原样抛给**它自己的**调用方，不影响后续排队者。
  Future<T> run<T>(Future<T> Function() action) {
    _pending++;
    final Completer<T> out = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        out.complete(await action());
      } catch (e, s) {
        out.completeError(e, s);
      } finally {
        _pending--;
      }
    });
    // 链本身不许因单个操作失败而断掉。
    _tail = _tail.catchError((Object _) {});
    return out.future;
  }

  /// 等当前所有排队操作跑完（关闭/测试用）。
  Future<void> drain() => _tail;
}
