# Save a PNG screenshot of the toc_app window into .tmp.
#
# Usage: powershell -ExecutionPolicy Bypass -File tool\screenshot.ps1 -Out <png>
param(
  [Parameter(Mandatory = $true)][string]$Out,
  [string]$ProcessName = 'toc_app'
)

Add-Type -AssemblyName System.Drawing
# Own namespace (S.U): run_gui_check.ps1 may already have loaded W.U, and Add-Type
# refuses to define the same type twice in one session.
if (-not ('S.U' -as [type])) {
Add-Type -Namespace S -Name U -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT lpRect);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr hWnd);
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
'@
}

$p = Get-Process -Name $ProcessName -ErrorAction Stop | Select-Object -First 1
$h = $p.MainWindowHandle
[void][S.U]::SetForegroundWindow($h)
Start-Sleep -Milliseconds 900

$r = New-Object S.U+RECT
[void][S.U]::GetWindowRect($h, [ref]$r)
$w = $r.Right - $r.Left
$hh = $r.Bottom - $r.Top
if ($w -le 0 -or $hh -le 0) { throw 'window rect is empty' }

$bmp = New-Object System.Drawing.Bitmap $w, $hh
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($r.Left, $r.Top, 0, 0, (New-Object System.Drawing.Size($w, $hh)))
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose()
$bmp.Dispose()
'SAVED=' + $Out
'SIZE=' + $w + 'x' + $hh
