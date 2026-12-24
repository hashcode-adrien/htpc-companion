# HTPC session, started at logon: closes the screensaver while the TV / AV receiver is off, so the GPU does not
# decode 4K HDR video for a dark screen. Detection: see Get-OutputPower in Common.ps1. Log: logs\output.log
. "$PSScriptRoot\Common.ps1"
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\HtpcCompanionWatchOutput', [ref]$createdNew)
if (-not $createdNew) { exit 0 }
$cfg = Get-HtpcConfig
$o = Get-OutputConfig $cfg
$saverProc = if ($cfg.Screensaver.ProcessName) { $cfg.Screensaver.ProcessName } else { 'Aerial*' }
Write-HtpcLog output "Started (type $($o.Type))"
$last = ''
while ($true) {
    $state = Get-OutputPower $cfg
    if ("$state" -ne $last) { Write-HtpcLog output "Output: $(if ($state) { $state } else { 'unknown' })"; $last = "$state" }
    if ($state -eq 'off') {
        $p = Get-Process -Name $saverProc -ErrorAction SilentlyContinue
        if ($p) { $p | Stop-Process -Force; Write-HtpcLog output 'Output off: screensaver closed' }
    }
    Start-Sleep 15
}
