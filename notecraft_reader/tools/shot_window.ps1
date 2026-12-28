# Notecraft - screenshot the app's own window, forced to the front.
#
# ASCII only: Windows PowerShell 5.1 reads .ps1 as ANSI unless it has a BOM,
# so any non-ASCII character in here breaks the parser.
#
# Why not a full-screen capture: the app window is usually not the foreground
# window, so a full-screen shot grabs whatever else is on top. Here we locate
# the Flutter window by class + owning process, lift it to the top of the
# z-order for the duration of the capture, grab its own rect, and restore.
#
# Usage:
#   powershell -File tools/shot_window.ps1 -Process notecraft -Out "H:\...\x.png"

param(
  [string]$Process = 'notecraft',
  [string]$Out = 'H:\DSH workspace\_shots\desktop.png',
  [int]$WaitMs = 900,
  [int]$X = -1,
  [int]$Y = -1,
  [int]$W = 0,
  [int]$H = 0
)

Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class W {
  // Without this the process is DPI-virtualized: GetWindowRect returns scaled
  // coordinates while CopyFromScreen works in real pixels, and the capture
  // lands offset from the window. Must be called before any window call.
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@

[void][W]::SetProcessDPIAware()

$script:hit = [IntPtr]::Zero
$script:how = ''
$script:pids = @()
if ($Process) {
  $script:pids = @(Get-Process -Name $Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
}

$cb = [W+EnumProc]{
  param($h, $l)
  $cn = New-Object System.Text.StringBuilder 512
  [void][W]::GetClassName($h, $cn, 512)
  if ($cn.ToString() -ne 'FLUTTER_RUNNER_WIN32_WINDOW') { return $true }
  $pid2 = 0
  [void][W]::GetWindowThreadProcessId($h, [ref]$pid2)
  if ($script:pids -contains $pid2) { $script:hit = $h; $script:how = "class+pid $pid2"; return $false }
  if ($script:hit -eq [IntPtr]::Zero) { $script:hit = $h; $script:how = 'class' }
  return $true
}
[void][W]::EnumWindows($cb, [IntPtr]::Zero)

$h = $script:hit
if ($h -eq [IntPtr]::Zero) { Write-Error 'window not found'; exit 1 }

[void][W]::ShowWindow($h, 9)              # SW_RESTORE
if ($W -gt 0 -and $H -gt 0) {
  [void][W]::SetWindowPos($h, [IntPtr]::Zero, $X, $Y, $W, $H, 0x0040)   # SWP_SHOWWINDOW
}
[void][W]::SetWindowPos($h, [IntPtr](-1), 0, 0, 0, 0, 0x0003)           # HWND_TOPMOST, NOMOVE|NOSIZE
[void][W]::BringWindowToTop($h)
[void][W]::SetForegroundWindow($h)
Start-Sleep -Milliseconds $WaitMs

$r = New-Object W+RECT
[void][W]::GetWindowRect($h, [ref]$r)
$ww = $r.Right - $r.Left
$hh = $r.Bottom - $r.Top
if ($ww -le 0 -or $hh -le 0) {
  [void][W]::SetWindowPos($h, [IntPtr](-2), 0, 0, 0, 0, 0x0003)        # HWND_NOTOPMOST
  Write-Error 'invalid window rect'; exit 1
}

$dir = Split-Path -Parent $Out
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

$bmp = New-Object System.Drawing.Bitmap $ww, $hh
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size)
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()

[void][W]::SetWindowPos($h, [IntPtr](-2), 0, 0, 0, 0, 0x0003)          # HWND_NOTOPMOST

Write-Output "saved $Out  ($ww x $hh)  matched=$($script:how)  at=$($r.Left),$($r.Top)"
