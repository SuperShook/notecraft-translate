param(
  [string]$Exe = 'C:\notecraft-demo\notecraft.exe',
  [string]$Out = 'H:\DSH workspace\_shots\demo\shot.png',
  [int]$WaitMs = 9000,
  [string]$EnvJson = '{}'
)

Add-Type -AssemblyName System.Drawing

Add-Type @'
using System;
using System.Runtime.InteropServices;
public class W {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  public struct RECT { public int Left, Top, Right, Bottom; }
}
'@

# 环境变量：把 JSON 里的键值设进当前进程，供 Start-Process 继承
$vars = ConvertFrom-Json $EnvJson
foreach ($p in $vars.PSObject.Properties) {
  Set-Item -Path "Env:$($p.Name)" -Value ([string]$p.Value)
}

$p = Start-Process -FilePath $Exe -PassThru
Start-Sleep -Milliseconds $WaitMs

$h = $p.MainWindowHandle
if ($h -eq [IntPtr]::Zero) { $p.Refresh(); $h = $p.MainWindowHandle }
if ($h -eq [IntPtr]::Zero) { Write-Error 'no main window'; exit 1 }

[void][W]::ShowWindow($h, 9)
[void][W]::SetWindowPos($h, [IntPtr]::new(-1), 0, 0, 0, 0, 0x0003)  # TOPMOST, NOMOVE|NOSIZE
[void][W]::SetForegroundWindow($h)
Start-Sleep -Milliseconds 1200

$r = New-Object W+RECT
[void][W]::GetWindowRect($h, [ref]$r)
$scale = 1.5   # 屏幕 2560x1440 @150%，进程 DPI-unaware → GetWindowRect 是逻辑像素
$l = [int]($r.Left * $scale); $t = [int]($r.Top * $scale)
$w = [int](($r.Right - $r.Left) * $scale); $ht = [int](($r.Bottom - $r.Top) * $scale)
$l = [Math]::Max(0, $l); $t = [Math]::Max(0, $t)

$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($l, $t, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()

# 采样：非白像素比例 + 几个关键点
$bmp2 = New-Object System.Drawing.Bitmap($Out)
$nonwhite = 0; $total = 0
for ($y = 0; $y -lt $ht; $y += 12) {
  for ($x = 0; $x -lt $w; $x += 12) {
    $c = $bmp2.GetPixel($x, $y); $total++
    if ($c.R -lt 245 -or $c.G -lt 245 -or $c.B -lt 245) { $nonwhite++ }
  }
}
"pid=$($p.Id) rect=$l,$t ${w}x${ht} file=$Out"
"nonwhite=$nonwhite/$total"
$bmp2.Dispose()
