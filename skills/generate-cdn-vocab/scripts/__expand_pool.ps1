#requires -Version 5.1
param(
    [Parameter(Mandatory=$true)][string]$MapPath,
    [string]$DataDir
)

$ErrorActionPreference = "Stop"

if (-not $DataDir) {
    $DataDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}

# Load current map
$map = Get-Content -LiteralPath $MapPath -Raw -Encoding UTF8 | ConvertFrom-Json

# Build existing word set
$existing = [System.Collections.Generic.HashSet[string]]::new()
foreach ($prop in $map.PSObject.Properties) {
    foreach ($w in $prop.Value) {
        [void]$existing.Add($w.ToLower())
    }
}

Write-Output "=== Current state ==="
foreach ($prop in $map.PSObject.Properties) { Write-Output "  $($prop.Name): $($prop.Value.Count)" }
Write-Output "  Total unique: $($existing.Count)"

# Load expansion data from JSON files
$dataFiles = @{
    "CDN基础"   = Join-Path $DataDir "__expand_cdn.json"
    "客户交流"   = Join-Path $DataDir "__expand_comm.json"
    "问题排查"   = Join-Path $DataDir "__expand_ts.json"
}

$addedTotal = 0
foreach ($cat in $dataFiles.Keys) {
    $dataFile = $dataFiles[$cat]
    if (-not (Test-Path -LiteralPath $dataFile)) {
        Write-Output "  SKIP $cat : data file not found ($dataFile)"
        continue
    }

    $newWords = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $prop = $map.PSObject.Properties | Where-Object { $_.Name -eq $cat } | Select-Object -First 1
    if (-not $prop) {
        Write-Error "Category not found in map: $cat"
        continue
    }

    $current = [System.Collections.ArrayList]@($prop.Value)
    $before = $current.Count
    $added = 0

    foreach ($w in $newWords) {
        $wl = $w.ToLower().Trim()
        if ($wl -and -not $existing.Contains($wl)) {
            [void]$existing.Add($wl)
            [void]$current.Add($w.Trim())
            $added++
        }
    }

    $prop.Value = [string[]]$current
    $addedTotal += $added
    Write-Output "  $cat : $before -> $($current.Count) (added $added)"
}

if ($addedTotal -gt 0) {
    $json = $map | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText($MapPath, $json, [System.Text.UTF8Encoding]::new($false))
    Write-Output "Written: $MapPath"
} else {
    Write-Output "No new words added."
}

Write-Output "DONE - $addedTotal words added"