/// 数据层 · 文件识别入口（file_detect.dart）的测试。
///
/// 这一组守的是契约 §6「认得出」那一条：拿到一份别人交来的文件，**先回答
/// 「这是不是、是哪一种」**，而不是挨个导入入口去 try/catch。所以测的重点是：
///   * 三种真文件各自被认对（整库 / 阅读副本 / 裸库），且**互相不串**；
///   * 自称与实际分开报 —— 冒充者不许被信，也不许只丢一句「格式错误」；
///   * 垃圾输入一律 unknown + 一句人话，**一个都不许抛**；
///   * 未来版本要认得出种类，并说清「这是更新版本写的」；
///   * 纯查询：调用前后整库逐字不变。
import 'dart:convert';

import 'package:notecraft_core/notecraft_core.dart';
import 'package:test/test.dart';

/// 一整库快照 —— 深比较用。JSON 逐字相同就等于整库逐字相同。
String snapshotOf(Library lib) => jsonEncode(LibraryCodec.encode(lib));

/// 造一份「什么都有一点」的库，并把它导成三种真文件。
///
/// 刻意含书、文件夹、标签、笔记本、两条书级高亮、一条子块、一条通用记录 ——
/// 只有一本书、零摘录的样本，认出「对」也证明不了什么。
({
  Library lib,
  Book book,
  String exportText,
  String copyText,
  String bareText,
}) makeFiles() {
  final Library lib = Library();
  final LibraryService svc = LibraryService(lib);

  svc.addFolder('经济学');
  final Book book = svc.importBook(
    fileName: 'statistics.pdf',
    path: r'C:\Books\statistics.pdf',
    sizeBytes: 5 * 1024 * 1024,
    pageCount: 342,
  );
  final Notebook nb = svc.addNotebook('统计学大师之路', bookIds: <String>[book.id]);
  svc.setRemark(nb.id, '第三章开始看不懂');
  svc.addTag(nb.id, '在读');

  // 摘录默认就是**书级**（addTextExcerpt 不写 notebookId），于是它既进整库
  // 导出的 markups，也进阅读副本的 highlights —— 两种文件都有东西可数。
  final Markup h1 = svc
      .addTextExcerpt(
        notebookId: nb.id,
        bookId: book.id,
        page: 26,
        text: '看到领航员',
        rects: const <Rect4>[Rect4(10.5, 20.25, 40, 12)],
        start: 1234,
        length: 5,
        comment: '港口管理制度',
        title: '领航',
      )
      .markup;
  svc.addBlock(nb.id, h1.id, text: '用户自己写的子块');
  svc.addTextExcerpt(
    notebookId: nb.id,
    bookId: book.id,
    page: 5,
    text: '政府的目的是保护财产',
    rects: const <Rect4>[Rect4(12, 30, 88, 12.5)],
    color: '#FFE082',
  );
  svc.addRecord(
    'flashcard',
    title: '什么是机会成本',
    body: '放弃的最高价值选项',
    data: <String, dynamic>{'front': '机会成本', 'ease': 2.5},
  );

  final DateTime at = DateTime.utc(2026, 10, 20, 8, 30);
  return (
    lib: lib,
    book: book,
    exportText: exportToJson(lib, now: at),
    copyText: exportReadingCopy(lib, book.id, now: at),
    bareText: jsonEncode(LibraryCodec.encode(lib)),
  );
}

/// 把一份真文件掰成「未来版本写的」：只动 version，结构一字不改。
String bumpVersion(String text, int version) {
  final Map<String, dynamic> j =
      (jsonDecode(text) as Map<dynamic, dynamic>).cast<String, dynamic>();
  j['version'] = version;
  return jsonEncode(j);
}

