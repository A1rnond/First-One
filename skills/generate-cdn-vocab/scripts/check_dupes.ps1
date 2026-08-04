# check_dupes.ps1 - Validate candidate words against cache, optionally pick direct from pool
#
# Word pool is derived from __category_map.json (single source of truth).
#
# Mode A — direct pick (when -Words is empty/omitted, -Count required):
#   powershell -File check_dupes.ps1 -CachePath "..." -Count 30 [-Category "客户交流"]
#   Output: "PICKED: word1, word2, ..." (exit 0)
#   If pool exhausted: "PICKED: <partial>" with available count (exit 0)
#
# Mode B — validate candidates (when -Words is provided):
#   powershell -File check_dupes.ps1 -CachePath "..." -Words "w1,w2,..." [-Category "客户交流"]
#   Output: "OK" (exit 0) — all clean
#   Output: "DUPLICATES: w1, w2\nSUGGEST: s1, s2" (exit 1) — dupes found

param(
    [Parameter(Mandatory=$true)][string]$CachePath,
    [string]$Words,
    [string]$Category,
    [string]$CategoryMapPath,
    [int]$Count = 0,
    [switch]$Stratified
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Resolve CategoryMapPath: default to sibling __category_map.json
if (-not $CategoryMapPath) {
    $CategoryMapPath = Join-Path $scriptDir "__category_map.json"
}

# Load category map (always needed — it's our sole word source)
if (-not (Test-Path -LiteralPath $CategoryMapPath)) {
    Write-Error "Category map not found at: $CategoryMapPath"
    exit 1
}
try {
    $catMap = Get-Content -LiteralPath $CategoryMapPath -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
    Write-Error "Failed to read category map: $_"
    exit 1
}

# Build full word pool by flattening all categories
$fullPool = New-Object System.Collections.Generic.HashSet[string]
foreach ($prop in $catMap.PSObject.Properties) {
    foreach ($w in $prop.Value) {
        [void]$fullPool.Add($w.ToLower())
    }
}

# Build category word set if -Category specified
$categoryWords = $null
if ($Category) {
    $catProp = $catMap.PSObject.Properties | Where-Object { $_.Name -eq $Category } | Select-Object -First 1
    if (-not $catProp) {
        # Mojibake self-repair: nested PowerShell/cmd invocations can corrupt UTF-8
        # Chinese args by re-decoding them with the system ANSI code page (CP936).
        # Re-encode as GBK bytes and decode as UTF-8 to recover the original text.
        try {
            $repaired = [System.Text.Encoding]::UTF8.GetString([System.Text.Encoding]::GetEncoding(936).GetBytes($Category))
            if ($repaired -ne $Category) {
                $catProp = $catMap.PSObject.Properties | Where-Object { $_.Name -eq $repaired } | Select-Object -First 1
                if ($catProp) {
                    Write-Warning "Category argument was mojibake-corrupted; auto-repaired input -> '$repaired'. Avoid nested powershell -Command wrapping (see SKILL.md known failure mode 6)."
                    $Category = $repaired
                }
            }
        } catch {}
    }
    if (-not $catProp) {
        Write-Error "Category '$Category' not found in category map. Available: $($catMap.PSObject.Properties.Name -join ', ')"
        exit 1
    }
    $categoryWords = New-Object System.Collections.Generic.HashSet[string]
    foreach ($w in $catProp.Value) {
        [void]$categoryWords.Add($w.ToLower())
    }
    Write-Output "=== CATEGORY: $Category ($($categoryWords.Count) words in map) ==="
}

# Load cache word set (lowercase)
$cached = New-Object System.Collections.Generic.HashSet[string]
if (Test-Path -LiteralPath $CachePath) {
    try {
        $cache = Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($w in $cache.words) { [void]$cached.Add($w.ToLower()) }
    } catch {
        Write-Error "Cache read failed. $_"
        exit 1
    }
}

# ── Mode A: direct pick from pool ──
if ((-not $Words -or $Words.Trim() -eq '') -and $Count -gt 0) {

    if ($Stratified -and -not $Category) {
        # Stratified: distribute evenly across all 6 categories
        $allCatNames = @($catMap.PSObject.Properties.Name)
        $catCount = $allCatNames.Count

        # Build available pool per category
        $catAvailable = [ordered]@{}
        foreach ($cn in $allCatNames) {
            $prop = $catMap.PSObject.Properties | Where-Object { $_.Name -eq $cn } | Select-Object -First 1
            $catWords = New-Object System.Collections.Generic.HashSet[string]
            foreach ($w in $prop.Value) { [void]$catWords.Add($w.ToLower()) }
            $avail = @($catWords | Where-Object { -not $cached.Contains($_) })
            $catAvailable[$cn] = $avail
        }

        # Assign quotas: proportional to each category's available (uncached) pool size
        $quotas = [ordered]@{}
        $totalAvailAll = 0
        foreach ($cn in $allCatNames) { $totalAvailAll += $catAvailable[$cn].Count }
        if ($totalAvailAll -gt 0) {
            $assigned = 0
            $sortedByAvail = @($allCatNames | Sort-Object { $catAvailable[$_].Count } -Descending)
            foreach ($cn in $allCatNames) {
                $quotas[$cn] = [Math]::Floor($Count * $catAvailable[$cn].Count / $totalAvailAll)
                $assigned += $quotas[$cn]
            }
            # Distribute remainder to categories with most available words
            $remainder = $Count - $assigned
            if ($remainder -gt 0) {
                for ($i = 0; $i -lt $remainder; $i++) { $quotas[$sortedByAvail[$i % $catCount]]++ }
            }
        } else {
            foreach ($cn in $allCatNames) { $quotas[$cn] = 0 }
        }

        $rng = New-Object System.Random
        $allPicked = [System.Collections.ArrayList]@()
        $totalAvailable = 0
        foreach ($cn in $allCatNames) {
            $avail = $catAvailable[$cn]
            $totalAvailable += $avail.Count
            $need = [Math]::Min($quotas[$cn], $avail.Count)
            if ($need -gt 0) {
                $picked = @($avail | Sort-Object { $rng.Next() } | Select-Object -First $need)
                foreach ($p in $picked) { [void]$allPicked.Add($p) }
            }
        }

        if ($allPicked.Count -eq 0) {
            Write-Output "PICKED: "
            Write-Error "Pool exhausted — no remaining words."
            exit 1
        }

        # Final shuffle so categories are interleaved
        $shuffled = $allPicked | Sort-Object { $rng.Next() }
        Write-Output ("PICKED: " + ($shuffled -join ', '))

        if ($allPicked.Count -lt $Count) {
            Write-Warning "Only $($allPicked.Count) word(s) available across all categories."
        }
        exit 0
    }

    # Flat pick (original behavior)
    if ($categoryWords) {
        $available = @($categoryWords | Where-Object { -not $cached.Contains($_) })
    } else {
        $available = @($fullPool | Where-Object { -not $cached.Contains($_) })
    }

    if ($available.Count -eq 0) {
        Write-Output "PICKED: "
        if ($Category) {
            Write-Error "Pool exhausted for category '$Category' — no remaining words."
        } else {
            Write-Error "Pool exhausted — no remaining words."
        }
        exit 1
    }

    $rng = New-Object System.Random
    $need = [Math]::Min($Count, $available.Count)
    $picked = @($available | Sort-Object { $rng.Next() } | Select-Object -First $need)

    Write-Output ("PICKED: " + ($picked -join ', '))

    if ($need -lt $Count) {
        Write-Warning "Only $need word(s) available (pool exhausted for this category)."
    }
    exit 0
}

# ── Mode B: validate candidates ──
if (-not $Words -or $Words.Trim() -eq '') {
    Write-Error "Either -Words or -Count must be provided."
    exit 1
}

$candidates = $Words -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
$candidatesLower = $candidates | ForEach-Object { $_.ToLower() }

$dupes = @($candidates | Where-Object { $cached.Contains($_.ToLower()) })

if ($dupes.Count -eq 0) {
    Write-Output "OK"
    exit 0
}

Write-Output ("DUPLICATES: " + ($dupes -join ', '))

# Suggest replacements from the full pool (filtered by category if specified)
$blacklist = New-Object System.Collections.Generic.HashSet[string]
foreach ($w in $cached)           { [void]$blacklist.Add($w.ToLower()) }
foreach ($w in $candidatesLower)   { [void]$blacklist.Add($w.ToLower()) }

if ($categoryWords) {
    $available = @($categoryWords | Where-Object { -not $blacklist.Contains($_) })
} else {
    $available = @($fullPool | Where-Object { -not $blacklist.Contains($_) })
}

if ($available.Count -gt 0) {
    $rng = New-Object System.Random
    $need = [Math]::Min($dupes.Count, $available.Count)
    $suggestions = @($available | Sort-Object { $rng.Next() } | Select-Object -First $need)
    Write-Output ("SUGGEST: " + ($suggestions -join ', '))
} else {
    Write-Output "SUGGEST: (no more words available in this category)"
}

exit 1
