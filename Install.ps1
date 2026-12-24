#requires -RunAsAdministrator
<#
.SYNOPSIS
  Installs / updates HTPC Companion from config.json. Idempotent: run it again after editing config.json.
.EXAMPLE
  .\Install.ps1                                  # everything enabled in config.json
  .\Install.ps1 -Only Screensaver                # one component
.NOTES
  Components: Kiosk, Screensaver, Power, Unlock, SystemBridge. Works in Windows PowerShell 5.1 and PowerShell 7.
#>
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'),
    [ValidateSet('Kiosk', 'Screensaver', 'Power', 'Unlock', 'SystemBridge')][string[]]$Only,
    [switch]$SkipHdrDownload
)
$ErrorActionPreference = 'Stop'
$Root = Join-Path $env:ProgramData 'HtpcCompanion'
$ProgDir = Join-Path $env:ProgramFiles 'HtpcCompanion'
$TaskPath = '\HtpcCompanion\'
if (-not (Test-Path $ConfigPath)) { throw "Copy config.example.json to config.json and edit it first ($ConfigPath)." }
$cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
function Want($c) { if ($Only) { return $Only -contains $c }; $s = $cfg.$c; return ($s -and $s.Enabled -ne $false) }
function Step($m) { Write-Host "`n== $m" -ForegroundColor Cyan }

# ---------- Account ----------
$user = if ($cfg.HtpcUser -match '\\|@') { $cfg.HtpcUser } else { "$env:COMPUTERNAME\$($cfg.HtpcUser)" }
$short = ($user -split '\\')[-1]
if (-not (Get-LocalUser -Name $short -ErrorAction SilentlyContinue)) { Write-Warning "Local account '$short' not found: check HtpcUser." }
function Test-HtpcSignedIn { [bool](Get-Process -IncludeUserName -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'explorer' -and $_.UserName -match "\\$([regex]::Escape($short))$" }) }

# ---------- Files and permissions ----------
Step "Files -> $Root"
foreach ($d in 'scripts', 'ha', 'bin', 'logs', 'state', 'secrets') { New-Item -ItemType Directory -Force (Join-Path $Root $d) | Out-Null }
# Root: admins/SYSTEM write, users read (scripts run as the HTPC user and as SYSTEM must not be user-writable)
icacls $Root /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
foreach ($d in 'logs', 'state') { icacls (Join-Path $Root $d) /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null }
icacls (Join-Path $Root 'secrets') /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'scripts\*') (Join-Path $Root 'scripts') -Recurse -Force
# The settings web page saves config.json in place, then runs this script from the installed copy below.
if ((Resolve-Path $ConfigPath).Path -ne (Join-Path $Root 'config.json')) { Copy-Item $ConfigPath (Join-Path $Root 'config.json') -Force }
# Installed copy of the installer, run as SYSTEM to apply changes made from the settings page (admin-only folder).
$setup = Join-Path $ProgDir 'setup'
if ($PSScriptRoot -ne $setup) {
    foreach ($d in 'bin', 'scripts') { New-Item -ItemType Directory -Force (Join-Path $setup $d) | Out-Null }
    Copy-Item (Join-Path $PSScriptRoot 'Install.ps1') $setup -Force
    Copy-Item (Join-Path $PSScriptRoot 'scripts\*') (Join-Path $setup 'scripts') -Recurse -Force
    foreach ($f in 'HtpcUnlock.exe', 'HtpcCredentialProvider.dll') {
        $src = Join-Path $PSScriptRoot "bin\$f"
        if (Test-Path $src) { Copy-Item $src (Join-Path $setup 'bin') -Force }
    }
}

