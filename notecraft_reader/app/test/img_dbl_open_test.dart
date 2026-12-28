// 用户 m08220 三点的源码级守卫：设置开关、EPUB 页内图压暗、插图落点、上下键。
//
// 这些坑的共同点是「编译过、界面安静、只有用户能看见」：双击开关漏一处早退就
// 白开；压暗只接了插入图片就少半张纸；落点用 PDF 优先就把 EPUB 的图塞进 PDF；
// 上下键在没有 ReaderPane 时 return handled 就把键吃掉。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _host() => File('lib/hybrid_main.dart').readAsStringSync();

String _compactDart(String source) => source
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAllMapped(RegExp(r',([)}])'), (Match match) => match[1]!);

/// 全局设置的编解码已搬到独立模块（L41），读档/存档/比较的守卫改读它。
String _settings() =>
    File('lib/reader/settings/global_settings.dart').readAsStringSync();

void main() {
  test('双击开关：字段 + 两处早退 + 读档 + 存档 + 设置标题', () {
    final String h = _compactDart(_host());
    final String settings = _compactDart(_settings());
    expect(h.contains('bool_imgDblOpen=true;'), isTrue);
    expect(h.contains('bool_imgSecondTap(Offsetglobal){'), isTrue);
    expect(h.contains('if(!_imgDblOpen)returnfalse;'), isTrue);
    expect(h.contains('if(!_imgDblOpen)return;'), isTrue);
    // 读档搬到 GlobalSettings.fromJson()（L41）。
    expect(settings.contains("b('imgDblOpen',d.imgDblOpen)"), isTrue);
    expect(settings.contains("'imgDblOpen':imgDblOpen,"), isTrue);
    expect(h.contains('a.imgDblOpen==b.imgDblOpen&&'), isTrue);
    expect(h.contains('_imgDblOpen=s.imgDblOpen;'), isTrue);
    expect(h.contains("title:constText('双击图片弹出看图窗',"), isTrue);
  });

  test('EPUB 页内图压暗：强度进 LayoutColors，开关与滑块都触发重装', () {
    final String h = _compactDart(_host());
    expect(h.contains('imageDim:_imgDim?_imgDimStrength:0)'), isTrue);
    expect(h.contains('Future<void>_applyEpubImageDim()async{'), isTrue);
    expect('unawaited(_applyEpubImageDim());'.allMatches(h).length, 2);
    final String l = _compactDart(
        File('lib/legacy/epub_engine/epub_layout.dart').readAsStringSync());
    expect(l.contains('this.imageDim=kDarkImageDim})'), isTrue);
    expect(l.contains('colors.onDarkPaper&&colors.imageDim>0'), isTrue);
    expect(l.contains('strength:colors.imageDim'), isTrue);
  });

  test('插图落点按屏幕上那本算，纸尺寸也跟着这本', () {
    final String h = _compactDart(_host());
    expect(h.contains('int_currentPageIndexForPaste(){'), isTrue);
    expect(h.contains('finalintpage=_currentPageIndexForPaste();'), isTrue);
    expect(
        h.contains('_imagePageSize(pane:pane,page:page,pdfFirst:_activePaneIsPdf)'),
        isTrue);
    expect(h.contains('boolpdfFirst=true}){'), isTrue);
  });

  test('上下键：没有 ReaderPane 时不许把键吃掉', () {
    final String h = _compactDart(_host());
    expect('_paneRef(_activePane)!=null){'.allMatches(h).length, 2);
  });
}
