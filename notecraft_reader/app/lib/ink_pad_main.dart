import 'package:flutter/material.dart';

import 'proto/ink_pad.dart';

/// 书写台入口（实验台 v4）：侧键 + tilt + band 对照。
void main() {
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: InkPadPage(),
  ));
}
