# Summarise a PNG's pixels so a screenshot can be reported without reading it.
#
# Samples a 137x103 grid (1/8 in each direction) and prints colour statistics:
# a blank/black window shows 1-2 colours and a single dominant colour, a real
# rendered UI shows dozens of colours and structure along both axes.
#
# Usage: powershell -ExecutionPolicy Bypass -File tool\image_stats.ps1 -Path x.png
param(
  [Parameter(Mandatory = $true)][string]$Path
)
Add-Type -AssemblyName System.Drawing

$src = [System.Drawing.Image]::FromFile((Resolve-Path $Path))
$step = 8
$bmp = New-Object System.Drawing.Bitmap ([int]($src.Width / $step)), ([int]($src.Height / $step))
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.DrawImage($src, 0, 0, $bmp.Width, $bmp.Height)
$g.Dispose()

$colors = @{}
$rowInk = New-Object 'int[]' $bmp.Height
for ($y = 0; $y -lt $bmp.Height; $y++) {
  for ($x = 0; $x -lt $bmp.Width; $x++) {
    $c = $bmp.GetPixel($x, $y)
    $k = '{0},{1},{2}' -f $c.R, $c.G, $c.B
    $colors[$k] = 1 + ($colors[$k] | ForEach-Object { $_ })
    if (($c.R + $c.G + $c.B) -lt 600) { $rowInk[$y]++ }
  }
}
$rowsWithInk = 0
foreach ($v in $rowInk) { if ($v -gt 0) { $rowsWithInk++ } }

'SOURCE_SIZE=' + $src.Width + 'x' + $src.Height
'SAMPLED=' + $bmp.Width + 'x' + $bmp.Height
'UNIQUE_COLORS=' + $colors.Count
'ROWS_WITH_DARK_PIXELS=' + $rowsWithInk + '/' + $bmp.Height
$top = $colors.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 4
foreach ($e in $top) { 'TOP_COLOR=' + $e.Key + ' COUNT=' + $e.Value }
$bmp.Dispose()
$src.Dispose()