# Launchers called by Home Assistant (System Bridge "open_path" cannot pass arguments)
$ha = Join-Path $Root 'ha'; $sc = Join-Path $Root 'scripts'; $modeFile = Join-Path $Root 'state\kiosk-mode.txt'
. (Join-Path $sc 'Common.ps1')
function New-Launcher($name, $script) {
    Set-Content (Join-Path $ha $name) "CreateObject(""WScript.Shell"").Run ""powershell.exe -NoProfile -ExecutionPolicy Bypass -File """"$sc\$script"""""", 0, False" -Encoding ASCII
}
New-Launcher 'Wake-Display.vbs' 'Wake-Display.ps1'
New-Launcher 'Ensure-Fullscreen.vbs' 'Ensure-Fullscreen.ps1'
Get-ChildItem $ha -Filter 'Mode-*.vbs' | Remove-Item -Force
foreach ($m in @($cfg.Kiosk.Apps.PSObject.Properties.Name) + 'off') {
    Set-Content (Join-Path $ha "Mode-$($m.ToLower()).vbs") "CreateObject(""Scripting.FileSystemObject"").CreateTextFile(""$modeFile"", True).Write ""$($m.ToLower())""" -Encoding ASCII
}
if (-not (Test-Path $modeFile)) { Set-Content $modeFile ([string]$cfg.Kiosk.DefaultMode) -NoNewline }

function Register-SessionTask($name, $script, [switch]$Start) {
    $a = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "//B //nologo `"$sc\Hidden.vbs`" `"$sc\$script`""
    $t = New-ScheduledTaskTrigger -AtLogOn -User $user
    $p = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $s = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 99 -RestartInterval (New-TimeSpan -Minutes 1)
    Stop-ScheduledTask -TaskPath $TaskPath -TaskName $name -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like "*$sc\$script*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    Register-ScheduledTask -TaskPath $TaskPath -TaskName $name -Action $a -Trigger $t -Principal $p -Settings $s -Force | Out-Null
    if ($Start -and (Test-HtpcSignedIn)) { Start-ScheduledTask -TaskPath $TaskPath -TaskName $name }
}
function Invoke-InSession($script, [string[]]$arguments = @()) {
    if (-not (Test-HtpcSignedIn)) { Write-Warning "$user is not signed in: skipped $script (run Install.ps1 again once signed in)"; return }
    & (Join-Path $sc 'Invoke-InHtpcSession.ps1') -Script (Join-Path $sc $script) -Arguments $arguments -WaitSeconds 180
}

# ---------- Kiosk ----------
if (Want 'Kiosk') {
    Step 'Kiosk'
    Register-SessionTask 'Kiosk' 'Kiosk.ps1' -Start
    "Task $TaskPath`Kiosk (at logon of $user). Modes: $(@($cfg.Kiosk.Apps.PSObject.Properties.Name) -join ', '), off"
}

# ---------- Screensaver ----------
if (Want 'Screensaver') {
    Step 'Screensaver (Aerial)'
    $scr = Join-Path $Root 'bin\Aerial.scr'
    $sha = ([string]$cfg.Screensaver.AerialSha256).ToUpper()
    if (-not (Test-Path $scr) -or (Get-FileHash $scr -Algorithm SHA256).Hash -ne $sha) {
        $url = "https://github.com/AerialWindows/Aerial/releases/download/$($cfg.Screensaver.AerialVersion)/Aerial-x64.scr"
        $tmp = Join-Path $env:TEMP "Aerial-$([guid]::NewGuid()).scr"
        "Downloading $url"
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $pp = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest $url -OutFile $tmp -UseBasicParsing
        $ProgressPreference = $pp
        if ((Get-FileHash $tmp -Algorithm SHA256).Hash -ne $sha) { Remove-Item $tmp -Force; throw "Aerial SHA-256 mismatch: expected $sha (Screensaver.AerialSha256)" }
        Get-Process -Name 'Aerial*' -ErrorAction SilentlyContinue | Stop-Process -Force
        Move-Item $tmp $scr -Force
    }
    "Aerial: $scr (SHA-256 verified)"
    $mode = if ($cfg.Screensaver.Mode) { [string]$cfg.Screensaver.Mode } else { 'sdr' }
    if ($mode -eq 'hdr') {
        $hdrDir = [string]$cfg.Screensaver.HdrVideoFolder
        New-Item -ItemType Directory -Force $hdrDir | Out-Null
        if (-not $SkipHdrDownload) { & (Join-Path $sc 'Get-AerialHdrVideos.ps1') -Destination $hdrDir }
    }
    Invoke-InSession 'Set-ScreensaverUser.ps1'
    Invoke-InSession 'Set-AerialVideos.ps1' @($mode)
    if ($cfg.Screensaver.WindowsHdr -in @('on', 'off')) { Invoke-InSession 'Set-WindowsHdr.ps1' @([string]$cfg.Screensaver.WindowsHdr) }
    Unregister-ScheduledTask -TaskPath $TaskPath -TaskName 'WatchAvr' -Confirm:$false -ErrorAction SilentlyContinue   # 1.0.0 name
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*Watch-Avr.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    Remove-Item (Join-Path $sc 'Watch-Avr.ps1') -Force -ErrorAction SilentlyContinue
    if (Test-OutputConfigured $cfg) {
        Register-SessionTask 'WatchOutput' 'Watch-Output.ps1' -Start
        "Task $TaskPath`WatchOutput: closes the screensaver while the TV / AV receiver is off ($((Get-OutputConfig $cfg).Type))"
    } else { Unregister-ScheduledTask -TaskPath $TaskPath -TaskName 'WatchOutput' -Confirm:$false -ErrorAction SilentlyContinue }
}

