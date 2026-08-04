#requires -Version 5.1
<#
.SYNOPSIS
  Appends word items from cdn_input.json to the persistent word archive.
  Deduplicates by word field.
#>
param(
    [Parameter(Mandatory=$true)][string]$InputJson,
    [Parameter(Mandatory=$true)][string]$ArchivePath
)
$ErrorActionPreference = "Stop"

$newData = Get-Content -LiteralPath $InputJson -Raw -Encoding UTF8 | ConvertFrom-Json
$newItems = @($newData.items)

$archiveDir = Split-Path -Parent $ArchivePath
if (-not (Test-Path -LiteralPath $archiveDir)) {
    New-Item -ItemType Directory -Path $archiveDir -Force | Out-Null
}

$existing = @{}
if (Test-Path -LiteralPath $ArchivePath) {
    # Backup before modifying
    $bakPath = $ArchivePath + ".bak"
    try { Copy-Item -LiteralPath $ArchivePath -Destination $bakPath -Force } catch {}

    $old = Get-Content -LiteralPath $ArchivePath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($it in $old.items) {
        $key = $it.word.ToLowerInvariant()
        if (-not $existing.ContainsKey($key)) {
            $existing[$key] = $it
        }
    }
}

$added = 0
foreach ($it in $newItems) {
    $key = $it.word.ToLowerInvariant()
    if (-not $existing.ContainsKey($key)) {
        $existing[$key] = $it
        $added++
    }
}

$merged = @($existing.Values | Sort-Object { $_.word })
$archive = [PSCustomObject]@{ items = $merged }
$utf8 = New-Object System.Text.UTF8Encoding($false)

# Safe JSON serialization (ConvertTo-Json in PS 5.1 corrupts Unicode)
function ConvertToDict($x) {
    if ($null -eq $x) { return $null }
    if ($x -is [string] -or $x -is [int] -or $x -is [double] -or $x -is [bool]) { return $x }
    if ($x -is [array]) { $a = @(); foreach ($i in $x) { $a += ConvertToDict $i }; return ,$a }
    $d = @{}; foreach ($p in $x.PSObject.Properties) { if ($p.Name -match '^PS') { continue }; $d[$p.Name] = ConvertToDict $p.Value }
    return $d
}
Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
$serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$serializer.MaxJsonLength = 2147483647
$json = $serializer.Serialize((ConvertToDict $archive))
[System.IO.File]::WriteAllText($ArchivePath, $json, $utf8)

Write-Output "ARCHIVE_UPDATED: $($merged.Count) words total ($added new)"
