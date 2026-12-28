import 'package:flutter_test/flutter_test.dart';

/// 「PDF 和 EPUB 的存档互相打架」——用户 2026-11-16 报的那个。
///
/// 根因：步 3 把 `_pdfPages` 与 `_epubPages` 合并成同一个 `page` 字段的两个视图，
/// 而读档时**两个键都无条件解、后解的赢**。老存档里 PDF 书的 `epubPages` 全是 0，
/// 于是刚解出来的正确页号被 0 覆盖 ⟹ 打开 PDF 永远回到第 1 页。
///
/// 这里钉住"按格式选键"这条规则本身（纯函数级）。
void main() {
  /// 与 `_loadViewState` 里同一套选择逻辑：一本书只认它自己格式的那个键。
  int? pageFromSave(Map<String, Object?> save, {required bool isPdf}) {
    final Object? list = save[isPdf ? 'pdfPages' : 'epubPages'];
    if (list is! List || list.isEmpty) return null;
    final Object? v = list[0];
    return v is int && v >= 0 ? v : null;
  }

  group('存档按格式选键（PDF 与 EPUB 不打架）', () {
    final Map<String, Object?> save = <String, Object?>{
      'pdfPages': <int>[17, 5, 5, 5],
      'epubPages': <int>[0, 0, 0, 0], // 老存档里 PDF 书的 epubPages 就是这个
    };

    test('PDF 书读到 17，不被 epubPages 的 0 覆盖', () {
      expect(pageFromSave(save, isPdf: true), 17);
    });

    test('EPUB 书读到 0（它自己那份）', () {
      expect(pageFromSave(save, isPdf: false), 0);
    });

    test('反向：EPUB 书的存档里 pdfPages 是 0，不许污染 EPUB', () {
      final Map<String, Object?> save2 = <String, Object?>{
        'pdfPages': <int>[0, 0, 0, 0],
        'epubPages': <int>[42, 0, 0, 0],
      };
      expect(pageFromSave(save2, isPdf: false), 42);
      expect(pageFromSave(save2, isPdf: true), 0);
    });

    test('键缺失/类型不对时不算数（退回整页起步）', () {
      expect(pageFromSave(<String, Object?>{}, isPdf: true), isNull);
      expect(
          pageFromSave(<String, Object?>{'pdfPages': <String>['x']}, isPdf: true),
          isNull);
      expect(
          pageFromSave(<String, Object?>{'pdfPages': <int>[-1]}, isPdf: true),
          isNull);
    });
  });
}
