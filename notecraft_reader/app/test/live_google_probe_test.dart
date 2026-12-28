@Tags(<String>['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/lookup/lookup_models.dart';
import 'package:notecraft/reader/lookup/providers/online_providers.dart';

Future<Object?> getJson(Uri uri) async {
  final HttpClient c = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);
  c.findProxy = (Uri _) => 'PROXY 127.0.0.1:7897';
  try {
    final req = await c.getUrl(uri);
    req.headers.set('User-Agent', 'notecraft-reader');
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    // ignore: avoid_print
    print('HTTP ${res.statusCode} len=${body.length}');
    if (res.statusCode != 200) return null;
    return jsonDecode(body);
  } finally {
    c.close(force: true);
  }
}

void main() {
  test('真实 Google：短句 / 多行 / 长列表', () async {
    final GoogleTranslateProvider p = GoogleTranslateProvider(getJson);
    final List<String> cases = <String>[
      'Countries \nand Concepts',
      'Publisher: Charlyce Jones-Owen\nProject Manager: Rob DeGeorge\n'
          'Editorial Assistant: Maureen Diana\nOperations Specialist: Mary Ann Gloriande\n'
          'Digital Studio Project Manager: Tina Gagliostro\n'
          'Permissions Project Manager: Peggy Davis\n'
          'Project Coordination, Text Design, and Electronic Page Makeup: Integra Software Services Pvt., Ltd\n'
          'Cover Design: Lumina Datamatics, Inc.\nCover Image: Michael G. Roskin',
    ];
    for (final String t in cases) {
      final LookupResult r = await p.lookup(t);
      final String out = r.isEmpty ? '' : r.entries.first.translation;
      // ignore: avoid_print
      print('CASE len=${t.length} empty=${r.isEmpty} err="${r.error}" '
          'echo=${out == t} out=${jsonEncode(out)}');
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
