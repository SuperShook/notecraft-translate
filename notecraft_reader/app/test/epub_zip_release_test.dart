// zip 释放 / 按需重开的回归测试。
//
// 目标：排完版之后整本 zip 与解压副本都不再驻留内存，但**同一张图片的字节
// 还能再读出来**（按路径重开一次，读完即弃）。判据只有 EpubBook 自己那一处
// （_zipReleased），这里只钉行为。

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/legacy/epub_engine/epub_parser.dart';

String _pick( List<String> names) {
  for (final String n in names) {
    final String lower = n.toLowerCase();
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif')) {
      return n;
    }
  }
  return names.first;
}

void main() {
  const String path = 'assets/books/real-fogg.epub';

  test('释放后按路径重开读到同一张图片字节', () {
    final EpubBook book = parseEpubFile(path);
    expect(book.sourcePath, path);
    final List<String> names =
        book.archive.files.map((dynamic f) => f.name as String).toList();
    expect(names, isNotEmpty);
    final String target = _pick(names);

    final Uint8List? before = book.readFile(target);
    expect(before, isNotNull);
    expect(before!.isNotEmpty, isTrue);

    final int released = book.releaseArchive();
    expect(released, names.length);
    expect(book.zipReleased, isTrue);
    expect(book.archive.files.length, 0);

    final Uint8List? after = book.readFile(target);
    expect(after, isNotNull);
    expect(after, equals(before));
    // 再放一次是 no-op
    expect(book.releaseArchive(), 0);
  });

  test('按字节解析的书排完也释放解压表，图仍能按需从压缩字节重开', () {
    final Uint8List source = File(path).readAsBytesSync();
    final EpubBook book = parseEpub(source);
    expect(book.sourcePath, isNull);
    final List<String> names =
        book.archive.files.map((dynamic f) => f.name as String).toList();
    final String target = _pick(names);
    final Uint8List? before = book.readFile(target);
    expect(before, isNotNull);
    expect(book.releaseArchive(), names.length);
    expect(book.zipReleased, isTrue);
    expect(book.archive.files.length, 0);
    final Uint8List? after = book.readFile(target);
    expect(after, equals(before));
    expect(book.releaseArchive(), 0);
  });

  test('打不开的路径抛 EpubParseException', () {
    expect(
      () => parseEpubFile('assets/books/does-not-exist.epub'),
      throwsA(isA<EpubParseException>()),
    );
  });
}
