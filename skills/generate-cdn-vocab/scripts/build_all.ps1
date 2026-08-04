#requires -Version 5.1
<#
.SYNOPSIS
  Transactional pipeline: build_docx -> build_html ->
  (both OK?) archive_words -> append_cache -> cleanup.
  If either .docx or .html fails, cache is NOT updated, preventing tainted state.
  Runs in one PS process.
#>
param(
    [Parameter(Mandatory=$true)][string]$InputJson,
    [Parameter(Mandatory=$true)][string]$OutputDir,
    [Parameter(Mandatory=$true)][string]$HtmlDir,
    [Parameter(Mandatory=$true)][string]$CacheFile,
    [Parameter(Mandatory=$true)][string]$ArchiveFile
)
$ErrorActionPreference = "Stop"
$d = Split-Path -Parent $MyInvocation.MyCommand.Path

# Phase 0: validate input JSON
try {
    & (Join-Path $d "validate_input.ps1") -InputJson $InputJson
    if ($LASTEXITCODE -ne 0) { exit 1 }
} catch {
    Write-Error "validate_input.ps1 failed: $_"
    exit 1
}

# Resolve InputJson to absolute path (Start-Job child process has different CWD)
$InputJsonAbs = (Resolve-Path $InputJson).Path

# Shared timestamp so .docx and .html filenames match
$stamp = (Get-Date).ToString("yyyyMMdd_HHmmss")

# Phase 1: generate both output files in parallel
$docxJob = Start-Job -Name "build_docx" -ScriptBlock {
    param($scriptDir, $inputJson, $outputDir, $fileStamp)
    & (Join-Path $scriptDir "build_docx.ps1") -InputJson $inputJson -OutputDir $outputDir -FileStamp $fileStamp
} -ArgumentList $d, $InputJsonAbs, $OutputDir, $stamp

$htmlJob = Start-Job -Name "build_html" -ScriptBlock {
    param($scriptDir, $inputJson, $htmlDir, $archiveFile, $fileStamp)
    & (Join-Path $scriptDir "build_html.ps1") -InputJson $inputJson -OutputDir $htmlDir -ArchivePath $archiveFile -FileStamp $fileStamp
} -ArgumentList $d, $InputJsonAbs, $HtmlDir, $ArchiveFile, $stamp

# Wait for docx; surface real job errors instead of swallowing them
$docxJob | Wait-Job | Out-Null
$docxState = $docxJob.State
$docxResult = @(Receive-Job -Job $docxJob)
$docxErr = ($docxJob.ChildJobs[0].Error | Out-String).Trim()
Remove-Job -Job $docxJob
$docxPath = $docxResult | Where-Object { $_ -is [string] -and $_.Trim() -ne '' } | Select-Object -Last 1
if ($docxState -ne 'Completed' -or -not $docxPath) {
    $htmlJob | Stop-Job -ErrorAction SilentlyContinue
    $htmlJob | Remove-Job -ErrorAction SilentlyContinue
    Write-Error "build_docx.ps1 failed (state=$docxState). $docxErr"
    exit 1
}
Write-Output $docxPath

# Wait for html
$htmlJob | Wait-Job | Out-Null
$htmlState = $htmlJob.State
$htmlResult = @(Receive-Job -Job $htmlJob)
$htmlErr = ($htmlJob.ChildJobs[0].Error | Out-String).Trim()
Remove-Job -Job $htmlJob
$htmlPath = $htmlResult | Where-Object { $_ -is [string] -and $_.Trim() -ne '' } | Select-Object -Last 1
if ($htmlState -ne 'Completed' -or -not $htmlPath) {
    Write-Error "build_html.ps1 failed (state=$htmlState). $htmlErr"
    Write-Warning ".docx was generated ($docxPath) but .html failed - cache NOT updated"
    exit 1
}
Write-Output $htmlPath

# Phase 2: both files OK -> archive first, then cache (archive failure = no cache poison)
try {
    & (Join-Path $d "archive_words.ps1") -InputJson $InputJson -ArchivePath $ArchiveFile
} catch {
    Write-Error "archive_words.ps1 failed: $_ - cache NOT updated"
    exit 1
}

try {
    & (Join-Path $d "append_cache.ps1") -InputJson $InputJson -CachePath $CacheFile
} catch {
    Write-Error "append_cache.ps1 failed: $_ - archive already updated, manual fix may be needed"
    exit 1
}

# Phase 3: cleanup temp JSON only on full success
& (Join-Path $d "cleanup.ps1") -InputJson $InputJson
