import 'dart:io' show Platform;

import 'package:flutter/material.dart';

/// 诊断用最小入口：同一个 runner、同一组插件，只渲染一个文本。
/// 文字从环境变量 PROBE_TEXT 读，方便在不重新构建的情况下对比 ASCII / 中文。
void main() {
  final String t = Platform.environment['PROBE_TEXT'] ?? 'probe ascii text';
  runApp(MaterialApp(home: Scaffold(body: Center(child: Text(t)))));
}
