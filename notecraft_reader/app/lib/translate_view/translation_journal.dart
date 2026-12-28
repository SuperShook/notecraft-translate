// 翻译请求 journal（断点续跑对账/诊断）：exe 同级 transview/trans_journal_<book>_<lang>.jsonl
//
// 每行一条 JSON：{"op":"dispatch"|"done","page":N,"items":["id"...],"at":epochMs}
// 现有 store 已按页落盘（重启自动跳过已完成页）；journal 记录每批派发/完成，用于
// 开始任务时告知「上轮做到哪、有多少派发未确认」并在日志留痕，不改 store 语义。
library;

import 'dart:convert';
import 'dart:io';

class JournalSummary {
  const JournalSummary({
    required this.records,
    required this.dispatched,
    required this.done,
    required this.pagesDone,
    required this.unmatched,
  });
  final int records;
  final int dispatched;
  final int done;
  final Set<int> pagesDone;
  final int unmatched;
}

String sanitizeJournalKey(String s) {
  String out = s.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (out.length > 40) out = out.substring(0, 40);
  return out.isEmpty ? 'book' : out;
}

String translationJournalPath({
  required String exeBaseDir,
  required String bookKey,
  required String lang,
}) =>
    exeBaseDir +
    Platform.pathSeparator +
    'transview' +
    Platform.pathSeparator +
    'trans_journal_' +
    sanitizeJournalKey(bookKey) +
    '_' +
    sanitizeJournalKey(lang) +
    '.jsonl';

Map<String, Object?> journalDispatchRecord(
  int page,
  List<String> itemIds, {
  int? atMs,
}) => <String, Object?>{
  'op': 'dispatch',
  'page': page,
  'items': itemIds,
  'at': atMs ?? DateTime.now().millisecondsSinceEpoch,
};

Map<String, Object?> journalDoneRecord(
  int page,
  List<String> itemIds, {
  int? atMs,
}) => <String, Object?>{
  'op': 'done',
  'page': page,
  'items': itemIds,
  'at': atMs ?? DateTime.now().millisecondsSinceEpoch,
};

/// 解析 journal 文本；坏行/半行（进程被杀）忽略并计入 records 之外的忽略数不抛。
JournalSummary summarizeJournal(String text) {
  int records = 0;
  int dispatched = 0;
  int done = 0;
  int unmatched = 0;
  final Set<int> pagesDone = <int>{};
  final Set<int> pendingPages = <int>{};
  for (final String raw in text.split(RegExp(r'\r?\n'))) {
    final String line = raw.trim();
    if (line.isEmpty) continue;
    Object? jd;
    try {
      jd = jsonDecode(line);
    } catch (_) {
      continue;
    }
    if (jd is! Map) continue;
    final Object? pg = jd['page'];
    final String op = (jd['op'] ?? '').toString();
    if (pg is! num) continue;
    final int page = pg.toInt();
    records++;
    if (op == 'dispatch') {
      dispatched++;
      pendingPages.add(page);
    } else if (op == 'done') {
      done++;
      pagesDone.add(page);
      pendingPages.remove(page);
    }
  }
  unmatched = pendingPages.length;
  return JournalSummary(
    records: records,
    dispatched: dispatched,
    done: done,
    pagesDone: pagesDone,
    unmatched: unmatched,
  );
}

/// 读 journal（不存在返回空 summary）。
JournalSummary readTranslationJournal(String path) {
  try {
    final File f = File(path);
    if (!f.existsSync()) {
      return const JournalSummary(
        records: 0,
        dispatched: 0,
        done: 0,
        pagesDone: <int>{},
        unmatched: 0,
      );
    }
    return summarizeJournal(f.readAsStringSync());
  } catch (_) {
    return const JournalSummary(
      records: 0,
      dispatched: 0,
      done: 0,
      pagesDone: <int>{},
      unmatched: 0,
    );
  }
}

/// 追加一条记录（失败不影响翻译；目录不存在自动建）。
void appendJournalRecord(String path, Map<String, Object?> record) {
  try {
    final File f = File(path);
    final Directory dir = f.parent;
    if (!dir.existsSync()) dir.createSync(recursive: true);
    f.writeAsStringSync(
      jsonEncode(record) + '\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {}
}
