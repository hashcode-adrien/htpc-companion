# Shared helpers (Windows PowerShell 5.1 compatible). Dot-source: . "$PSScriptRoot\Common.ps1"
$HtpcRoot = Split-Path $PSScriptRoot -Parent          # C:\ProgramData\HtpcCompanion once installed
$HtpcState = Join-Path $HtpcRoot 'state'
$HtpcLogs = Join-Path $HtpcRoot 'logs'

function Get-HtpcConfig {
    $f = Join-Path $HtpcRoot 'config.json'
    if (-not (Test-Path $f)) { throw "Missing $f" }
    Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Write-HtpcLog([string]$Name, [string]$Message) {
    try {
        $f = Join-Path $HtpcLogs "$Name.log"
        "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') $Message" | Out-File $f -Append -Encoding utf8
        if ((Get-Item $f).Length -gt 512KB) { $t = Get-Content $f -Tail 500 -Encoding UTF8; Set-Content $f $t -Encoding UTF8 }
    } catch { }
}

# Windows audio render endpoints (MMDevices). State 1 = active.
function Get-AudioEndpoints {
    $r = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
    foreach ($k in Get-ChildItem $r -ErrorAction SilentlyContinue) {
        $p = Get-ItemProperty "$($k.PSPath)\Properties" -ErrorAction SilentlyContinue
        [pscustomobject]@{
            Id     = $k.PSChildName.Trim('{}')
            State  = [int]((Get-ItemProperty $k.PSPath).DeviceState) -band 0xF   # high bits are flags
            Name   = $p.'{a45c254e-df1c-4efd-8020-67d146a850e0},2'      # e.g. "DENON-AVR"
            Device = $p.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'      # e.g. "NVIDIA High Definition Audio"
        }
    }
}

# Picks the endpoint Plex must use: first active preferred id, else first active endpoint matching the name regex.
# Waits up to $WaitSeconds for a preferred id (AV receivers expose another endpoint while waking up).
function Select-AudioEndpoint($PlexCfg) {
    $match = [string]$PlexCfg.AudioDeviceNameMatch
    if (-not $match) { return $null }
    $pref = @($PlexCfg.PreferredAudioDeviceIds | Where-Object { $_ } | ForEach-Object { $_.Trim('{}').ToLower() })
    $wait = if ($PlexCfg.AudioWaitSeconds) { [int]$PlexCfg.AudioWaitSeconds } else { 30 }
    for ($i = 0; $i -le $wait; $i++) {
        $active = @(Get-AudioEndpoints | Where-Object { $_.State -eq 1 -and "$($_.Name) $($_.Device)" -match $match })
        foreach ($p in $pref) { if ($active.Id -contains $p) { return $p } }
        if ($active.Count -and ($pref.Count -eq 0 -or $i -eq $wait)) { return $active[0].Id }
        Start-Sleep 1
    }
    return $null
}

# Rewrites Plex HTPC settings before launch: disables the Plex screensaver (so the Windows one can run)
# and pins the audio endpoint (Plex falls back to "auto" and loses sound when the HDMI endpoint id changes).
function Set-PlexHtpcIni($Cfg) {
    $ini = Join-Path $env:LOCALAPPDATA 'Plex HTPC\plex.ini'
    if (-not (Test-Path $ini)) { Write-HtpcLog kiosk "plex.ini not found (start Plex HTPC once)"; return }
    $t = [IO.File]::ReadAllText($ini); $n = $t
    if ($Cfg.Plex.DisableScreensaver) {
        $n = $n -replace '(?m)^Screensaver=.*$', 'Screensaver=0' -replace '(?m)^ScreensaverType=.*$', 'ScreensaverType=none'
    }
    $id = Select-AudioEndpoint $Cfg.Plex
    if ($id) {
        $dev = "wasapi/{$id}"
        $n = $n -replace '(?m)^player\.audioDevice=.*$', "player.audioDevice=$dev" `
                -replace '(?m)^QtAudioDevicePreferredOrder\s*=.*$', ('QtAudioDevicePreferredOrder="[\"' + $dev + '\",\"auto\"]"')
        if ($Cfg.Plex.AudioDeviceKind) { $n = $n -replace '(?m)^player\.audioDeviceKind=.*$', "player.audioDeviceKind=$($Cfg.Plex.AudioDeviceKind)" }
        Write-HtpcLog kiosk "Plex audio device: $dev"
    } elseif ($Cfg.Plex.AudioDeviceNameMatch) { Write-HtpcLog kiosk "No active audio endpoint matches '$($Cfg.Plex.AudioDeviceNameMatch)': Plex audio unchanged" }
    if ($n -ne $t) { [IO.File]::WriteAllText($ini, $n, (New-Object Text.UTF8Encoding($false))) }
}

# Denon / Marantz power state over Telnet ("PW?" -> PWON | PWSTANDBY). Returns $null if unknown.
function Get-AvrPower($Avr) {
    if (-not $Avr -or $Avr.Type -notin @('denon', 'marantz') -or -not $Avr.Host) { return $null }
    $port = if ($Avr.Port) { [int]$Avr.Port } else { 23 }
    $c = New-Object Net.Sockets.TcpClient
    try {
        if (-not $c.ConnectAsync($Avr.Host, $port).Wait(2000)) { return $null }
        $s = $c.GetStream(); $s.ReadTimeout = 2000
        $b = [Text.Encoding]::ASCII.GetBytes("PW?`r"); $s.Write($b, 0, $b.Length); Start-Sleep -Milliseconds 600
        $buf = New-Object byte[] 256; $n = $s.Read($buf, 0, 256)
        $r = [Text.Encoding]::ASCII.GetString($buf, 0, $n)
        if ($r -match 'PWSTANDBY') { 'standby' } elseif ($r -match 'PWON') { 'on' } else { $null }
    } catch { $null } finally { $c.Close() }
}

# Output section of the config ("Output", or the legacy "Avr" section).
function Get-OutputConfig($Cfg) { if ($Cfg.Output) { $Cfg.Output } else { $Cfg.Avr } }

# Is the TV / AV receiver on? Returns 'on', 'off' or $null (unknown / not configured).
# Windows keeps the HDMI monitor "present" while the sink sleeps, so the display state is useless. Instead:
# - denon / marantz: ask the receiver (Telnet).
# - audio: the HDMI audio endpoint of the TV / receiver. Windows marks it unplugged when the sink is off or in standby.
#   If ids are given (Output.OnAudioDeviceIds, else Plex.PreferredAudioDeviceIds), "on" = one of them is active,
#   because some receivers expose another endpoint in standby.
function Get-OutputPower($Cfg) {
    $o = Get-OutputConfig $Cfg
    if (-not $o) { return $null }
    switch ([string]$o.Type) {
        { $_ -in @('denon', 'marantz') } {
            $p = Get-AvrPower $o
            if ($p -eq 'standby') { return 'off' } else { return $p }
        }
        'audio' {
            $match = if ($o.AudioDeviceNameMatch) { [string]$o.AudioDeviceNameMatch } else { [string]$Cfg.Plex.AudioDeviceNameMatch }
            if (-not $match) { return $null }
            $ids = @($o.OnAudioDeviceIds | Where-Object { $_ })
            if (-not $ids.Count) { $ids = @($Cfg.Plex.PreferredAudioDeviceIds | Where-Object { $_ }) }
            $ids = @($ids | ForEach-Object { $_.Trim('{}').ToLower() })
            $active = @(Get-AudioEndpoints | Where-Object { $_.State -eq 1 -and "$($_.Name) $($_.Device)" -match $match })
            if ($ids.Count) { $active = @($active | Where-Object { $ids -contains $_.Id }) }
            if ($active.Count) { return 'on' } else { return 'off' }
        }
        default { return $null }
    }
}

# True if Get-OutputPower can answer with this config.
function Test-OutputConfigured($Cfg) {
    $o = Get-OutputConfig $Cfg
    if (-not $o) { return $false }
    if ($o.Type -in @('denon', 'marantz')) { return [bool]$o.Host }
    if ($o.Type -eq 'audio') { return [bool]($o.AudioDeviceNameMatch -or $Cfg.Plex.AudioDeviceNameMatch) }
    return $false
}

function Get-KioskMode {
    $f = Join-Path $HtpcState 'kiosk-mode.txt'
    if (Test-Path $f) { ((Get-Content $f -Raw -ErrorAction SilentlyContinue) + '').Trim().ToLower() } else { '' }
}
