#requires -RunAsAdministrator
# Removes HTPC Companion tasks, service and firewall rule. -RemoveData also deletes %ProgramData%\HtpcCompanion
# (config, logs, secrets, HDR videos) and the Aerial screensaver binary. Per-user settings (screensaver choice,
# Aerial config, plex.ini, Windows HDR) are left as they are.
param([switch]$RemoveData)
$TaskPath = '\HtpcCompanion\'
$Root = Join-Path $env:ProgramData 'HtpcCompanion'
Get-ScheduledTask -TaskPath $TaskPath -ErrorAction SilentlyContinue | ForEach-Object {
    Stop-ScheduledTask -TaskPath $TaskPath -TaskName $_.TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskPath $TaskPath -TaskName $_.TaskName -Confirm:$false
}
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like "*$Root\scripts\*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
if (Get-Service HtpcUnlock -ErrorAction SilentlyContinue) { Stop-Service HtpcUnlock -Force; sc.exe delete HtpcUnlock | Out-Null }
Get-NetFirewallRule -DisplayName 'HtpcUnlock' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
# Lock screen module: unregistered first, so the next lock screen no longer loads it (the file may stay in use until then).
Remove-Item 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\{1fbbb257-eb71-4367-adb6-5831a3f3fda6}' -Recurse -ErrorAction SilentlyContinue
$cpDll = Join-Path $env:ProgramFiles 'HtpcCompanion\HtpcCredentialProvider.dll'
if (Test-Path $cpDll) { & (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\RegAsm.exe') /unregister /silent $cpDll }
Remove-Item (Join-Path $env:ProgramFiles 'HtpcCompanion') -Recurse -Force -ErrorAction SilentlyContinue
if ($RemoveData) { Get-Process -Name 'Aerial*' -ErrorAction SilentlyContinue | Stop-Process -Force; Remove-Item $Root -Recurse -Force }
'HTPC Companion removed.' + $(if (-not $RemoveData) { " Data kept in $Root (-RemoveData to delete)." })
