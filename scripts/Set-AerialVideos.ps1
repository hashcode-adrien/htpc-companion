# HTPC session: chooses Aerial's videos.
#   hdr : only the HDR 4K HEVC files of Screensaver.HdrVideoFolder (Aerial "custom videos"; Aerial itself has no HDR option)
#   sdr : back to Apple's streamed catalogue (the list saved before switching to HDR)
# Aerial rewrites its config when it exits, so it is closed first. Log: logs\screensaver.log
param([ValidateSet('hdr', 'sdr')][string]$Mode)
. "$PSScriptRoot\Common.ps1"
function L($m) { Write-HtpcLog screensaver $m }
$cfg = Get-HtpcConfig
if (-not $Mode) { $Mode = if ($cfg.Screensaver.Mode) { $cfg.Screensaver.Mode } else { 'sdr' } }
$conf = Join-Path $env:APPDATA 'aerial\config.json'
$saved = Join-Path $env:APPDATA 'aerial\htpc-companion-sdr-allowed.json'
$scr = Join-Path $HtpcRoot 'bin\Aerial.scr'

if (-not (Test-Path $conf)) {
    # First run: Aerial creates its config when it starts
    L 'Aerial config not found: first start to create it'
    Start-Process $scr -ArgumentList '/s'
    for ($i = 0; $i -lt 120 -and -not (Test-Path $conf); $i++) { Start-Sleep 1 }
    Start-Sleep 5
}
Get-Process -Name 'Aerial*' -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep 3
if (-not (Test-Path $conf)) { L 'ERROR: Aerial did not create its config'; exit 1 }

Copy-Item $conf "$conf.bak-$(Get-Date -f yyyyMMdd-HHmmss)"
$j = Get-Content $conf -Raw -Encoding UTF8 | ConvertFrom-Json
$customIds = @($j.customVideos | ForEach-Object { $_.id })
$apple = @($j.allowedVideos | Where-Object { $customIds -notcontains $_ })

if ($Mode -eq 'hdr') {
    $folder = [string]$cfg.Screensaver.HdrVideoFolder
    $files = @(Get-ChildItem $folder -Filter *.mov -ErrorAction SilentlyContinue | Sort-Object Name)
    if (-not $files.Count) { L "ERROR: no .mov in $folder (run Get-AerialHdrVideos.ps1)"; exit 1 }
    if ($apple.Count) { [IO.File]::WriteAllText($saved, ($apple | ConvertTo-Json -Compress)) }
    $custom = @(); $ids = @()
    foreach ($f in $files) {
        $id = "_$([guid]::NewGuid())"
        $name = 'HDR ' + ($f.BaseName -replace '_HDR.*$', '' -replace '^comp_', '')
        $custom += [pscustomobject]@{ id = $id; path = $f.FullName; name = $name; accessibilityLabel = 'Custom Video' }
        $ids += $id
    }
    $j.customVideos = $custom
    $j.allowedVideos = $ids
    L "Aerial: $($ids.Count) HDR videos ($folder), Apple catalogue disabled"
} else {
    $j.customVideos = @()
    if (Test-Path $saved) { $j.allowedVideos = @(Get-Content $saved -Raw | ConvertFrom-Json) }
    elseif ($apple.Count) { $j.allowedVideos = $apple }
    else { $j.PSObject.Properties.Remove('allowedVideos') }   # Aerial restores its default list
    L "Aerial: Apple catalogue (SDR / streamed)"
}
[IO.File]::WriteAllText($conf, ($j | ConvertTo-Json -Depth 20), (New-Object Text.UTF8Encoding($false)))
