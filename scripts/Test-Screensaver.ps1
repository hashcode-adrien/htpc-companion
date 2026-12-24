# HTPC session: explains why the screensaver does not start. Samples the idle time for 60 s and logs the settings.
# If the idle time keeps dropping to 0 while nobody touches anything, a program injects input (or the remote / HA does).
# Log: logs\screensaver-test.log
. "$PSScriptRoot\Common.ps1"
function L($m) { Write-HtpcLog screensaver-test $m }
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class Idle {
  [StructLayout(LayoutKind.Sequential)] struct LII { public uint cb; public uint t; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LII i);
  [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint p, ref int v, uint f);
  public static uint Ms() { LII i = new LII(); i.cb = 8; GetLastInputInfo(ref i); return (uint)Environment.TickCount - i.t; }
  public static int Spi(uint a) { int v = 0; SystemParametersInfo(a, 0, ref v, 0); return v; }
}
'@
$d = Get-ItemProperty 'HKCU:\Control Panel\Desktop'
L "Registry: SCRNSAVE.EXE='$($d.'SCRNSAVE.EXE')' active=$($d.ScreenSaveActive) timeout=$($d.ScreenSaveTimeOut) secure=$($d.ScreenSaverIsSecure)"
L "Effective: active=$([Idle]::Spi(0x10)) timeout=$([Idle]::Spi(0x0E)) s running=$([Idle]::Spi(0x72))"
$pol = Get-ItemProperty 'HKCU:\Software\Policies\Microsoft\Windows\Control Panel\Desktop' -ErrorAction SilentlyContinue
if ($pol) { L "Policy override: $(($pol.PSObject.Properties | Where-Object Name -notlike 'PS*' | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ' ')" }
$fg = (Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle } | Select-Object -ExpandProperty Name) -join ', '
L "Windows: $fg"
$samples = for ($i = 0; $i -lt 12; $i++) { [int]([Idle]::Ms() / 1000); Start-Sleep 5 }
L "Idle seconds every 5 s: $($samples -join ' ')"
$resets = 0; for ($i = 1; $i -lt $samples.Count; $i++) { if ($samples[$i] -lt $samples[$i - 1]) { $resets++ } }
L $(if ($resets) { "Idle timer reset $resets time(s) in 60 s: something sends input (kiosk focus key, remote, mouse jiggle...)" } else { 'Idle timer grows normally: the screensaver should start after the timeout (check powercfg /requests as admin)' })
