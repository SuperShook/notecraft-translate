# Print the live window title / geometry of a running toc_app, ASCII-safe.
#
# The title is Chinese; a GBK console would garble it, so stdout carries the
# title as UTF-16 code points (the machine-checkable form) while the same report
# is also written to a UTF-8 file with the literal title, for human reading.
#
# Usage: powershell -ExecutionPolicy Bypass -File tool\probe_window.ps1 [-OutFile x.txt]
param(
  [string]$ProcessName = 'toc_app',
  [string]$OutFile = ''
)

Add-Type -Namespace W -Name U -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT lpRect);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr hWnd);
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
'@

$lines = New-Object System.Collections.Generic.List[string]
$procs = @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)
if ($procs.Count -eq 0) {
  'NO_PROCESS=' + $ProcessName
  exit 1
}

# Every process that has a visible top-level window, so the title of ours is
# seen in context of a real enumeration rather than in isolation.
$withTitle = @(Get-Process | Where-Object { $_.MainWindowTitle -ne '' } | Sort-Object Id)
$lines.Add('# processes with a non-empty MainWindowTitle')
foreach ($q in $withTitle) { $lines.Add('  ' + $q.Id + '  name=' + $q.ProcessName + '  title=' + $q.MainWindowTitle) }

foreach ($p in $procs) {
  $h = $p.MainWindowHandle
  $title = $p.MainWindowTitle
  $r = New-Object W.U+RECT
  $ok = [W.U]::GetWindowRect($h, [ref]$r)
  $cps = ($title.ToCharArray() | ForEach-Object { '{0:X4}' -f [int]$_ }) -join ' '
  $our = @(
    'PID=' + $p.Id
    'HWND=' + $h
    'TITLE=' + $title
    'TITLE_CODEPOINTS=' + $cps
    'TITLE_LEN=' + $title.Length
    'VISIBLE=' + [W.U]::IsWindowVisible($h)
    'RECT_OK=' + $ok
    'RECT=' + $r.Left + ',' + $r.Top + ',' + $r.Right + ',' + $r.Bottom
    'SIZE=' + ($r.Right - $r.Left) + 'x' + ($r.Bottom - $r.Top)
  )
  foreach ($l in $our) { $lines.Add($l) }
  $ascii = ($our | Where-Object { $_ -notmatch '^TITLE=' }) -join [Environment]::NewLine
  Write-Output $ascii
}

if ($OutFile -ne '') {
  Set-Content -Path $OutFile -Value $lines -Encoding UTF8
  'REPORT_FILE=' + $OutFile
}
