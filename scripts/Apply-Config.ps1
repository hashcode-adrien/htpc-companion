# Applies config.json changes made from the settings web page. Started by the HtpcUnlock service (SYSTEM) with the
# installed copy of Install.ps1 (%ProgramFiles%\HtpcCompanion\setup, admin-only). Status for the web page:
# state\apply-status.json; output: logs\apply.log. Runs detached: the Unlock part restarts the service that started it.
param(
    [Parameter(Mandatory)][string]$Install,
    [Parameter(Mandatory)][string]$ConfigPath,
    [Parameter(Mandatory)][string]$Only
)
$Root = Join-Path $env:ProgramData 'HtpcCompanion'
$statusFile = Join-Path $Root 'state\apply-status.json'
$log = Join-Path $Root 'logs\apply.log'
$parts = $Only -split ','
function Write-Status($state, $message) {
    [ordered]@{ state = $state; parts = $parts; message = $message; at = (Get-Date).ToUniversalTime().ToString('o') } |
        ConvertTo-Json | Set-Content $statusFile -Encoding UTF8
}
Write-Status 'running' $null
try {
    Set-Content $log '' -Encoding UTF8
    & $Install -ConfigPath $ConfigPath -Only $parts *>&1 | ForEach-Object { "$_" } | Out-File $log -Append -Encoding UTF8
    Write-Status 'done' $null
}
catch {
    Add-Content $log "ERROR: $($_.Exception.Message)" -Encoding UTF8
    Write-Status 'failed' $_.Exception.Message
}
