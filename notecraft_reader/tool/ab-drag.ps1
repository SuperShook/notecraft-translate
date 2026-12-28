param([string]$Exe,[string]$EnvPairs,[string]$LogDir,[int]$Drags=3,[int]$WaitSec=20)
$ErrorActionPreference='Continue'
Get-Process -Name notecraft -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*notecraft-reader*' } | Stop-Process -Force
Start-Sleep -Milliseconds 600
if (Test-Path $LogDir) { Remove-Item -Recurse -Force $LogDir -ErrorAction SilentlyContinue }
foreach ($p in $EnvPairs.Split(';')) { if ($p) { $kv=$p.Split('=',2); Set-Item -Path ('Env:' + $kv[0]) -Value $kv[1] } }
$env:NC_LOG='1'
$proc = Start-Process -FilePath $Exe -PassThru
Start-Sleep -Seconds $WaitSec
Add-Type -AssemblyName System.Windows.Forms
$src=@'
using System;
using System.Runtime.InteropServices;
public class D3 {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L,T,R,B; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X,Y; }
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
}
'@
Add-Type -TypeDefinition $src
[void][D3]::SetProcessDPIAware()
$p = Get-Process -Id $proc.Id
$h = $p.MainWindowHandle
[void][D3]::ShowWindow($h,3); [void][D3]::SetForegroundWindow($h)
Start-Sleep -Milliseconds 900
$r = New-Object D3+RECT; [void][D3]::GetClientRect($h,[ref]$r)
$pt = New-Object D3+POINT; [void][D3]::ClientToScreen($h,[ref]$pt)
$w = $r.R - $r.L; $ht = $r.B - $r.T
$cx = $pt.X + [int]($w*0.05); $cy = $pt.Y + [int]($ht*0.55)
for ($d=0; $d -lt $Drags; $d++) {
  [void][D3]::SetCursorPos($cx,$cy); Start-Sleep -Milliseconds 200
  [void][D3]::mouse_event(0x0002,0,0,0,[IntPtr]::Zero)
  for ($i=1; $i -le 12; $i++) { Start-Sleep -Milliseconds 10; [void][D3]::SetCursorPos($cx, $cy - (24*$i)) }
  Start-Sleep -Milliseconds 10
  [void][D3]::mouse_event(0x0004,0,0,0,[IntPtr]::Zero)
  Start-Sleep -Milliseconds 1800
}
Start-Sleep -Milliseconds 400
Stop-Process -Id $proc.Id -Force
Write-Output 'done'