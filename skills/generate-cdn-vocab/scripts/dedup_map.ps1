#requires -Version 5.1
param(
    [Parameter(Mandatory=$true)][string]$MapPath
)
$ErrorActionPreference = "Stop"

$map = Get-Content -LiteralPath $MapPath -Raw -Encoding UTF8 | ConvertFrom-Json
$totalBefore = 0
$totalAfter = 0
$totalDupes = 0

$newMap = @{}
$propOrder = @($map.PSObject.Properties.Name)

foreach ($prop in $map.PSObject.Properties) {
    $all = @($prop.Value)
    $seen = @{}
    $cleaned = [System.Collections.ArrayList]@()
    $dupesInCat = 0

    foreach ($w in $all) {
        $wl = $w.ToLower().Trim()
        if ($wl -and -not $seen.ContainsKey($wl)) {
            $seen[$wl] = $true
            [void]$cleaned.Add($w.Trim())
        } else {
            $dupesInCat++
        }
    }

    $newMap[$prop.Name] = [string[]]$cleaned
    $totalBefore += $all.Count
    $totalAfter += $cleaned.Count
    $totalDupes += $dupesInCat
}

Write-Output "=== Category Duplicate Report ==="
foreach ($pn in $propOrder) {
    $orig = @($map.$pn).Count
    $clean = $newMap[$pn].Count
    $d = $orig - $clean
    Write-Output "  $pn : $orig -> $clean ($d duplicates)"
}

if ($totalDupes -gt 0) {
    $bakPath = $MapPath + ".dedup_bak"
    Copy-Item -LiteralPath $MapPath -Destination $bakPath -Force
    Write-Output "Backup: $bakPath"

    $outObj = [ordered]@{}
    foreach ($pn in $propOrder) { $outObj[$pn] = $newMap[$pn] }
    $json = $outObj | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText($MapPath, $json, [System.Text.UTF8Encoding]::new($false))
    Write-Output "Cleaned: $MapPath"
} else {
    Write-Output "No duplicates found."
}
Write-Output "Total: $totalBefore -> $totalAfter ($totalDupes duplicates)"