#requires -RunAsAdministrator
# Runs a script inside the HTPC user's interactive session (the one shown on the TV), without any window,
# and waits for it. Needed for per-user settings (HKCU, %APPDATA%, plex.ini) and display APIs.
# Example: .\Invoke-InHtpcSession.ps1 -Script C:\ProgramData\HtpcCompanion\scripts\Set-WindowsHdr.ps1 -Arguments on
param(
    [Parameter(Mandatory)][string]$Script,
    [string[]]$Arguments = @(),
    [int]$WaitSeconds = 120
)
. "$PSScriptRoot\Common.ps1"
$cfg = Get-HtpcConfig
$user = if ($cfg.HtpcUser -match '\\|@') { $cfg.HtpcUser } else { "$env:COMPUTERNAME\$($cfg.HtpcUser)" }
$short = ($user -split '\\')[-1]
if (-not (Get-Process -IncludeUserName -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'explorer' -and $_.UserName -match "\\$([regex]::Escape($short))$" })) {
    Write-Warning "$user is not signed in: cannot run $Script in its session."
    exit 1
}
$argLine = (@("//B", "//nologo", "`"$HtpcRoot\scripts\Hidden.vbs`"", "`"$Script`"") + ($Arguments | ForEach-Object { "`"$_`"" })) -join ' '
$a = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument $argLine
$p = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$s = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskPath '\HtpcCompanion\' -TaskName 'RunInSession' -Action $a -Principal $p -Settings $s -Force | Out-Null
$started = (Get-Date).AddSeconds(-2)
Start-ScheduledTask -TaskPath '\HtpcCompanion\' -TaskName 'RunInSession'
$end = (Get-Date).AddSeconds($WaitSeconds)
do {
    Start-Sleep 1
    $t = Get-ScheduledTask -TaskPath '\HtpcCompanion\' -TaskName 'RunInSession'
    $info = Get-ScheduledTaskInfo -TaskPath '\HtpcCompanion\' -TaskName 'RunInSession'
    $done = $t.State -ne 'Running' -and $info.LastRunTime -ge $started   # wait until THIS run has started and finished
} while (-not $done -and (Get-Date) -lt $end)
if ($t.State -eq 'Running') { Write-Warning "$(Split-Path $Script -Leaf) still running after $WaitSeconds s" }
elseif ($info.LastTaskResult -ne 0) { Write-Warning "$(Split-Path $Script -Leaf) exit code $($info.LastTaskResult)" }
else { "OK: $(Split-Path $Script -Leaf) ran in $user's session" }
