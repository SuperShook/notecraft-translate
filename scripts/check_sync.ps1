<#
    check_sync.ps1 -- verify flutter_ocr/lib against the sync manifest and
    against the ocr_test mirror copy.

    Usage:
        powershell -File G:\OCRPDF\scripts\check_sync.ps1

    Exit codes:
        0 = everything matches
        1 = drift detected (see docs for how to resync)

    NOTE: keep this script ASCII-only (PowerShell 5.1 reads BOM-less UTF-8 as ANSI).
#>
$ErrorActionPreference = 'Stop'
$Root     = 'G:\OCRPDF'
$Product  = Join-Path $Root 'flutter_ocr'
$Manifest = Join-Path $Root 'docs\android-sync-hashes.txt'

function Get-Sha([string]$p) { (Get-FileHash $p -Algorithm SHA256).Hash.ToUpper() }

function Read-Manifest([string]$Path) {
    if (-not (Test-Path $Path)) { throw ('manifest missing: ' + $Path + '  (run scripts/gen_sync_manifest.ps1 first)') }
    $map = @{}
    Get-Content $Path -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if ($line -eq '' -or $line.StartsWith('#')) { return }
        $parts = $line.Split('|')
        if ($parts.Count -lt 3) { return }
        $map[$parts[0]] = @{ size = [int64]$parts[1]; sha = $parts[2].ToUpper() }
    }
    return $map
}

$expected = Read-Manifest $Manifest

Write-Host ''
Write-Host '=== 1. authoritative sources vs manifest ==='
$drift = @()
foreach ($rel in ($expected.Keys | Sort-Object)) {
    $abs = Join-Path $Product ($rel -replace '/', '\')
    if (-not (Test-Path $abs)) {
        Write-Host ('  MISSING   ' + $rel)
        $drift += $rel
        continue
    }
    $sha  = Get-Sha $abs
    $size = (Get-Item $abs).Length
    if ($sha -ne $expected[$rel].sha) {
        Write-Host ('  CHANGED   ' + $rel + '  (' + $expected[$rel].size + ' -> ' + $size + ' B)')
        $drift += $rel
    } else {
        Write-Host ('  OK        ' + $rel)
    }
}

Write-Host ''
Write-Host '=== 2. mirror copy (ocr_test/lib/ocr vs flutter_ocr/lib/ocr) ==='
$mirrorBad = @()
$mSrc = Join-Path $Product 'lib\ocr'
$mDst = Join-Path $Root 'ocr_test\lib\ocr'
if ((Test-Path $mSrc) -and (Test-Path $mDst)) {
    Get-ChildItem $mSrc -Filter *.dart | ForEach-Object {
        $b = Join-Path $mDst $_.Name
        if (-not (Test-Path $b)) {
            Write-Host ('  MISSING   ' + $_.Name + ' in ocr_test')
            $mirrorBad += $_.Name
        } elseif ((Get-Sha $_.FullName) -ne (Get-Sha $b)) {
            Write-Host ('  DIVERGED  ' + $_.Name)
            $mirrorBad += $_.Name
        } else {
            Write-Host ('  OK        ' + $_.Name)
        }
    }
} else {
    Write-Host '  (skipped: directory not found)'
}

Write-Host ''
Write-Host '=== 3. model assets ==='
$assetDrift = @()
$assets = @(
    @{ rel = 'assets/models/ch_PP-OCRv4_det_infer.onnx';          sha = 'D2A7720D45A54257208B1E13E36A8479894CB74155A5EFE29462512D42F49DA9' },
    @{ rel = 'assets/models/ch_PP-OCRv4_rec_infer.onnx';          sha = '48FC40F24F6D2A207A2B1091D3437EB3CC3EB6B676DC3EF9C37384005483683B' },
    @{ rel = 'assets/models/ch_ppocr_mobile_v2.0_cls_infer.onnx'; sha = 'E47ACEDF663230F8863FF1AB0E64DD2D82B838FCEB5957146DAB185A89D6215C' },
    @{ rel = 'assets/models/ppocrv4_dict.txt';                    sha = 'B22996DB93FFEDFFA90ABF62009659AF14AE22DF06A2DA5A1CE0E6FB1117AF86' }
    @{ rel = 'assets/models/ppocrv6_small_rec.onnx';              sha = '5435FD747C9E0EFE15A96D0B378D5BD157E9492ED8FD80EDF08F30D02FA24634' }
    @{ rel = 'assets/models/ppocrv6_small_dict.txt';              sha = '769E7FA79BB297B5F18D8DBD149E364A45BC61F2B3F574E5EA836F0B261C23A6' }
    @{ rel = 'assets/models/pp_doclayout_s.onnx';             sha = '33688DBEE1C23E34B81777E97CB428EB40F24B242C02B5F623484959E830AEC8' }
)
foreach ($a in $assets) {
    $abs = Join-Path $Product ($a.rel -replace '/', '\')
    if (-not (Test-Path $abs)) { Write-Host ('  MISSING   ' + $a.rel); $assetDrift += $a.rel; continue }
    if ((Get-Sha $abs) -ne $a.sha) { Write-Host ('  CHANGED   ' + $a.rel); $assetDrift += $a.rel }
    else { Write-Host ('  OK        ' + $a.rel) }
}

Write-Host ''
if ($drift.Count -eq 0 -and $mirrorBad.Count -eq 0 -and $assetDrift.Count -eq 0) {
    Write-Host 'RESULT: all in sync'
    Write-Host ('  files checked: ' + $expected.Count + ' source, ' + $assets.Count + ' assets')
    Write-Host ''
    exit 0
} else {
    Write-Host ('RESULT: DRIFT  sources=' + $drift.Count + ' mirror=' + $mirrorBad.Count + ' assets=' + $assetDrift.Count)
    Write-Host '  see docs/android-sync-hashes.txt and the resync section in the handoff doc'
    Write-Host ''
    exit 1
}
