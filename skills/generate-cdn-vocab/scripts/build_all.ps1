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

# One-time bootstrap: ensure reset.bat exists at the vocab root (parent of OutputDir)
function Ensure-ResetBat {
    param([string]$Root)
    $batPath = Join-Path $Root "reset.bat"
    if (Test-Path -LiteralPath $batPath) { return }
    if (-not (Test-Path -LiteralPath $Root)) { New-Item -ItemType Directory -Path $Root -Force | Out-Null }
    $batContent = @'
@echo off & setlocal
echo =============================================
echo   WARNING - CDN Vocab Full Reset
echo =============================================
echo.
echo   This will permanently delete:
echo     - All generated .docx files
echo     - All generated .html files
echo     - All cache and archive data
echo     - Browser learning progress (localStorage)
echo.
echo =============================================
echo.

choice /c YN /m "First confirmation: Are you sure you want to reset?"
if errorlevel 2 goto :cancelled
echo.
choice /c YN /m "Final confirmation: This CANNOT be undone. Proceed?"
if errorlevel 2 goto :cancelled
echo.
echo Running reset...

set "ROOT=%~dp0"
cd /d "%TEMP%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$r=$env:ROOT.TrimEnd('\'); $dirs=@('docx','html','cache'); foreach($d in $dirs){$p=Join-Path $r $d; if(Test-Path $p){Remove-Item (Join-Path $p '*') -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item $p -Force -ErrorAction SilentlyContinue; Write-Host 'Cleaned:' $p}else{Write-Host 'Skipped:' $p}; New-Item -ItemType Directory -Path $p -Force|Out-Null}; $h=Join-Path $r 'reset_localstorage.html'; Remove-Item $h -Force -ErrorAction SilentlyContinue; $js='(function(){localStorage.removeItem(''cdn_vocab_mastered'');localStorage.removeItem(''cdn_sm2_schedule'');document.getElementById(''m'').innerHTML=''&#x91cd;&#x7f6e;&#x5df2;&#x5b8c;&#x6210;''})()'; $html='<!DOCTYPE html><html><head><meta charset=UTF-8><title>Reset</title></head><body style=text-align:center;padding-top:80px;font-family:sans-serif><h2 id=m>Resetting...</h2><script>'+$js+'</script></body></html>'; [System.IO.File]::WriteAllText($h,$html,[System.Text.UTF8Encoding]::new($false)); Write-Host ''; Write-Host '=== RESET COMPLETE ==='; Start-Process $h"

echo.
echo Done. Browser opened to clear localStorage.
pause
goto :eof

:cancelled
echo.
echo Reset cancelled. No files were touched.
pause
'@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($batPath, $batContent, $utf8NoBom)
    Write-Output ("RESET_BAT: ensured " + $batPath)
}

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

# Bootstrap reset.bat at the vocab root (idempotent; only written if missing)
$rootDir = Split-Path -Parent $OutputDir
Ensure-ResetBat -Root $rootDir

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
