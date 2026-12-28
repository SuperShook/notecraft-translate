#Requires -Version 5.1
# Notecraft contact sheet -- many crops, one image, one read.
#
# Why: reading a 1600x1000 screenshot to check a 26px control costs the same as
# reading a 120x70 crop of it, and checking four states costs four reads. This
# takes the few regions that actually matter and returns ONE small labelled PNG.
#
# Usage
#   contact.ps1 -Items "light::H:\...\desk-08-详情-书籍.png::688,88,116,62,4"
#   contact.ps1 -Items "a::f1.png::0,0,100,50,3;b::f2.png::10,10,80,40,3"
#   contact.ps1 -Items "..." -Out "H:\DSH workspace\_build\shots\contact.png"
#
# Item format:  label::file::x,y,w,h[,zoom]      items separated by ';'
#   x,y,w,h are PHYSICAL pixels of the source PNG (a 1600x1000 shot at DPR 1).
#   zoom defaults to 3.  Label must be ASCII (drawn with Segoe UI).
#   Backslash-escape a literal ';' inside a path as ';;'.
#
# Default output: H:\DSH workspace\_build\shots\contact.png
#
# ASCII-only on purpose -- see the note at the top of verify.ps1.

[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Items,
  [string]$Out = 'H:\DSH workspace\_build\shots\contact.png',
  [int]$LabelW = 132,
  [string]$Bg = '#6E6E6E'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

# ';;' inside a path survives the split below (no Notecraft path contains it,
# but a stray ';' in a directory name would otherwise truncate the item).
$flat = $Items -replace ';;', [char]1

$entries = @()
foreach ($raw in $flat.Split(';')) {
  $s = $raw.Trim()
  if (-not $s) { continue }
  $s = $s -replace [char]1, ';'
  $parts = $s.Split('::')
  if ($parts.Count -ne 3) {
    throw "bad item, want label::file::x,y,w,h[,zoom] -- got: $s"
  }
  $g = $parts[2].Split(',')
  if ($g.Count -lt 4) { throw "bad geometry in: $s" }
  $zoom = 3
  if ($g.Count -ge 5) { $zoom = [int]$g[4] }
  if ($zoom -lt 1) { $zoom = 1 }
  $entries += [pscustomobject]@{
    Label = $parts[0].Trim()
    File  = $parts[1].Trim()
    X     = [int]$g[0]
    Y     = [int]$g[1]
    W     = [int]$g[2]
    H     = [int]$g[3]
    Zoom  = $zoom
  }
}
if ($entries.Count -eq 0) { throw 'no items' }

foreach ($e in $entries) {
  if (-not (Test-Path -LiteralPath $e.File)) { throw "no such file: $($e.File)" }
}

$pad = 10
$srcs = @{}
foreach ($e in $entries) {
  if (-not $srcs.ContainsKey($e.File)) { $srcs[$e.File] = [System.Drawing.Image]::FromFile($e.File) }
}

$maxW = ($entries | ForEach-Object { $_.W * $_.Zoom } | Measure-Object -Maximum).Maximum
$sheetW = $pad + $LabelW + $maxW + $pad
$sheetH = $pad + (($entries | ForEach-Object { [math]::Max($_.H * $_.Zoom, 24) + $pad } | Measure-Object -Sum).Sum)

# [Type]::new() not New-Object Type(a,b): the latter parses the parentheses as a
# single ARRAY argument and Bitmap rejects it ("Parameter is not valid").
$sheet = [System.Drawing.Bitmap]::new($sheetW, $sheetH)
$g = [System.Drawing.Graphics]::FromImage($sheet)
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
$g.Clear([System.Drawing.ColorTranslator]::FromHtml($Bg))

$font = New-Object System.Drawing.Font('Segoe UI', 11)
$brush = [System.Drawing.Brushes]::White
$penBorder = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 255, 255, 255), 1)

$y = $pad
foreach ($e in $entries) {
  $dw = $e.W * $e.Zoom
  $dh = $e.H * $e.Zoom
  $g.DrawString($e.Label, $font, $brush, [single]$pad, [single]($y + 2))
  $dst = New-Object System.Drawing.Rectangle([int]($pad + $LabelW), [int]$y, [int]$dw, [int]$dh)
  $src = New-Object System.Drawing.Rectangle($e.X, $e.Y, $e.W, $e.H)
  $g.DrawImage($srcs[$e.File], $dst, $src, [System.Drawing.GraphicsUnit]::Pixel)
  $g.DrawRectangle($penBorder, $dst)
  $y += [math]::Max($dh, 24) + $pad
}

$dir = Split-Path -Parent $Out
if ($dir -and -not (Test-Path -LiteralPath $dir)) {
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
}
$sheet.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)

$g.Dispose(); $sheet.Dispose(); $font.Dispose(); $penBorder.Dispose()
foreach ($img in $srcs.Values) { $img.Dispose() }

Write-Host ("{0}  {1}x{2}  {3} tile(s)" -f $Out, $sheetW, $sheetH, $entries.Count)
