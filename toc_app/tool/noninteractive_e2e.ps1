# Non-interactive (batch) acceptance for toc_app.exe.
#
# Why a real process: showDialog() is a Flutter overlay painted inside the same
# native window, so a widget test cannot prove 'nothing pops up on the user screen'.
# The decisive evidence is behavioural contrast:
#   non-interactive  -> the run reaches its end and exits on its own
#   interactive      -> the same scenario stays blocked on the confirm dialog
#
# Scenarios
#   a/b  NONINTERACTIVE=1 + AUTO=quick, output file already exists
#        -> must not ask, must not overwrite (sha256 unchanged),
#           writes to <stem>-<pid>.pdf, exits with its own exit code
#   c    OCR=C (askIfTextLayer) + AUTO=analyze on a book with a text layer
#        -> must auto-pick A, log it, and exit
#   d    same as a/b but NONINTERACTIVE=0
#        -> must still ask: still running after WaitSeconds, killed here
#
# Usage: powershell -ExecutionPolicy Bypass -File tool\noninteractive_e2e.ps1
param(
  [string]$Root = '',
  [string]$Pdf = '',
  [string]$PdfWithText = '',
  [int]$WaitSeconds = 900,
  [int]$HangSeconds = 45
)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$exe = Join-Path $Root 'toc_app\build\windows\x64\runner\Release\toc_app.exe'
if (-not (Test-Path $exe)) { throw "exe not found: $exe (run flutter build windows --release first)" }
if (-not $PdfWithText) { $PdfWithText = Join-Path $Root '.tmp\e2e_book3\book3_no_outline.pdf' }
if (-not $Pdf) { $Pdf = $PdfWithText }
$work = Join-Path $Root '.tmp\noninteractive\out'
$temp = Join-Path $Root '.tmp\apptemp'
New-Item -ItemType Directory -Force -Path $work, $temp | Out-Null

$failures = 0
$started = New-Object 'System.Collections.Generic.List[int]'
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
  if ($Ok) { Write-Host "PASS  $Name  $Detail" } else { $script:failures++; Write-Host "FAIL  $Name  $Detail" }
}

function Invoke-App {
  param([hashtable]$Env, [int]$Seconds)
  foreach ($k in $Env.Keys) { Set-Item -Path "Env:$k" -Value $Env[$k] }
  $p = Start-Process -FilePath $exe -PassThru -WorkingDirectory $Root
  $script:started.Add($p.Id)
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $titles = New-Object 'System.Collections.Generic.HashSet[string]'
  while (-not $p.HasExited -and $sw.Elapsed.TotalSeconds -lt $Seconds) {
    $t = ''
    try { $t = (Get-Process -Id $p.Id -ErrorAction SilentlyContinue).MainWindowTitle } catch { }
    if ($null -eq $t) { $t = '' }
    [void]$titles.Add($t)
    Start-Sleep -Milliseconds 300
  }
  $hung = -not $p.HasExited
  if ($hung) { $p.Kill(); $p.WaitForExit() } else { $p.WaitForExit() }
  return [pscustomobject]@{
    Pid = $p.Id
    Hung = $hung
    ExitCode = $(if ($hung) { -1 } else { $p.ExitCode })
    ElapsedSec = [int]$sw.Elapsed.TotalSeconds
    Titles = $titles
  }
}

function Read-Log([string]$Path) { if (Test-Path $Path) { return Get-Content -Path $Path } else { return @() } }

