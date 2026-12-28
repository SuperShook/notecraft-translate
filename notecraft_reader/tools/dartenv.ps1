# Notecraft · 在 DSH 沙箱里跑 Dart / Flutter 的环境前缀
#
# 为什么需要这个文件：dart 的遥测（unified_analytics）会往
#   %APPDATA%\.dart-tool\dart-flutter-telemetry-session.json
# 写文件并改它的 mtime。沙箱只允许写工作区，于是这一步被拒绝 —— 而 dart 的
# 遥测是在命令**真正开始干活之前**跑的，异常直接把整个命令带崩（`dart run`
# 打印完栈就退出，`dart analyze` / `flutter build` 则是静默卡死）。
# 症状：命令不报错也不输出，永远不结束。
#
# 修法：把 APPDATA / LOCALAPPDATA / TEMP / PUB_CACHE 全部指到工作区内。
# 这不是绕过沙箱，是给 dart 一个它有权写的 home。
#
# 用法（在同一个 pwsh 调用里先 dot-source 再干活）：
#   . 'H:\DSH workspace\notecraft\tools\dartenv.ps1'
#   cd 'H:\DSH workspace\notecraft\app'
#   flutter analyze lib

$env:DSH_ROOT = 'H:\DSH workspace'
$env:DSH_TMP = Join-Path $env:DSH_ROOT '_tmp'

foreach ($d in @($env:DSH_TMP, (Join-Path $env:DSH_TMP 'appdata'), (Join-Path $env:DSH_TMP 'pubcache'))) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
}

$env:TEMP = $env:DSH_TMP
$env:TMP = $env:DSH_TMP
$env:APPDATA = Join-Path $env:DSH_TMP 'appdata'
$env:LOCALAPPDATA = Join-Path $env:DSH_TMP 'appdata'
$env:PUB_CACHE = Join-Path $env:DSH_TMP 'pubcache'

# 国内镜像（CONTEXT.md §5）
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'

$env:Path = "H:\dev\flutter\bin;H:\Git\cmd;$env:Path"
