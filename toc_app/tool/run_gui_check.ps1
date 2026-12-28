# Launch the release exe with the automation env vars, wait for the app's own log
# to report the step, then dump window geometry and (optionally) a screenshot.
#
# This is how the GUI is proven to work on a real 465-page book without reading
# images: the app writes what it analysed to TOC_APP_LOG, and this script keeps
# the process alive long enough for a screenshot of the same state.
#
# Usage: powershell -ExecutionPolicy Bypass -File tool\run_gui_check.ps1 -Pdf <pdf> -Mode analyze|write -Log <file> [-Shot <png>] [-Keep]
param(
  [Parameter(Mandatory = $true)][string]$Pdf,
  [ValidateSet('analyze', 'write')][string]$Mode = 'analyze',
  [Parameter(Mandatory = $true)][string]$Log,
  [string]$Shot = '',
  [int]$TimeoutSeconds = 240,
  [switch]$Keep
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$exe = Join-Path $root 'build\windows\x64\runner\Release\toc_app.exe'
if (-not (Test-Path $exe)) { throw "exe not found: $exe" }

if (Test-Path $Log) { Remove-Item -Force $Log }
$env:TOC_APP_PDF = $Pdf
$env:TOC_APP_OCR = 'B'
$env:TOC_APP_OUTLINE = 'C'
$env:TOC_APP_AUTO = $Mode
$env:TOC_APP_LOG = $Log

$marker = if ($Mode -eq 'write') { 'apply done:' } else { 'analyze done:' }
$p = Start-Process -FilePath $exe -PassThru
'STARTED_PID=' + $p.Id

$done = $false
for ($i = 0; $i -lt $TimeoutSeconds; $i++) {
  Start-Sleep -Seconds 1
  if (Test-Path $Log) {
    $text = Get-Content -Raw -Encoding UTF8 $Log
    if ($text -and $text.Contains($marker)) { $done = $true; break }
  }
  if ($p.HasExited) { break }
}
'MARKER_SEEN=' + $done
'EXITED=' + $p.HasExited
Start-Sleep -Seconds 2

& (Join-Path $here 'probe_window.ps1') -OutFile ($Log + '.window.txt')

if ($Shot -ne '') {
  & (Join-Path $here 'screenshot.ps1') -Out $Shot
}

if (-not $Keep) {
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  'STOPPED=1'
}
