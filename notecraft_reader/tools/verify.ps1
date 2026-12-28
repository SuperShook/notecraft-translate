#Requires -Version 5.1
# Notecraft verification gate -- one command instead of five.
#
#   analyze  ->  test  ->  build web  ->  serve build/web on a PRIVATE port
#            ->  screenshot batch  ->  one compact report
#
# Why this file exists: the manual loop (analyze, test, build, start a server,
# run the batch, crop screenshots) cost ~2 minutes of wall time and five tool
# round-trips per change. This does it in one call and prints five lines.
#
# Two things it fixes that used to bite every single time:
#   * the screenshot batch defaulted to http://127.0.0.1:8131, so when another
#     build (e.g. build/web-reader) was sitting on that port the batch silently
#     captured somebody else's app. Here the server is started by this script
#     on a free port in 8141..8160 and the batch is pointed at it explicitly.
#   * the headless browser is started if 9333 is not already listening.
#
# ASCII-ONLY ON PURPOSE. Windows PowerShell 5.1 decodes .ps1 as ANSI (codepage
# 936 on this box) unless the file carries a UTF-8 BOM, and one mangled
# multi-byte sequence can swallow a quote and break the parser. Do not add
# non-ASCII characters to this file -- put human text in the -Note parameter.
#
# Usage
#   verify.ps1                        full gate, desktop screenshots
#   verify.ps1 -LogicOnly             analyze + test only
#   verify.ps1 -SkipBuild             reuse build/web as-is
#   verify.ps1 -SkipShots             no screenshots (analyze/test/build only)
#   verify.ps1 -Shots all             include the paused tablet/phone frames
#   verify.ps1 -ShotsOut <dir>        where the PNGs go (default _shots\latest)
#   verify.ps1 -Warm                  leave the server + browser running after
#
# Exit code 0 = all green, 1 = at least one step failed.