void main() {
  group('识别入口 · 三种真文件', () {
    test('整库导出：认成 libraryExport，版本与计数都对，ok = true', () {
      final f = makeFiles();
      final DetectedFile d = detectNotecraftFile(f.exportText);

      expect(d.kind, DetectedFileKind.libraryExport);
      expect(d.selfDeclaredFormat, kLibraryExportFormat);
      expect(d.version, kLibraryFormatVersion);
      expect(d.ok, isTrue);
      expect(d.problem, isNull);
      expect(d.isFromNewerVersion, isFalse);
      // 计数与导出侧 meta 逐项相同（同一份 meta，不另算一份）。
      expect(d.counts['books'], 1);
      expect(d.counts['notebooks'], 1);
      expect(d.counts['markups'], 2);
      expect(d.counts['records'], 1);
    });

    test('阅读副本：认成 readingCopy，不是 libraryExport，计数对', () {
      final f = makeFiles();
      final DetectedFile d = detectNotecraftFile(f.copyText);

      expect(d.kind, DetectedFileKind.readingCopy);
      // 这两种文件的导入校验路径完全不同，认串了用户就会被指向错误的入口。
      expect(d.kind, isNot(DetectedFileKind.libraryExport));
      expect(d.selfDeclaredFormat, kReadingExportFormat);
      expect(d.version, kReadingExportVersion);
      expect(d.ok, isTrue);
      expect(d.problem, isNull);
      expect(d.counts['highlights'], 2);
      expect(d.counts['title'], 'statistics');
    });

    test('裸库 JSON：认成 bareLibrary，且走的是与导入侧同一个判据', () {
      final f = makeFiles();
      final DetectedFile d = detectNotecraftFile(f.bareText);

      expect(d.kind, DetectedFileKind.bareLibrary);
      // 裸库没有 format 可自称 —— 报 null 而不是编一个字符串出来。
      expect(d.selfDeclaredFormat, isNull);
      expect(d.version, kLibraryFormatVersion);
      expect(d.ok, isTrue);
      expect(d.problem, isNull);
      // 判据必须是同一件事：导入入口认它，识别入口就得认它。
      final Map<String, dynamic> root =
          (jsonDecode(f.bareText) as Map<dynamic, dynamic>).cast<String, dynamic>();
      expect(looksLikeBareLibrary(root), isTrue);
      // 裸库没有 meta 那一层，计数是现算的顶层列表长度。
      expect(d.counts['books'], 1);
      expect(d.counts['markups'], 2);
      expect(d.counts['folders'], 1);
    });

    test('有 version 但没有库列表：不算裸库（随便 {"version": 6} 不许被认成库）', () {
      final DetectedFile d =
          detectNotecraftFile(jsonEncode(<String, dynamic>{'version': 6}));
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      expect(d.problem, contains('裸库'));
    });
  });

  group('识别入口 · 自称与实际分开报（伪造 / 损坏）', () {
    test('冒充者：自称 notecraft-library 但没有 library 段 → ok = false 且说清原因', () {
      final DetectedFile d = detectNotecraftFile(
        jsonEncode(<String, dynamic>{'format': kLibraryExportFormat, 'version': 6}),
      );

      // 自称原样报出来 —— 它是伪造的证据，不许被吞掉。
      expect(d.selfDeclaredFormat, kLibraryExportFormat);
      // 实际结构里没有库，所以实际种类不是「整库导出」。
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      expect(d.problem, contains('自称'));
      expect(d.problem, contains('library'));
      expect(d.problem, contains('假的或坏的'));
    });

    test('冒充者：自称阅读副本但 book / highlights 对不上 → ok = false', () {
      final DetectedFile d = detectNotecraftFile(jsonEncode(<String, dynamic>{
        'format': kReadingExportFormat,
        'version': 1,
        'book': '不是对象',
        'highlights': <dynamic>[],
      }));

      expect(d.selfDeclaredFormat, kReadingExportFormat);
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      expect(d.problem, contains('book'));
      expect(d.problem, contains('highlights'));
    });

    test('自称了本版本不认识的 format：不硬猜，但报出版本与计数', () {
      final DetectedFile d = detectNotecraftFile(jsonEncode(<String, dynamic>{
        'format': 'notecraft-something-new',
        'version': 3,
        'books': <dynamic>[],
      }));

      expect(d.kind, DetectedFileKind.unknown);
      expect(d.selfDeclaredFormat, 'notecraft-something-new');
      expect(d.version, 3);
      expect(d.ok, isFalse);
      expect(d.problem, contains('notecraft-something-new'));
      // 已知的两个标记要一并说出来，用户才知道该去找哪个版本。
      expect(d.problem, contains(kLibraryExportFormat));
      expect(d.problem, contains(kReadingExportFormat));
    });

    test('有 format 但没有 version：结构认得出，ok = false 并说明缺版本', () {
      final Map<String, dynamic> j =
          (jsonDecode(makeFiles().exportText) as Map<dynamic, dynamic>)
              .cast<String, dynamic>()
            ..remove('version');
      final DetectedFile d = detectNotecraftFile(jsonEncode(j));

      expect(d.kind, DetectedFileKind.libraryExport);
      expect(d.version, isNull);
      expect(d.ok, isFalse);
      expect(d.problem, contains('version'));
    });
  });

  group('识别入口 · 垃圾输入四连（一律 unknown，绝不抛）', () {
    test('空串 → unknown，说「文件是空的」，不抛', () {
      expect(() => detectNotecraftFile(''), returnsNormally);
      final DetectedFile d = detectNotecraftFile('');
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      expect(d.selfDeclaredFormat, isNull);
      expect(d.version, isNull);
      expect(d.problem, contains('空的'));
    });

    test('只有空白字符 → 与空串同一条口径', () {
      final DetectedFile d = detectNotecraftFile(' \n\t  ');
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.problem, contains('空的'));
    });

    test('不是 JSON → unknown，带上解析器的定位信息，不抛', () {
      expect(
        () => detectNotecraftFile('这不是 JSON，只是一段人话 {{{'),
        returnsNormally,
      );
      final DetectedFile d = detectNotecraftFile('这不是 JSON，只是一段人话 {{{');
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      expect(d.problem, contains('不是合法的 JSON'));
    });

    test('顶层是数组 → unknown，说清「最外层应该是对象」', () {
      expect(() => detectNotecraftFile('[1, 2, 3]'), returnsNormally);
      final DetectedFile d = detectNotecraftFile('["notecraft-library"]');
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      expect(d.problem, contains('最外层'));
      expect(d.problem, contains('数组'));
    });

    test('顶层是数字 / 字符串 / null 也一律 unknown，不抛', () {
      for (final String text in <String>['42', '"一份文本"', 'null', 'true']) {
        expect(() => detectNotecraftFile(text), returnsNormally);
        final DetectedFile d = detectNotecraftFile(text);
        expect(d.kind, DetectedFileKind.unknown, reason: text);
        expect(d.problem, isNotNull, reason: text);
      }
    });

    test('随便一份 JSON 对象 → unknown，说清「查了什么、所以不是」', () {
      final DetectedFile d = detectNotecraftFile(
        jsonEncode(<String, dynamic>{'hello': 'world', 'items': <int>[1, 2]}),
      );
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      // 不许只说「格式错误」：要把「裸库要求什么」写出来。
      expect(d.problem, contains('format'));
      expect(d.problem, contains('裸库'));
      expect(d.problem, contains('hello'));
    });

    test('{} 也不许被认成库（空库正是最不该交出去的东西）', () {
      final DetectedFile d =
          detectNotecraftFile(jsonEncode(<String, dynamic>{}));
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.problem, contains('一个键都没有'));
    });

    test('深层嵌套的工具人 JSON：不抛，给一句人话结论', () {
      Map<String, dynamic> deep = <String, dynamic>{'leaf': '最深处的那个值'};
      for (int i = 0; i < 60; i++) {
        deep = <String, dynamic>{'level': deep};
      }
      final String text = jsonEncode(deep);
      expect(() => detectNotecraftFile(text), returnsNormally);
      final DetectedFile d = detectNotecraftFile(text);
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.ok, isFalse);
      expect(d.problem, contains('裸库'));
    });

    test('畸形 JSON 的兜底：被截断的半份导出文件也不抛', () {
      final String half = makeFiles().exportText.substring(0, 120);
      expect(() => detectNotecraftFile(half), returnsNormally);
      final DetectedFile d = detectNotecraftFile(half);
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.problem, isNotNull);
    });
  });

  group('识别入口 · 未来版本', () {
    test('整库导出的未来版本 → 仍认成 libraryExport，并明说「更新版本写的」', () {
      final f = makeFiles();
      final int future = kLibraryFormatVersion + 1;
      final DetectedFile d = detectNotecraftFile(bumpVersion(f.exportText, future));

      // 关键：**不是 unknown** —— 形状我们认得，问题只出在版本太新。
      expect(d.kind, DetectedFileKind.libraryExport);
      expect(d.version, future);
      expect(d.ok, isFalse);
      expect(d.isFromNewerVersion, isTrue);
      expect(d.problem, contains('更新版本'));
      expect(d.problem, contains('请先升级软件'));
    });

    test('阅读副本的未来版本 → 认成 readingCopy 并说明', () {
      final f = makeFiles();
      final DetectedFile d =
          detectNotecraftFile(bumpVersion(f.copyText, kReadingExportVersion + 1));
      expect(d.kind, DetectedFileKind.readingCopy);
      expect(d.version, kReadingExportVersion + 1);
      expect(d.ok, isFalse);
      expect(d.isFromNewerVersion, isTrue);
      expect(d.problem, contains('更新版本'));
    });

    test('裸库的未来版本 → 认成 bareLibrary 并说明（裸库没有信封能挡）', () {
      final f = makeFiles();
      final int future = kLibraryFormatVersion + 3;
      final DetectedFile d = detectNotecraftFile(bumpVersion(f.bareText, future));

      expect(d.kind, DetectedFileKind.bareLibrary);
      expect(d.version, future);
      expect(d.ok, isFalse);
      expect(d.isFromNewerVersion, isTrue);
      expect(d.problem, contains('更新版本'));
    });

    test('旧版本文件照常认（版本旧不是毛病）', () {
      final f = makeFiles();
      final DetectedFile d = detectNotecraftFile(bumpVersion(f.bareText, 4));
      expect(d.kind, DetectedFileKind.bareLibrary);
      expect(d.version, 4);
      expect(d.ok, isTrue);
      expect(d.isFromNewerVersion, isFalse);
    });
  });

  group('识别入口 · 认不出也绝不抛（类型意外一律接住）', () {
    test('version 是字符串而不是数字：不抛，报出 ok = false 与原因', () {
      // 这一条钉的是一个真出现过的写法：jsonDecode 之后 `as num?` 会当场抛
      // TypeError，而「绝不抛」是这条入口的第一条硬要求。
      final Map<String, dynamic> j =
          (jsonDecode(makeFiles().exportText) as Map<dynamic, dynamic>)
              .cast<String, dynamic>()
            ..['version'] = '6';
      final String text = jsonEncode(j);
      expect(() => detectNotecraftFile(text), returnsNormally);
      final DetectedFile d = detectNotecraftFile(text);
      expect(d.kind, DetectedFileKind.libraryExport);
      expect(d.version, isNull);
      expect(d.ok, isFalse);
      expect(d.problem, contains('version'));
      expect(d.problem, contains('不是合法版本号'));
    });

    test('version 是 0 或负数：不报假版本，报 null 加原因', () {
      for (final int bad in <int>[0, -1]) {
        final String text = bumpVersion(makeFiles().bareText, bad);
        expect(() => detectNotecraftFile(text), returnsNormally);
        final DetectedFile d = detectNotecraftFile(text);
        expect(d.kind, DetectedFileKind.bareLibrary);
        expect(d.version, isNull);
        expect(d.ok, isFalse);
        expect(d.problem, contains('version'));
      }
    });

    test('format 存在但不是字符串：不抛，说「读不出自称」', () {
      final String text =
          jsonEncode(<String, dynamic>{'format': 6, 'version': 6, 'books': <dynamic>[]});
      expect(() => detectNotecraftFile(text), returnsNormally);
      final DetectedFile d = detectNotecraftFile(text);
      expect(d.kind, DetectedFileKind.unknown);
      expect(d.selfDeclaredFormat, isNull);
      expect(d.ok, isFalse);
      expect(d.problem, contains('format'));
      expect(d.problem, contains('应该是字符串'));
    });

    test('format 是 null 但有 version + 库列表：与导入侧同口径，按裸库认', () {
      final String text = jsonEncode(<String, dynamic>{
        'format': null,
        'version': 6,
        'books': <dynamic>[],
      });
      final DetectedFile d = detectNotecraftFile(text);
      expect(d.kind, DetectedFileKind.bareLibrary);
      expect(d.selfDeclaredFormat, isNull);
      expect(d.ok, isTrue);
    });

    test('meta 被手改也不影响判定：meta 只给人看，不参与解析', () {
      final Map<String, dynamic> j =
          (jsonDecode(makeFiles().exportText) as Map<dynamic, dynamic>)
              .cast<String, dynamic>()
            ..['meta'] = <String, dynamic>{'books': 999, 'notebooks': -5};
      final DetectedFile d = detectNotecraftFile(jsonEncode(j));

      // 种类照样对（判定看的是结构），计数照抄 meta（它本来就只是给人看的）。
      expect(d.kind, DetectedFileKind.libraryExport);
      expect(d.ok, isTrue);
      expect(d.counts['books'], 999);
    });
  });

  group('识别入口 · 纯查询（零副作用）', () {
    test('调用识别前后，整库快照逐字不变', () {
      final f = makeFiles();
      final String before = snapshotOf(f.lib);

      // 三种输入都过一遍 —— 包括要被拒绝的那些，它们最容易被人顺手写坏。
      detectNotecraftFile(f.exportText);
      detectNotecraftFile(f.copyText);
      detectNotecraftFile(f.bareText);
      detectNotecraftFile('垃圾');
      detectNotecraftFile('{"format":"notecraft-library"}');

      expect(snapshotOf(f.lib), before);
      // 再加一道：重新导出同一份，文本也必须与之前逐字相同。
      final DateTime at = DateTime.utc(2026, 10, 20, 8, 30);
      expect(exportToJson(f.lib, now: at), f.exportText);
      expect(exportReadingCopy(f.lib, f.book.id, now: at), f.copyText);
    });

    test('同一份输入连认两次，结论逐项相同（识别是确定的）', () {
      final f = makeFiles();
      final DetectedFile a = detectNotecraftFile(f.exportText);
      final DetectedFile b = detectNotecraftFile(f.exportText);
      expect(a.kind, b.kind);
      expect(a.version, b.version);
      expect(a.ok, b.ok);
      expect(a.problem, b.problem);
      expect(a.selfDeclaredFormat, b.selfDeclaredFormat);
    });

    test('识别不改传进来的那份文本（拿识别结果去导入仍然读得动）', () {
      final f = makeFiles();
      final String copy = String.fromCharCodes(f.exportText.codeUnits);
      detectNotecraftFile(f.exportText);
      expect(f.exportText, copy);
      // 识别之后照旧能导入 —— 证明识别没有把文本「用坏」。
      final Library round = importFromJson(f.exportText);
      expect(round.books.length, 1);
      expect(round.markups.length, 2);
    });
  });
}
