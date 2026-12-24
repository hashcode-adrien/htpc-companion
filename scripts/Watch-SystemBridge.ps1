# SYSTEM scheduled task (every 10 min): restarts System Bridge in the HTPC session when it is gone, its health
# endpoint fails, or its WebSocket hangs (connections stuck in CloseWait on two consecutive checks).
# Optional: reloads the Home Assistant integration afterwards when secrets\ha-token.txt exists. Log: logs\systembridge.log
. "$PSScriptRoot\Common.ps1"
function L($m) { Write-HtpcLog systembridge $m }
$cfg = Get-HtpcConfig
$port = if ($cfg.SystemBridge.Port) { [int]$cfg.SystemBridge.Port } else { 9170 }
$stateFile = Join-Path $HtpcState 'systembridge-closewait.txt'
$ok = $true; $why = ''
if (-not (Get-Process system-bridge -ErrorAction SilentlyContinue)) { $ok = $false; $why = 'process missing' }
else {
    try { $r = Invoke-WebRequest "http://127.0.0.1:$port/api/health" -TimeoutSec 8 -UseBasicParsing; if ($r.StatusCode -ne 200) { $ok = $false; $why = "health $($r.StatusCode)" } }
    catch { $ok = $false; $why = "health failed: $($_.Exception.Message)" }
    $cw = @(Get-NetTCPConnection -LocalPort $port -State CloseWait -ErrorAction SilentlyContinue).Count
    $prev = 0; if (Test-Path $stateFile) { $prev = [int](Get-Content $stateFile -ErrorAction SilentlyContinue) }
    Set-Content $stateFile $cw
    if ($ok -and $cw -gt 0 -and $prev -gt 0) { $ok = $false; $why = "WebSocket stuck (CloseWait $prev then $cw)" }
}
if ($ok) { exit 0 }

L "Restarting: $why"
Get-Process system-bridge -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep 3
Start-ScheduledTask -TaskPath '\HtpcCompanion\' -TaskName 'SystemBridge'
Set-Content $stateFile 0
Start-Sleep 10
$np = Get-Process system-bridge -ErrorAction SilentlyContinue
L ("Result: " + $(if ($np) { "PID $($np.Id) session $($np.SessionId)" } else { 'FAILED, process missing' }))

$tokFile = Join-Path $HtpcRoot 'secrets\ha-token.txt'
if (-not $np -or -not $cfg.SystemBridge.HomeAssistantUrl -or -not (Test-Path $tokFile)) { exit 0 }
$hdr = @{ Authorization = "Bearer $((Get-Content $tokFile -Raw).Trim())" }
$base = ([string]$cfg.SystemBridge.HomeAssistantUrl).TrimEnd('/')
Start-Sleep 5
for ($i = 1; $i -le 6; $i++) {
    try {
        $entry = (Invoke-RestMethod "$base/api/config/config_entries/entry" -Headers $hdr -TimeoutSec 10) | Where-Object domain -eq 'system_bridge' | Select-Object -First 1
        Invoke-RestMethod "$base/api/config/config_entries/entry/$($entry.entry_id)/reload" -Method Post -Headers $hdr -TimeoutSec 30 | Out-Null
        L "Home Assistant integration reloaded (try $i)"; break
    } catch { L "HA reload try $i : $($_.Exception.Message)"; Start-Sleep 10 }
}