# ---------------------------------------------------------------- a + b
$out = Join-Path $work 'e2e_bookmarked.pdf'
$log = Join-Path $work 'a.log'
Get-ChildItem (Join-Path $work 'e2e_bookmarked*.pdf') -ErrorAction SilentlyContinue | Remove-Item -Force
Remove-Item $log -ErrorAction SilentlyContinue
Set-Content -Path $out -Value 'PRE-EXISTING OUTPUT (must not be touched)'
$before = (Get-FileHash $out -Algorithm SHA256).Hash
$r = Invoke-App -Seconds $WaitSeconds -Env @{
  TMP = $temp; TEMP = $temp
  TOC_APP_PDF = $Pdf; TOC_APP_OUT = $out
  TOC_APP_AUTO = 'quick'; TOC_APP_NONINTERACTIVE = '1'
  TOC_APP_QUICK_DPI = '100'; TOC_APP_LOG = $log
}
$lines = Read-Log $log
$unique = @(Get-ChildItem (Join-Path $work 'e2e_bookmarked-*.pdf') -ErrorAction SilentlyContinue)
$after = (Get-FileHash $out -Algorithm SHA256).Hash
Check 'a: exits on its own (no modal hang)' (-not $r.Hung) "pid=$($r.Pid) exit=$($r.ExitCode) sec=$($r.ElapsedSec)"
Check 'a: exit code 0' ($r.ExitCode -eq 0)
Check 'a: log says overwrite confirm was skipped' ([bool]($lines | Where-Object { $_ -like '*overwriteConfirm=skipped*' }))
Check 'a: log tells the real output path' ([bool]($lines | Where-Object { $_ -like '*out=*' -and $_ -like '*e2e_bookmarked-*' }))
Check 'a: no dialog-looking window title' ([bool](-not (@($r.Titles) | Where-Object { $_ -match 'exists|overwrite|confirm|dialog' }))) "titles=[$((@($r.Titles)) -join '|')]"
Check 'b: existing file untouched (sha256)' ($before -eq $after)
Check 'b: unique output exists' ($unique.Count -ge 1) "$((@($unique | ForEach-Object { $_.Name })) -join ',') size=$((@($unique | ForEach-Object { $_.Length })) -join ',')"

# ---------------------------------------------------------------- c
$logC = Join-Path $work 'c.log'
Remove-Item $logC -ErrorAction SilentlyContinue
$rc = Invoke-App -Seconds $WaitSeconds -Env @{
  TMP = $temp; TEMP = $temp
  TOC_APP_PDF = $PdfWithText; TOC_APP_OUT = (Join-Path $work 'c_out.pdf')
  TOC_APP_AUTO = 'analyze'; TOC_APP_OCR = 'C'
  TOC_APP_NONINTERACTIVE = '1'; TOC_APP_LOG = $logC
}
$linesC = Read-Log $logC
Check 'c: exits on its own (no pendingQuestion hang)' (-not $rc.Hung) "pid=$($rc.Pid) exit=$($rc.ExitCode) sec=$($rc.ElapsedSec)"
Check 'c: log records the automatic choice' ([bool]($linesC | Where-Object { $_ -like '*autoPick=A*' }))
Check 'c: analysis completed' ([bool]($linesC | Where-Object { $_ -like '*analyze done*' }))

# ---------------------------------------------------------------- d
$outD = Join-Path $work 'd_out.pdf'
$logD = Join-Path $work 'd.log'
Get-ChildItem (Join-Path $work 'd_out*.pdf') -ErrorAction SilentlyContinue | Remove-Item -Force
Remove-Item $logD -ErrorAction SilentlyContinue
Set-Content -Path $outD -Value 'PRE-EXISTING OUTPUT (must not be touched)'
$beforeD = (Get-FileHash $outD -Algorithm SHA256).Hash
$rd = Invoke-App -Seconds $HangSeconds -Env @{
  TMP = $temp; TEMP = $temp
  TOC_APP_PDF = $Pdf; TOC_APP_OUT = $outD
  TOC_APP_AUTO = 'quick'; TOC_APP_NONINTERACTIVE = '0'; TOC_APP_LOG = $logD
}
$linesD = Read-Log $logD
Check 'd: interactive still asks (blocked, killed here)' $rd.Hung "waited=$($rd.ElapsedSec)s"
Check 'd: it never got past the confirm dialog' (-not [bool]($linesD | Where-Object { $_ -like 'quick start:*' }))
Check 'd: existing file untouched' (((Get-FileHash $outD -Algorithm SHA256).Hash) -eq $beforeD)

# ---------------------------------------------------------------- leftovers
$left = @(Get-CimInstance Win32_Process -Filter "Name='toc_app.exe'" -ErrorAction SilentlyContinue | Where-Object { $started -contains $_.ProcessId })
Check 'no leftover toc_app.exe from this script' ($left.Count -eq 0) "started=[$($started -join ',')] leftover=[$((@($left | ForEach-Object { $_.ProcessId })) -join ',')]"

foreach ($k in 'TOC_APP_PDF','TOC_APP_OUT','TOC_APP_AUTO','TOC_APP_NONINTERACTIVE','TOC_APP_OCR','TOC_APP_LOG','TOC_APP_QUICK_DPI','TOC_APP_EXIT') {
  Remove-Item "Env:$k" -ErrorAction SilentlyContinue
}
if ($failures -gt 0) { Write-Host "$failures check(s) FAILED"; exit 1 }
Write-Host 'all non-interactive acceptance checks passed'
exit 0
