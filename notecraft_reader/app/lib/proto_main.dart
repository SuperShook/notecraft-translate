import 'package:flutter/material.dart';

import 'proto/proto_shell.dart';

/// 原型入口。与正式入口分开，`flutter run -t lib/proto_main.dart` 单独跑。
///
/// 为什么单独一个入口而不是塞进 main.dart：原型期的东西要能整块删掉，
/// 塞进正式入口会让删除变成一次外科手术。
void main() {
  runApp(const _App());
}

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'notecraft proto',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const ProtoShell(),
    );
  }
}