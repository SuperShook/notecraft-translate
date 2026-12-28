import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:notecraft/reader/settings/global_settings.dart';

void main() {
  test('OCR 后端默认 cpu；gpu 往返保留；非法值回落 cpu', () {
    expect(const GlobalSettings().ocrBackend, 'cpu');
    final GlobalSettings g = GlobalSettings.fromJson(jsonDecode(jsonEncode(const GlobalSettings(ocrBackend: 'gpu').toJson())) as Map<String, Object?>);
    expect(g.ocrBackend, 'gpu');
    final GlobalSettings bad = GlobalSettings.fromJson(<String, Object?>{'ocrBackend': 'weird'});
    expect(bad.ocrBackend, 'cpu');
    final GlobalSettings c = GlobalSettings.fromJson(<String, Object?>{});
    expect(c.ocrBackend, 'cpu');
  });
}
