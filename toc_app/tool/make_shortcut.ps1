# Create (or refresh) the desktop shortcut for toc_app.exe.
#
# This file is intentionally pure ASCII. Windows PowerShell 5.1 reads a
# .ps1 without a BOM as ANSI, so a Chinese literal here would be mangled; the
# shortcut NAME is therefore read from shortcut_name.txt (UTF-8) instead.
#
# Usage: powershell -ExecutionPolicy Bypass -File tool\make_shortcut.ps1
$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$exe  = Join-Path $root 'build\windows\x64\runner\Release\toc_app.exe'
if (-not (Test-Path $exe)) {
  throw "toc_app.exe not found: $exe (run 'flutter build windows --release' first)"
}

$nameFile = Join-Path $here 'shortcut_name.txt'
if (-not (Test-Path $nameFile)) { throw "missing name file: $nameFile" }
$name = (Get-Content -Raw -Encoding UTF8 $nameFile).Trim()
if ($name.Length -eq 0) { throw "empty shortcut name in $nameFile" }

$desktop = [Environment]::GetFolderPath('Desktop')
$lnk = Join-Path $desktop ($name + '.lnk')

$wsh = New-Object -ComObject WScript.Shell
$sc = $wsh.CreateShortcut($lnk)
$sc.TargetPath = $exe
$sc.Arguments = ''
$sc.WorkingDirectory = Split-Path -Parent $exe
$sc.IconLocation = $exe + ',0'
$sc.Description = 'TOC bookmarks for PDF files'
# 1 = normal window. 7 (minimized) makes the app come up with no visible window,
# which looks exactly like "double-click does nothing".
$sc.WindowStyle = 1
$sc.Save()

$check = $wsh.CreateShortcut($lnk)
$cps = ($name.ToCharArray() | ForEach-Object { '{0:X4}' -f [int]$_ }) -join ' '

'SHORTCUT_EXISTS=' + (Test-Path $lnk)
'TARGET=' + $check.TargetPath
'ARGS=[' + $check.Arguments + ']'
'WORKDIR=' + $check.WorkingDirectory
'WINDOWSTYLE=' + $check.WindowStyle
'ICON=' + $check.IconLocation
'TARGET_EXISTS=' + (Test-Path $exe)
'NAME_CODEPOINTS=' + $cps
'LNK_PATH=' + $lnk
