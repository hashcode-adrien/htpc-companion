# Kiosk manager (runs in the HTPC session, started at logon, no window).
# The app of the current mode (e.g. plex | steam) stays open, full screen, on top and focused; the others are minimized.
# Mode = state\kiosk-mode.txt, written by Home Assistant through ha\Mode-<app>.vbs (System Bridge open_path).
#  - Apps start ON DEMAND only: each write of the mode file is a launch request.
#  - Closed by the user (exit code 0) = not restarted; crash = restarted (3 times / 10 min).
#  - Suspended (taskbar back) in mode "off" or when the session is opened remotely (RDP).
#  - Steps back while the screensaver runs, so it is not hidden behind the app.
. "$PSScriptRoot\Common.ps1"
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\HtpcCompanionKiosk', [ref]$createdNew)
if (-not $createdNew) { exit 0 }
$cfg = Get-HtpcConfig
Add-Type -TypeDefinition @"
using System;using System.Runtime.InteropServices;
public class Kio{
 public delegate bool EnumProc(IntPtr h,IntPtr l);
 [DllImport("user32.dll")]public static extern bool EnumWindows(EnumProc p,IntPtr l);
 [DllImport("user32.dll")]public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")]public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out RECT r);
 [DllImport("user32.dll")]public static extern IntPtr MonitorFromWindow(IntPtr h,uint f);
 [DllImport("user32.dll")]public static extern bool GetMonitorInfo(IntPtr m,ref MONITORINFO i);
 [DllImport("user32.dll")]public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int cx,int cy,uint f);
 [DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);
 [DllImport("user32.dll")]public static extern bool ShowWindowAsync(IntPtr h,int c);
 [DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")]public static extern bool BringWindowToTop(IntPtr h);
 [DllImport("user32.dll")]public static extern bool AttachThreadInput(uint a,uint b,bool f);
 [DllImport("kernel32.dll")]public static extern uint GetCurrentThreadId();
 [DllImport("user32.dll")]public static extern void keybd_event(byte vk,byte sc,uint f,UIntPtr e);
 [DllImport("user32.dll")]public static extern int GetWindowLong(IntPtr h,int i);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindow(string c,string t);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindowEx(IntPtr p,IntPtr a,string c,string t);
 [DllImport("wtsapi32.dll")]public static extern bool WTSQuerySessionInformation(IntPtr h,int sid,int cls,out IntPtr buf,out int len);
 [DllImport("wtsapi32.dll")]public static extern void WTSFreeMemory(IntPtr p);
 [StructLayout(LayoutKind.Sequential)]public struct RECT{public int L,T,R,B;}
 [StructLayout(LayoutKind.Sequential)]public struct MONITORINFO{public int cb;public RECT mon,work;public uint flags;}
 public static IntPtr FindMain(uint[] pids){
  IntPtr best=IntPtr.Zero;long area=0;
  EnumWindows((h,l)=>{uint p;GetWindowThreadProcessId(h,out p);if(Array.IndexOf(pids,p)<0)return true;
   RECT r;GetWindowRect(h,out r);long a=(long)(r.R-r.L)*(r.B-r.T);if(IsWindowVisible(h)||IsIconic(h)){if(best==IntPtr.Zero||a>area){area=a;best=h;}}return true;},IntPtr.Zero);
  return best;}
 public static void Taskbars(bool show){
  IntPtr t=FindWindow("Shell_TrayWnd",null);if(t!=IntPtr.Zero&&IsWindowVisible(t)!=show)ShowWindowAsync(t,show?5:0);
  IntPtr s=IntPtr.Zero;while((s=FindWindowEx(IntPtr.Zero,s,"Shell_SecondaryTrayWnd",null))!=IntPtr.Zero){if(IsWindowVisible(s)!=show)ShowWindowAsync(s,show?5:0);}}
 // True when this session is a remote (RDP) session: protocol 0 = console
 public static bool IsRemote(){
  IntPtr b;int n;if(!WTSQuerySessionInformation(IntPtr.Zero,-1,16,out b,out n))return false;
  int proto=Marshal.ReadInt16(b);WTSFreeMemory(b);return proto!=0;}
 public static bool Cover(IntPtr h){
  if(IsIconic(h)){ShowWindow(h,9);return true;}
  MONITORINFO mi=new MONITORINFO();mi.cb=Marshal.SizeOf(typeof(MONITORINFO));GetMonitorInfo(MonitorFromWindow(h,2),ref mi);
  RECT r;GetWindowRect(h,out r);
  bool full=r.L<=mi.mon.L&&r.T<=mi.mon.T&&r.R>=mi.mon.R&&r.B>=mi.mon.B;
  bool top=(GetWindowLong(h,-20)&0x8)!=0;
  if(full&&top)return false;
  if(full)SetWindowPos(h,(IntPtr)(-1),0,0,0,0,0x10|0x02|0x01);
  else SetWindowPos(h,(IntPtr)(-1),mi.mon.L,mi.mon.T,mi.mon.R-mi.mon.L,mi.mon.B-mi.mon.T,0x10);
  return true;}
 // allowKey: a synthetic Alt press unlocks SetForegroundWindow but RESETS the idle timer (screensaver), so it is rate limited by the caller.
 public static bool Focus(IntPtr h,bool allowKey){
  IntPtr fg=GetForegroundWindow();if(fg==h)return true;
  uint d;uint ft=fg==IntPtr.Zero?0:GetWindowThreadProcessId(fg,out d);uint me=GetCurrentThreadId();
  bool at=ft!=0&&ft!=me&&AttachThreadInput(me,ft,true);
  BringWindowToTop(h);bool ok=SetForegroundWindow(h);
  if(!ok&&allowKey){keybd_event(0x12,0x38,0,UIntPtr.Zero);keybd_event(0x12,0x38,2,UIntPtr.Zero);ok=SetForegroundWindow(h);}
  if(at)AttachThreadInput(me,ft,false);return ok;}
 public static bool Demote(IntPtr h){
  bool changed=false;
  if((GetWindowLong(h,-20)&0x8)!=0){SetWindowPos(h,(IntPtr)(-2),0,0,0,0,0x10|0x02|0x01);changed=true;}
  if(!IsIconic(h)){ShowWindowAsync(h,6);changed=true;}
  return changed;}
}
"@
function L($m) { Write-HtpcLog kiosk $m }
$modeFile = Join-Path $HtpcState 'kiosk-mode.txt'
$apps = @{}
foreach ($p in $cfg.Kiosk.Apps.PSObject.Properties) { $apps[$p.Name.ToLower()] = $p.Value }
$saverProc = if ($cfg.Screensaver.ProcessName) { $cfg.Screensaver.ProcessName } else { 'Aerial*' }
$hideTaskbar = $cfg.Kiosk.HideTaskbar -ne $false

