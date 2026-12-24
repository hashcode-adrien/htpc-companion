# Lists Windows audio outputs, to fill Plex.AudioDeviceNameMatch / Plex.PreferredAudioDeviceIds in config.json.
# Tip: run it with the AV receiver ON, then in STANDBY: HDMI receivers often expose a different endpoint id per state.
. "$PSScriptRoot\Common.ps1"
Get-AudioEndpoints | Sort-Object State, Name |
    Select-Object @{ n = 'Active'; e = { $_.State -eq 1 } }, Name, Device, Id |
    Format-Table -AutoSize
