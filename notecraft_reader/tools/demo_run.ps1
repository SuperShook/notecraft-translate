param(
  [string]$Exe = 'C:\notecraft-demo\notecraft.exe',
  [string]$Out = 'H:\DSH workspace\_shots\demo\shot.png',
  [int]$WaitMs = 30000,
  [int]$Shots = 1,
  [string]$EnvJson = '{}',
  [string]$Tag = 'run'
)

Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class W2 {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
'@

foreach ($kv in (ConvertFrom-Json $EnvJson).PSObject.Properties) {
  Set-Item -Path "Env:$($kv.Name)" -Value ([string]$kv.Value)
}

$logDir = 'H:\DSH workspace\_build\demo-logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$outLog = Join-Path $logDir "$Tag.out.log"
$errLog = Join-Path $logDir "$Tag.err.log"

$p = Start-Process -FilePath $Exe -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
Start-Sleep -Milliseconds $WaitMs

$h = $p.MainWindowHandle
if ($h -eq [IntPtr]::Zero) { $p.Refresh(); $h = $p.MainWindowHandle }
if ($h -eq [IntPtr]::Zero) { Write-Error 'no main window'; exit 1 }

[void][W2]::ShowWindow($h, 9)
[void][W2]::SetWindowPos($h, [IntPtr]::new(-1), 0, 0, 0, 0, 0x0003)
[void][W2]::SetForegroundWindow($h)
Start-Sleep -Milliseconds 1200

$r = New-Object W2+RECT
[void][W2]::GetWindowRect($h, [ref]$r)
$scale = 1.5
$l = [Math]::Max(0, [int]($r.Left * $scale)); $t = [Math]::Max(0, [int]($r.Top * $scale))
$w = [int](($r.Right - $r.Left) * $scale); $ht = [int](($r.Bottom - $r.Top) * $scale)

$dir = Split-Path -Parent $Out
New-Item -ItemType Directory -Force -Path $dir | Out-Null
for ($i = 1; $i -le $Shots; $i++) {
  $path = if ($Shots -eq 1) { $Out } else { Join-Path $dir (('{0}-{1:d2}.png' -f [IO.Path]::GetFileNameWithoutExtension($Out), $i)) }
  $bmp = New-Object System.Drawing.Bitmap($w, $ht)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($l, $t, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $bmp.Dispose()
  "{0} -> {1} ({2} bytes)" -f $i, $path, (Get-Item $path).Length
  if ($i -lt $Shots) { Start-Sleep -Seconds 3 }
}

"pid=$($p.Id)"
"--- stdout (tail 40) ---"
if (Test-Path $outLog) { Get-Content $outLog -Tail 40 }
"--- stderr (tail 15) ---"
if (Test-Path $errLog) { Get-Content $errLog -Tail 15 }