# ---------- Power ----------
if (Want 'Power') {
    Step 'Power'
    if ($cfg.Power.NoLockOnDisplayOff -ne $false) {
        # Windows locks the console a while after the display turns off (VIDEOCONLOCK). 0 = never.
        powercfg /attributes SUB_VIDEO VIDEOCONLOCK -ATTRIB_HIDE
        powercfg /setacvalueindex SCHEME_CURRENT SUB_VIDEO VIDEOCONLOCK 0
        powercfg /setdcvalueindex SCHEME_CURRENT SUB_VIDEO VIDEOCONLOCK 0
        powercfg /setactive SCHEME_CURRENT
        'No lock when the display turns off'
    }
    if ($cfg.Power.DisplayOffMinutes) { powercfg /change monitor-timeout-ac ([int]$cfg.Power.DisplayOffMinutes); "Display off after $($cfg.Power.DisplayOffMinutes) min" }
}

# ---------- Unlock ----------
if (Want 'Unlock') {
    Step 'Unlock service (HtpcUnlock)'
    $exe = Join-Path $PSScriptRoot 'bin\HtpcUnlock.exe'
    $cpDll = Join-Path $PSScriptRoot 'bin\HtpcCredentialProvider.dll'
    if (-not (Test-Path $exe) -or -not (Test-Path $cpDll)) {
        if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw "bin\HtpcUnlock.exe missing: use a release zip, or install the .NET SDK and run build.ps1" }
        & (Join-Path $PSScriptRoot 'build.ps1')
    }
    if (-not $cfg.Unlock.HomeAssistantIp) { throw 'Unlock.HomeAssistantIp is required' }
    $svc = Get-Service HtpcUnlock -ErrorAction SilentlyContinue
    if ($svc) { Stop-Service HtpcUnlock -Force; Start-Sleep 2 }
    New-Item -ItemType Directory -Force $ProgDir | Out-Null
    Copy-Item $exe $ProgDir -Force
    # Lock screen module (credential provider). LogonUI keeps it loaded: rename the old file (allowed while loaded), then copy.
    $cpTarget = Join-Path $ProgDir 'HtpcCredentialProvider.dll'
    Get-ChildItem $ProgDir -Filter 'HtpcCredentialProvider.dll.old*' | Remove-Item -Force -ErrorAction SilentlyContinue
    if (Test-Path $cpTarget) { Rename-Item $cpTarget ('HtpcCredentialProvider.dll.old' + [DateTime]::Now.Ticks) }
    Copy-Item $cpDll $cpTarget -Force
    $regasm = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\RegAsm.exe'
    & $regasm /codebase /silent $cpTarget
    if ($LASTEXITCODE -ne 0) { throw "RegAsm failed ($LASTEXITCODE)" }
    $cpKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\{1fbbb257-eb71-4367-adb6-5831a3f3fda6}'
    New-Item $cpKey -Force | Out-Null
    Set-Item $cpKey -Value 'HTPC Companion'
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\{74A23DE2-B81D-46EC-E129-CD32507ED716}') {
        Write-Warning 'PulseUnlock is no longer used by HTPC Companion: uninstall it (Settings > Apps).'
    }
    $settings = Join-Path $Root 'secrets\unlock-settings.json'
    $old = if (Test-Path $settings) { Get-Content $settings -Raw | ConvertFrom-Json } else { $null }
    function New-Key { $b = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); -join ($b | ForEach-Object { $_.ToString('x2') }) }
    $key = $old.ApiKey
    if (-not $key) { $key = New-Key }
    # Separate key for the settings page (127.0.0.1 only): Plex Remote's installer copies it into its own secrets.
    $adminKey = $old.AdminApiKey
    if (-not $adminKey) { $adminKey = New-Key }
    $apiPort = if ($cfg.Unlock.ApiPort) { [int]$cfg.Unlock.ApiPort } else { 5098 }
    [ordered]@{
        ApiKey = $key; AdminApiKey = $adminKey; AllowedIps = "$($cfg.Unlock.HomeAssistantIp),127.0.0.1"; ApiPort = $apiPort
        ArmSeconds = $(if ($cfg.Unlock.ArmSeconds) { [int]$cfg.Unlock.ArmSeconds } else { 60 })
        DisconnectOtherSessions = $(if ($cfg.Unlock.DisconnectOtherSessions -eq $false) { 'false' } else { 'true' })
    } | ConvertTo-Json | Set-Content $settings -Encoding UTF8
    $svcDescription = 'Lets Home Assistant unlock the HTPC session (one-shot, time-limited), with the HTPC Companion lock screen module.'
    if ($svc) { Set-Service HtpcUnlock -Description $svcDescription }
    if (-not $svc) {
        New-Service HtpcUnlock -BinaryPathName "`"$ProgDir\HtpcUnlock.exe`"" -DisplayName 'HTPC Companion - Unlock' -Description $svcDescription -StartupType Automatic | Out-Null
    }
    Get-NetFirewallRule -DisplayName 'HtpcUnlock' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    New-NetFirewallRule -DisplayName 'HtpcUnlock' -Direction Inbound -Protocol TCP -LocalPort $apiPort -RemoteAddress $cfg.Unlock.HomeAssistantIp -Program "$ProgDir\HtpcUnlock.exe" -Action Allow | Out-Null
    Start-Service HtpcUnlock
    $ip = (Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1).IPv4Address.IPAddress
    if (-not $ip) { $ip = '<htpc-ip>' }
    $haSecrets = Join-Path $Root 'secrets\homeassistant-secrets.txt'
    @(
        '# Paste into Home Assistant secrets.yaml',
        "htpc_unlock_arm_url: `"http://${ip}:$apiPort/unlock/arm`"",
        "htpc_unlock_disarm_url: `"http://${ip}:$apiPort/unlock/disarm`"",
        "htpc_unlock_status_url: `"http://${ip}:$apiPort/unlock/status`"",
        "htpc_unlock_api_key: `"$key`""
    ) | Set-Content $haSecrets -Encoding UTF8
    "Service HtpcUnlock running. Home Assistant secrets: $haSecrets (admins only)"
    "Lock screen module registered: $cpTarget (loaded by the next lock screen)"
    if (-not (Test-Path (Join-Path $Root 'secrets\unlock-credential.bin'))) { Write-Warning 'No password stored yet: run .\Set-UnlockPassword.ps1' }
}

# ---------- System Bridge watchdog ----------
if (Want 'SystemBridge') {
    Step 'System Bridge watchdog'
    $sbExe = if ($cfg.SystemBridge.ExePath) { [string]$cfg.SystemBridge.ExePath } else { "$env:ProgramFiles\System Bridge\system-bridge.exe" }
    $a = New-ScheduledTaskAction -Execute $sbExe -Argument 'backend' -WorkingDirectory (Split-Path $sbExe)
    $p = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskPath $TaskPath -TaskName 'SystemBridge' -Action $a -Principal $p -Force | Out-Null
    $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$sc\Watch-SystemBridge.ps1`""
    $t = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 10)
    $p = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $s = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskPath $TaskPath -TaskName 'WatchSystemBridge' -Action $a -Trigger $t -Principal $p -Settings $s -Force | Out-Null
    "Tasks $TaskPath`SystemBridge (restart in $user's session) and WatchSystemBridge (every 10 min)"
}

Step 'Done'
"Logs: $Root\logs   Home Assistant launchers: $ha"
