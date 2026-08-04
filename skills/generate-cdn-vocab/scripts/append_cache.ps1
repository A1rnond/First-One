# append_cache.ps1 - Append words from input JSON to vocab cache
# Usage: powershell -ExecutionPolicy Bypass -File append_cache.ps1 -InputJson "..." -CachePath "..."
# Output: "CACHE_UPDATED: N words total"

param(
    [Parameter(Mandatory=$true)][string]$InputJson,
    [Parameter(Mandatory=$true)][string]$CachePath
)

$ErrorActionPreference = "Stop"

$raw = Get-Content -LiteralPath $InputJson -Raw -Encoding UTF8
$data = $raw | ConvertFrom-Json

$existing = New-Object System.Collections.Generic.HashSet[string]
if (Test-Path -LiteralPath $CachePath) {
    # Backup before modifying
    $bakPath = $CachePath + ".bak"
    try { Copy-Item -LiteralPath $CachePath -Destination $bakPath -Force } catch {}

    try {
        $cache = Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($w in $cache.words) { [void]$existing.Add($w.ToLower()) }
    } catch {
        Write-Error "Cache read failed, refusing to overwrite. $_"
        exit 1
    }
}

$newCount = 0
foreach ($it in $data.items) {
    $w = $it.word.ToLower()
    if (-not $existing.Contains($w)) {
        [void]$existing.Add($w)
        $newCount++
    }
}

$sorted = @($existing | Sort-Object)
$cacheObj = [PSCustomObject]@{ words = $sorted }
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$cacheDir = Split-Path -Parent $CachePath
if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null }
[System.IO.File]::WriteAllText($CachePath, ($cacheObj | ConvertTo-Json -Depth 2), $utf8NoBom)

Write-Output ("CACHE_UPDATED: " + $sorted.Count + " words total (" + $newCount + " new)")
