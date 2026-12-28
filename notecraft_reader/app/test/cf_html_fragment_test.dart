// CF_HTML 切片（app\lib\platform\clipboard_html_io.dart 的 cfHtmlFragment）的回归测试。
//
// 只测这一个**纯函数**：它只做「从剪贴板那一坨字节里切出 fragment」，不碰剪贴板。
// 绝不调 ClipboardHtml.read() —— 那会去开系统剪贴板（真机上就是用户此刻的剪贴板）。
//
// 这里要钉住的要害是**偏移的口径**：CF_HTML 的 StartHTML/EndHTML/StartFragment/EndFragment
// 是**字节**偏移、从第 0 字节算。凡是把剪贴板字节先 decode 成 String 再按字符下标切的写法，
// 只要内容里有中文就会切错 —— 所以夹具里专门放中文，并显式断言「按字符切会得到别的东西」。
// 另一层是三层兜底：StartFragment/EndFragment → StartHTML/EndHTML → 整坨当 HTML。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/platform/clipboard_html_io.dart';

const String kStart = '<!--StartFragment-->';
const String kEnd = '<!--EndFragment-->';

/// 造一坨 CF_HTML 字节，照 CF_HTML 1.0 的写法：头部 ASCII 字段 + 带标记的 html。
///
/// 头部用**固定 10 位**的零填字段，所以「头部有多长」可以先用占位串算出来，再填数字 ——
/// 数字位数一变，偏移就跟着变，那是自找的麻烦。
class Fixture {
  Fixture({
    required this.bytes,
    required this.html,
    required this.body,
    required this.fragStart,
    required this.fragEnd,
  });

  /// 整坨（头部 + html + 可选的尾部 NUL 填充）。
  final Uint8List bytes;

  /// 带标记的整段 html。
  final String html;

  /// 两个标记之间的正文（期望的切片结果）。
  final String body;

  /// 这两个是**字节**偏移：整坨里 body 的起止。
  final int fragStart;
  final int fragEnd;
}

Fixture makeCfHtml(
  String body, {
  String head = '',
  int nulPad = 0,
  int? badEndFragment,
}) {
  final String html =
      '<html><head>$head</head><body>$kStart$body$kEnd</body></html>';
  const String zeroHeader =
      'Version:1.0\r\nStartHTML:0000000000\r\nEndHTML:0000000000\r\n'
      'StartFragment:0000000000\r\nEndFragment:0000000000\r\n';
  const int headLen = zeroHeader.length; // 纯 ASCII：字符数 == 字节数
  final int htmlLen = utf8.encode(html).length;
  final int fragStart =
      utf8.encode('<html><head>$head</head><body>$kStart').length;
  final int fragEnd = fragStart + utf8.encode(body).length;
  String pad(int n) => n.toString().padLeft(10, '0');
  final String header = 'Version:1.0\r\n'
      'StartHTML:${pad(headLen)}\r\n'
      'EndHTML:${pad(headLen + htmlLen)}\r\n'
      'StartFragment:${pad(headLen + fragStart)}\r\n'
      'EndFragment:${pad(headLen + (badEndFragment ?? fragEnd))}\r\n';
  expect(header.length, headLen, reason: '头部长度必须是固定的，否则偏移全错');
  return Fixture(
    bytes: Uint8List.fromList(<int>[
      ...utf8.encode(header),
      ...utf8.encode(html),
      ...List<int>.filled(nulPad, 0),
    ]),
    html: html,
    body: body,
    fragStart: headLen + fragStart,
    fragEnd: headLen + fragEnd,
  );
}

void main() {
  test('有头部：按字节偏移切出两个标记之间的 body（含中文也不会切错）', () {
    const String body = '<p style="color:#f00">中文内容 &amp; more</p>';
    final Fixture f = makeCfHtml(body);

    expect(cfHtmlFragment(f.bytes), body);

    // 前提：这段内容里字节数比字符数多（每个中文 3 字节、ASCII 1 字节）——
    // 没有这个差，下面那条「按字符切会错」的断言就是空的。
    expect(utf8.encode(body).length, greaterThan(body.length));
    expect(
      f.fragEnd - f.fragStart,
      greaterThan(body.length),
      reason: '头部里记的 fragment 长度是字节数，天生比字符数大',
    );
    // 那种错法长什么样：把整坨 decode 成 String，再拿头部里的字节偏移当**字符下标**切。
    final String asChars = utf8.decode(f.bytes);
    expect(
      asChars.substring(f.fragStart, f.fragEnd),
      isNot(body),
      reason: '按字符下标切会多拖进来尾巴上的字符 —— 这条用例就是抓它的',
    );
  });
  test('片段标记前面也有中文时（head 里有标题），起点同样必须按字节算', () {
    const String body = '<p>甲</p>';
    final Fixture f = makeCfHtml(body, head: '<title>中文标题</title>');

    expect(cfHtmlFragment(f.bytes), body);
    // 这一次连「起点」都带中文了：char 下标会从片段中间开始切。
    final String asChars = utf8.decode(f.bytes);
    expect(asChars.substring(f.fragStart, f.fragEnd), isNot(body));
    expect(asChars.indexOf(kStart) + kStart.length, lessThan(f.fragStart));
  });

  test('三层兜底：StartFragment/EndFragment 坏掉就用 StartHTML/EndHTML', () {
    const String body = '<p>中文</p>';
    // EndFragment 超出整坨长度 —— 越界的值必须整条弃用，而不是硬切。
    final Fixture bad = makeCfHtml(body, badEndFragment: 999999);
    expect(cfHtmlFragment(bad.bytes), bad.html);
    expect(cfHtmlFragment(bad.bytes), contains(kStart), reason: '退到 HTML 段就带上标记了');
    // 没有头部的整坨（老 WinForms 连头部都不写）：原样返回。
    expect(cfHtmlFragment(utf8.encode(bad.html)), bad.html);
    // 连标记都没有的裸 HTML 也一样。
    expect(cfHtmlFragment(utf8.encode('<p>甲</p>')), '<p>甲</p>');
  });

  test('尾部 NUL 填充不影响结果；全 NUL / 空字节返回 null', () {
    const String body = '<b>粗</b>';
    final Fixture plain = makeCfHtml(body);
    final Fixture padded = makeCfHtml(body, nulPad: 4);
    expect(cfHtmlFragment(padded.bytes), body);
    expect(cfHtmlFragment(padded.bytes), cfHtmlFragment(plain.bytes));
    // 没有头部时，尾部 NUL 不许漏进结果里。
    expect(cfHtmlFragment(utf8.encode('<p>甲</p>\u0000\u0000')), '<p>甲</p>');
    expect(cfHtmlFragment(Uint8List.fromList(<int>[0, 0, 0])), isNull);
    expect(cfHtmlFragment(Uint8List.fromList(<int>[])), isNull);
  });
}
