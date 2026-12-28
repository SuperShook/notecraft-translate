$w = New-Object -ComObject WScript.Shell
$desktop = [Environment]::GetFolderPath('Desktop')
Get-ChildItem $desktop -Filter *.lnk | ForEach-Object {
  $s = $w.CreateShortcut($_.FullName)
  $cps = ($_.BaseName.ToCharArray() | ForEach-Object { '{0:X4}' -f [int]$_ }) -join ' '
  'LNK_CODEPOINTS=' + $cps
  '  TARGET=' + $s.TargetPath
  '  ARGS=[' + $s.Arguments + ']  WS=' + $s.WindowStyle
  '  FILE_LEN=' + $_.Length
}