[CmdletBinding()]
param(
  [switch]$SkipAnalyze,
  [switch]$SkipTest,
  [switch]$SkipBuild,
  [switch]$SkipShots,
  [switch]$LogicOnly,
  [switch]$Warm,
  [string]$ShotsOut = 'H:\DSH workspace\_shots\latest',
  [string]$Shots = 'desk',
  [int]$WaitMs = 2600
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

if ($LogicOnly) { $SkipBuild = $true; $SkipShots = $true }

$root    = 'H:\DSH workspace'
$app     = Join-Path $root 'notecraft\app'
$tools   = Join-Path $root 'notecraft\tools'
$webDir  = Join-Path $app 'build\web'
$flutter = 'H:\dev\flutter\bin\flutter.bat'
$dartExe = 'H:\dev\flutter\bin\cache\dart-sdk\bin\dart.exe'
$python  = 'C:\Python315\python.exe'
$chrome  = 'H:\CentBrowser\Application\chrome.exe'
# must stay space-free: Start-Process splits -ArgumentList on spaces, and
# chrome exits immediately if --user-data-dir points at a path it cannot make.
$chromeProfile = 'H:\DSHWOR~1\CB-R4~1'

$env:TEMP = Join-Path $root '_build\tmp'
$env:TMP  = $env:TEMP
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null

$sw    = [System.Diagnostics.Stopwatch]::StartNew()
$fails = New-Object 'System.Collections.Generic.List[string]'
function Say([string]$m) { Write-Host (('{0,6:N1}s  {1}') -f $sw.Elapsed.TotalSeconds, $m) }
function Bad([string]$m) { $fails.Add($m); Say ('FAIL  ' + $m) }
function Ok ([string]$m) { Say ('ok    ' + $m) }

function Test-Port([int]$p) {
  $c = New-Object System.Net.Sockets.TcpClient
  try { $c.Connect('127.0.0.1', $p); return $true } catch { return $false } finally { $c.Dispose() }
}
function Get-FreePort([int]$from, [int]$to) {
  foreach ($p in $from..$to) { if (-not (Test-Port $p)) { return $p } }
  return 0
}
function Wait-Port([int]$p, [int]$ms) {
  for ($i = 0; $i -lt [int]($ms / 150); $i++) {
    if (Test-Port $p) { return $true }
    Start-Sleep -Milliseconds 150
  }
  return $false
}

Write-Host '=== Notecraft verify ==='

# -- 1. analyze ---------------------------------------------------------------
if (-not $SkipAnalyze) {
  Push-Location $app
  $out = (& $dartExe analyze lib test 2>&1 | Out-String)
  Pop-Location
  if ($out -match 'No issues found!') {
    Ok 'analyze'
  } else {
    Bad 'analyze'
    $out -split "`r?`n" | Where-Object { $_ -match '\b(error|warning)\b' } |
      Select-Object -First 15 | ForEach-Object { Write-Host ('        ' + $_.Trim()) }
  }
}

# -- 2. test ------------------------------------------------------------------
if (-not $SkipTest) {
  Push-Location $app
  $out = (& $flutter test 2>&1 | Out-String)
  Pop-Location
  if ($out -match 'All tests passed!') {
    # flutter test ends with "00:12 +108: All tests passed!" -- the first +N in
    # the stream is the startup progress line "00:00 +0", so anchor on the tail.
    $m2 = [regex]::Match($out, '\+(\d+)\s*:\s*All tests passed!')
    $n = if ($m2.Success) { $m2.Groups[1].Value } else { '?' }
    Ok ("test  passed $n")
  } else {
    Bad 'test'
    $out -split "`r?`n" | Where-Object { $_ -match '^\s*\d+:\d+|Expected|Actual|failed' } |
      Select-Object -First 20 | ForEach-Object { Write-Host ('        ' + $_.Trim()) }
  }
}

# -- 3. build web -------------------------------------------------------------
# ~50s, so skip it when nothing under lib/ has changed since the last build.
if (-not $SkipBuild) {
  $stale = $false
  if (-not (Test-Path (Join-Path $webDir 'main.dart.js'))) {
    $stale = $true
  } else {
    $built = (Get-Item (Join-Path $webDir 'main.dart.js')).LastWriteTime
    $newest = Get-ChildItem -Path (Join-Path $app 'lib') -Recurse -File -Filter *.dart |
      Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($newest -and $newest.LastWriteTime -gt $built) { $stale = $true }
  }
  if (-not $stale) {
    Ok 'build web  skipped (build/web is newer than lib/)'
  } else {
    Push-Location $app
    $out = (& $flutter build web --release 2>&1 | Out-String)
    Pop-Location
    if ($out -match 'Built build') { Ok 'build web' }
    else {
      Bad 'build web'
      $out -split "`r?`n" | Where-Object { $_ -match 'Error|error|failed' } |
        Select-Object -First 15 | ForEach-Object { Write-Host ('        ' + $_.Trim()) }
    }
  }
}

# -- 4. serve + shoot ---------------------------------------------------------
$srv = $null
if (-not $SkipShots) {
  $port = Get-FreePort 8141 8160
  if ($port -eq 0) {
    Bad 'no free port in 8141..8160'
  } else {
    $srv = Start-Process -FilePath $python `
      -ArgumentList @('-m', 'http.server', "$port", '--bind', '127.0.0.1') `
      -WorkingDirectory $webDir -PassThru -WindowStyle Hidden
    if (-not (Wait-Port $port 8000)) {
      Bad "http server did not come up on $port"
    } else {
      $cdp = 9333
      $startedChrome = $false
      if (-not (Test-Port $cdp)) {
        Start-Process -FilePath $chrome -ArgumentList @(
          '--headless=new', "--remote-debugging-port=$cdp",
          "--user-data-dir=$chromeProfile", '--no-new-first-run',
          '--window-size=1600,1000', 'about:blank'
        ) -WindowStyle Hidden | Out-Null
        $startedChrome = $true
        if (-not (Wait-Port $cdp 20000)) { Bad "CDP $cdp did not come up" }
      }
      if (Test-Port $cdp) {
        New-Item -ItemType Directory -Force -Path $ShotsOut | Out-Null
        $env:SHOT_WAIT_MS = "$WaitMs"
        $bargs = @((Join-Path $tools 'cdp_batch4.mjs'), "$cdp", $ShotsOut, "http://127.0.0.1:$port")
        if ($Shots -eq 'all') { $bargs += 'all' }
        $out = (& node @bargs 2>&1 | Out-String)
        # Parse the ASCII SUMMARY line, not the human-readable Chinese one:
        # PowerShell decodes a child process's output with the console codepage,
        # so the Chinese summary can arrive mangled while this line never does.
        $m = [regex]::Match($out, 'SUMMARY ok=(\d+)/(\d+) unique=(\d+)/(\d+) errors=(\d+)')
        if (-not $m.Success) {
          Bad 'shots: no SUMMARY line from cdp_batch4.mjs'
          ($out -split "`r?`n" | Select-Object -Last 12) |
            ForEach-Object { Write-Host ('        ' + $_.Trim()) }
        } else {
          $okN = $m.Groups[1].Value; $okT = $m.Groups[2].Value
          $uqN = $m.Groups[3].Value; $uqT = $m.Groups[4].Value
          $erN = $m.Groups[5].Value
          if ($okN -eq $okT -and $uqN -eq $uqT -and $erN -eq '0') {
            Ok ("shots  ok $okN/$okT  unique $uqN/$uqT  -> $ShotsOut")
          } else {
            Bad "shots  ok $okN/$okT  unique $uqN/$uqT  errors $erN"
            ($out -split "`r?`n" | Where-Object { $_ -match '^\s*(\[|\u26a0)' } | Select-Object -First 10) |
              ForEach-Object { Write-Host ('        ' + $_.Trim()) }
          }
        }
        if ($startedChrome -and -not $Warm) {
          Get-Process -Name chrome -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -and $_.Path.StartsWith('H:\CentBrowser') } |
            Stop-Process -Force -ErrorAction SilentlyContinue
        }
      }
    }
  }
}

if ($srv -and -not $Warm) {
  Get-Process -Id $srv.Id -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

# -- report -------------------------------------------------------------------
Write-Host ''
if ($fails.Count -eq 0) {
  Say ('GREEN  (' + [int]$sw.Elapsed.TotalSeconds + 's)')
  exit 0
} else {
  Say ('RED  ' + ($fails -join '; ') + '  (' + [int]$sw.Elapsed.TotalSeconds + 's)')
  exit 1
}
