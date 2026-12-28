<#
  构建桌面 demo 并部署到**工作区内**的版本目录。

  纪律（用户多次重申）：版本迭代一律留在 H:\DSH workspace 内，
  不要再往 C: 盘或 H:\_dsh 拷副本 —— 那会让「我改的」和「你打开的」变成两份。

  部署目标：H:\DSH workspace\demo\notecraft-demo
  桌面上那个「Notecraft 阅读器（演示）」快捷方式指向它。

  用法：
    pwsh -File tools/deploy_demo.ps1            # 同步网页资产 + 构建 + 部署
    pwsh -File tools/deploy_demo.ps1 -NoBuild   # 只把现有产物拷过去

  注意完整性标签：H:\DSH workspace 整棵树是 Low，改不回来（icacls 报 Access
  denied），编出的 exe 也因此是 Low 进程，写不进 %LOCALAPPDATA%。所以
  WebView2 的数据目录在 lib/reader/hybrid/web_surface_io.dart 的
  _configureEnvironment() 里被显式指到 exe 同级目录，不靠环境变量。
#>
param(
  [switch]$NoBuild,
  [string]$Target = 'H:\DSH workspace\demo\notecraft-demo'
)

$ErrorActionPreference = 'Stop'
$root = 'H:\DSH workspace\notecraft\app'
$tmp = 'H:\DSH workspace\_tmp'
foreach ($d in @($tmp, "$tmp\appdata", "$tmp\localappdata", "$tmp\pubcache", "$tmp\nuget", "$tmp\nugethttp")) {
  New-Item -ItemType Directory -Force -Path $d | Out-Null
}
$env:TEMP = $tmp; $env:TMP = $tmp
$env:APPDATA = "$tmp\appdata"; $env:LOCALAPPDATA = "$tmp\localappdata"
$env:PUB_CACHE = "$tmp\pubcache"
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:NUGET_PACKAGES = "$tmp\nuget"; $env:NUGET_HTTP_CACHE_PATH = "$tmp\nugethttp"
$env:Path = "H:\dev\flutter\bin;H:\Git\cmd;H:\wvspike\tools;" + $env:Path

if (-not $NoBuild) {
  # 网页资产是两份的：改完 app/web/ 必须同步到 app/assets/web/ 才会进安装包。
  & 'H:\DSH workspace\notecraft\tools\sync_web_assets.ps1' | Select-Object -Last 1
  Push-Location $root
  try {
    & 'H:/dev/flutter/bin/cache/dart-sdk/bin/dart.exe' 'H:/dev/flutter/bin/cache/flutter_tools.snapshot' build windows --release -t lib/hybrid_main.dart 2>&1 | Select-Object -Last 1
  } finally { Pop-Location }
}

$out = Join-Path $root 'build\windows\x64\runner\Release'
if (-not (Test-Path $out)) { throw "没有构建产物：$out" }

# 只杀这个目录里的实例 —— 用户可能同时开着别的副本，裸杀会把他的窗口关掉。
Get-Process notecraft -ErrorAction SilentlyContinue |
  Where-Object { $_.Path -eq (Join-Path $Target 'notecraft.exe') } |
  Stop-Process -Force
Start-Sleep -Milliseconds 600

New-Item -ItemType Directory -Force -Path $Target | Out-Null
Copy-Item "$out\*" $Target -Recurse -Force

$so = Get-Item (Join-Path $Target 'data\app.so')
$js = Get-Item (Join-Path $Target 'data\flutter_assets\assets\web\reader-bridge.js')
Write-Output ("部署完成 → " + $Target)
Write-Output ("  app.so            " + $so.Length + " B  " + $so.LastWriteTime)
Write-Output ("  reader-bridge.js  " + $js.Length + " B  " + $js.LastWriteTime)
