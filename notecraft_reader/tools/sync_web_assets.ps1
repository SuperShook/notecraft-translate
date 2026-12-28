# 把 app/web/ 下的阅读器页资源同步到 app/assets/web/（桌面/移动端打包用）
#
# 为什么要两份：
#   app/web/         → Flutter **web** 构建会原样发布这个目录（`build/web/`）
#   app/assets/web/  → 桌面 / 移动端的 WebView 需要把同一批文件当 asset 打进包，
#                      运行时解到临时目录再用虚拟域名映射（见 reader_hybrid_main.dart）
# 两份内容必须一致，所以改完 app/web/ 就跑一下这个脚本。
#
# 用法：pwsh -File tools/sync_web_assets.ps1

$ErrorActionPreference = 'Stop'
# 本脚本在 notecraft/tools/ 下，而 web/ 与 assets/ 都在 notecraft/app/ 下
$app  = Join-Path (Split-Path -Parent $PSScriptRoot) 'app'
$src  = Join-Path $app 'web'
$dst  = Join-Path $app 'assets\web'

if (-not (Test-Path $src)) { throw "找不到源目录：$src" }

New-Item -ItemType Directory -Force -Path $dst | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $dst 'vendor\foliate') | Out-Null

foreach ($f in 'reader.html', 'reader-bridge.js') {
  Copy-Item (Join-Path $src $f) (Join-Path $dst $f) -Force
  Write-Host "  $f"
}

# foliate 内核（不含 README）
Get-ChildItem (Join-Path $src 'vendor\foliate') -File -Filter *.js | ForEach-Object {
  Copy-Item $_.FullName (Join-Path $dst 'vendor\foliate' $_.Name) -Force
  Write-Host "  vendor/foliate/$($_.Name)"
}
# foliate 的 zip 依赖
$zip = Join-Path $src 'vendor\foliate\vendor\zip.js'
if (Test-Path $zip) {
  New-Item -ItemType Directory -Force -Path (Join-Path $dst 'vendor\foliate\vendor') | Out-Null
  Copy-Item $zip (Join-Path $dst 'vendor\foliate\vendor\zip.js') -Force
  Write-Host "  vendor/foliate/vendor/zip.js"
}

$n = (Get-ChildItem $dst -Recurse -File).Count
$kb = [math]::Round((Get-ChildItem $dst -Recurse -File | Measure-Object Length -Sum).Sum / 1KB, 1)
Write-Host "已同步 $n 个文件，$kb KB → $dst"
