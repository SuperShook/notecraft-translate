import 'package:flutter/material.dart';

import 'proto/brush_lab.dart' as lab;
import 'proto/ink_pad.dart' as pad;

/// 笔迹实验台入口：一个窗口两个页签。
///
/// 早先 brush_lab 与 ink_pad 是两条独立入口、两个 exe，用户要在两个程序之间
/// 来回切才能对照（m01238 第 1 问）。现在合成一个壳：
/// - 笔刷对照：A 轮廓 / B 纹理 / C 印章 三引擎五支笔横排对比
/// - 书写台：上半区轮廓、下半区 band，带侧键橡皮与 tilt 仪表
///
/// 两个页面各自自带 Scaffold，壳不能再套 AppBar（会双标题栏）。
void main() => runApp(const _LabApp());

class _LabApp extends StatelessWidget {
  const _LabApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF6E9BD1),
      ),
      home: const _LabShell(),
    );
  }
}

class _LabShell extends StatefulWidget {
  const _LabShell();

  @override
  State<_LabShell> createState() => _LabShellState();
}

class _LabShellState extends State<_LabShell> {
  // IndexedStack 会同时 build 两个页面：改窗口大小时两页都要参与布局，
  // 而笔刷对照页的网格布局对这种连续重排很敏感（压测第 31 次必然崩在
  // flutter_windows.dll+0x3c1ca）。只 build 当前页就稳了（见 _lab 压测记录）。
  int _tab = 1;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _tab == 0 ? const lab.BrushLabPage() : const pad.InkPadPage(),
      bottomNavigationBar: NavigationBar(
        height: 56,
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() => _tab = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.brush_outlined),
            selectedIcon: Icon(Icons.brush),
            label: '笔刷对照',
          ),
          NavigationDestination(
            icon: Icon(Icons.edit_outlined),
            selectedIcon: Icon(Icons.edit),
            label: '书写台',
          ),
        ],
      ),
    );
  }
}
