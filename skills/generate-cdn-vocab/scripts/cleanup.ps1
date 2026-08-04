# cleanup.ps1 - Delete temporary input JSON after generation completes
# Usage: powershell -ExecutionPolicy Bypass -File cleanup.ps1 -InputJson "scripts/cdn_input.json"
# Output: "CLEANUP_OK"

param(
    [Parameter(Mandatory=$true)][string]$InputJson
)

$ErrorActionPreference = "Stop"

if (Test-Path -LiteralPath $InputJson) {
    Remove-Item -LiteralPath $InputJson -Force -ErrorAction Stop
    Write-Output "CLEANUP_OK"
} else {
    Write-Output "CLEANUP_OK (file not found)"
}
