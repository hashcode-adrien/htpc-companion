# HTPC session: makes Aerial the Windows screensaver (no password on resume). Log: logs\screensaver.log
. "$PSScriptRoot\Common.ps1"
$cfg = Get-HtpcConfig
$scr = Join-Path $HtpcRoot 'bin\Aerial.scr'
$timeout = if ($cfg.Screensaver.TimeoutSeconds) { [int]$cfg.Screensaver.TimeoutSeconds } else { 300 }
$k = 'HKCU:\Control Panel\Desktop'
Set-ItemProperty $k 'SCRNSAVE.EXE' $scr
Set-ItemProperty $k ScreenSaveActive '1'
Set-ItemProperty $k ScreenSaveTimeOut "$timeout"
Set-ItemProperty $k ScreenSaverIsSecure '0'
# Apply now (SPI_SETSCREENSAVEACTIVE / SPI_SETSCREENSAVETIMEOUT, broadcast the change)
Add-Type -Namespace Htpc -Name Spi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint p, System.IntPtr v, uint f);'
[void][Htpc.Spi]::SystemParametersInfo(0x0011, 1, [IntPtr]::Zero, 3)
[void][Htpc.Spi]::SystemParametersInfo(0x000F, [uint32]$timeout, [IntPtr]::Zero, 3)
$pol = Get-ItemProperty 'HKCU:\Software\Policies\Microsoft\Windows\Control Panel\Desktop' -ErrorAction SilentlyContinue
if ($pol) { Write-HtpcLog screensaver "WARNING: a screensaver policy overrides these settings: $($pol | Out-String)" }
Write-HtpcLog screensaver "Screensaver: $scr after $timeout s, no password"
