#requires -Version 5.1
<#
.SYNOPSIS
  Validates cdn_input.json structure before pipeline runs.
  Checks: items array, required fields, category values, meanings structure.
#>
param(
    [Parameter(Mandatory=$true)][string]$InputJson
)
$ErrorActionPreference = "Stop"

$validCategories = @("CDN基础", "问题排查", "客户交流", "计算机网络", "网络工程", "通信工程")
$errors = [System.Collections.ArrayList]@()

# File exists and is valid JSON
if (-not (Test-Path -LiteralPath $InputJson)) {
    Write-Error "Input file not found: $InputJson"
    exit 1
}
try {
    $data = Get-Content -LiteralPath $InputJson -Raw -Encoding UTF8 | ConvertFrom-Json
} catch {
    Write-Error "Invalid JSON: $_"
    exit 1
}

# items array exists
if (-not $data.items -or $data.items.Count -eq 0) {
    Write-Error "JSON has no items array or it is empty"
    exit 1
}

$idx = 0
foreach ($item in $data.items) {
    $idx++
    $prefix = "Item ${idx}"

    # Required string fields
    if (-not $item.word -or $item.word.Trim() -eq '') {
        [void]$errors.Add("${prefix}: missing or empty 'word'")
    }
    if (-not $item.ipa) {
        [void]$errors.Add("${prefix} ($($item.word)): missing 'ipa'")
    }
    if (-not $item.category) {
        [void]$errors.Add("${prefix} ($($item.word)): missing 'category'")
    } elseif ($validCategories -notcontains $item.category) {
        [void]$errors.Add("${prefix} ($($item.word)): invalid category '$($item.category)'. Must be one of: $($validCategories -join ', ')")
    }

    # meanings array
    if (-not $item.meanings -or $item.meanings.Count -eq 0) {
        [void]$errors.Add("${prefix} ($($item.word)): missing or empty 'meanings' array")
    } else {
        $mi = 0
        foreach ($m in $item.meanings) {
            $mi++
            $mprefix = "${prefix} ($($item.word)) meaning[$mi]"
            if (-not $m.pos) { [void]$errors.Add("${mprefix}: missing 'pos'") }
            if (-not $m.en_def) { [void]$errors.Add("${mprefix}: missing 'en_def'") }
            if (-not $m.zh_def) { [void]$errors.Add("${mprefix}: missing 'zh_def'") }
            if (-not $m.example) { [void]$errors.Add("${mprefix}: missing 'example'") }
            if (-not $m.translation) { [void]$errors.Add("${mprefix}: missing 'translation'") }
        }
    }
}

if ($errors.Count -gt 0) {
    Write-Error "Validation failed with $($errors.Count) error(s):`n$($errors -join "`n")"
    exit 1
}

Write-Output "VALIDATION_OK: $($data.items.Count) items"
exit 0