function Get-Ids($name) { @(Get-Process -Name $apps[$name].Processes -ErrorAction SilentlyContinue | ForEach-Object { [uint32]$_.Id }) }
function Start-App($name) {
    $a = $apps[$name]
    if ($a.PlexHtpc) { Set-PlexHtpcIni $cfg }
    try { $child[$name] = Start-Process $a.Launch -PassThru } catch { L "Cannot start $name : $_" }
}

$lastMode = ''; $lastWho = ''; $suspendedWhy = ''; $saverUp = $false; $lastKey = [datetime]::MinValue
$lastReq = if (Test-Path $modeFile) { (Get-Item $modeFile).LastWriteTimeUtc } else { [datetime]::MinValue }
$want = @{}; $child = @{}; $crashes = @{}
foreach ($n in $apps.Keys) { $want[$n] = $false; $child[$n] = $null; $crashes[$n] = @() }
L "Kiosk started (apps: $($apps.Keys -join ', '))"
while ($true) {
    try {
        $mode = Get-KioskMode
        if (-not $mode) { $mode = [string]$cfg.Kiosk.DefaultMode }
        if (-not ($apps.ContainsKey($mode) -or $mode -eq 'off')) { $mode = 'off' }
        $req = if (Test-Path $modeFile) { (Get-Item $modeFile).LastWriteTimeUtc } else { $lastReq }
        if ($req -ne $lastReq) { $lastReq = $req; if ($apps.ContainsKey($mode)) { $want[$mode] = $true; $crashes[$mode] = @(); L "Launch request: $mode" } }

        $why = if ($mode -eq 'off') { 'mode off' } elseif ([Kio]::IsRemote()) { 'remote session' } else { '' }
        if ($why) {
            if ($suspendedWhy -ne $why) { L "Suspended: $why"; $suspendedWhy = $why; $lastMode = '' }
            [Kio]::Taskbars($true); Start-Sleep -Seconds 1; continue
        }
        if ($suspendedWhy) { L "Resumed (was: $suspendedWhy)"; $suspendedWhy = '' }
        if ($mode -ne $lastMode) { L "Mode: $mode"; $lastMode = $mode; $lastWho = '' }

        if (Get-Process -Name $saverProc -ErrorAction SilentlyContinue) {
            if (-not $saverUp) { L 'Screensaver running: kiosk steps back'; $saverUp = $true }
            foreach ($n in $apps.Keys) { $x = Get-Ids $n; if ($x.Count) { $xh = [Kio]::FindMain([uint32[]]$x); if ($xh -ne [IntPtr]::Zero) { [void][Kio]::Demote($xh) } } }
            Start-Sleep -Milliseconds 500; continue
        }
        if ($saverUp) { L 'Screensaver closed: kiosk resumes'; $saverUp = $false }

        $ids = Get-Ids $mode
        if (-not $ids.Count) {
            $c = $child[$mode]
            if ($want[$mode]) { L "Starting $mode"; Start-App $mode; $want[$mode] = $false }
            elseif ($c -and $c.HasExited -and $c.ExitCode -ne 0) {
                $crashes[$mode] = @($crashes[$mode] | Where-Object { ((Get-Date) - $_).TotalMinutes -lt 10 }) + (Get-Date)
                $child[$mode] = $null
                if ($crashes[$mode].Count -le 3) { L "$mode exited with code $($c.ExitCode): restart $($crashes[$mode].Count)/3"; Start-App $mode }
                else { L "$mode crashed too often: waiting for the next request" }
            }
            elseif ($c -and $c.HasExited) { L "$mode closed (code 0): not restarted"; $child[$mode] = $null }
        } else {
            $want[$mode] = $false   # already running: the request is satisfied
            $h = [Kio]::FindMain([uint32[]]$ids)
            if ($h -ne [IntPtr]::Zero) {
                if ([Kio]::Cover($h)) { L "$mode set full screen / on top" }
                $fg = [Kio]::GetForegroundWindow()
                if ($fg -ne $h) {
                    [uint32]$fpid = 0; [void][Kio]::GetWindowThreadProcessId($fg, [ref]$fpid)
                    $pr = Get-Process -Id $fpid -ErrorAction SilentlyContinue
                    $who = "$($pr.Name) (pid $fpid)"
                    if ($who -ne $lastWho) { L "Focus taken by $who -> taking it back"; $lastWho = $who }
                    $allowKey = ((Get-Date) - $lastKey).TotalSeconds -ge 60
                    [void][Kio]::Focus($h, $allowKey)
                    if ($allowKey) { $lastKey = Get-Date }
                } else { $lastWho = '' }
            }
        }
        if ($hideTaskbar) { [Kio]::Taskbars($false) }
        foreach ($o in $apps.Keys) {
            if ($o -eq $mode) { continue }
            $oids = Get-Ids $o
            if ($oids.Count) { $oh = [Kio]::FindMain([uint32[]]$oids); if ($oh -ne [IntPtr]::Zero -and [Kio]::Demote($oh)) { L "$o minimized" } }
        }
    } catch { L "Error: $_" }
    Start-Sleep -Milliseconds 250
}
