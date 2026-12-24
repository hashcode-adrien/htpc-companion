# Puts the app of the current kiosk mode in real full screen (HTPC session). Called by Home Assistant after launch.
# Real full screen = covers the monitor AND has no caption (the kiosk can stretch a normal window, which is not enough).
# Tries Alt+Enter (Plex HTPC) then F11. Log: logs\fullscreen.log
. "$PSScriptRoot\Common.ps1"
function L($m) { Write-HtpcLog fullscreen $m }
$cfg = Get-HtpcConfig
$mode = Get-KioskMode; if (-not $mode) { $mode = [string]$cfg.Kiosk.DefaultMode }
$app = $cfg.Kiosk.Apps.$mode
if (-not $app) { L "No app for mode '$mode'"; exit 0 }
Add-Type -TypeDefinition @"
using System;using System.Runtime.InteropServices;
public class FS{
 public delegate bool EnumProc(IntPtr h,IntPtr l);
 [DllImport("user32.dll")]public static extern bool EnumWindows(EnumProc p,IntPtr l);
 [DllImport("user32.dll")]public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out RECT r);
 [DllImport("user32.dll")]public static extern IntPtr MonitorFromWindow(IntPtr h,uint f);
 [DllImport("user32.dll")]public static extern bool GetMonitorInfo(IntPtr m,ref MONITORINFO i);
 [DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);
 [DllImport("user32.dll")]public static extern bool ShowWindowAsync(IntPtr h,int c);
 [DllImport("user32.dll")]public static extern void keybd_event(byte vk,byte sc,uint f,UIntPtr e);
 [DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")]public static extern bool AttachThreadInput(uint a,uint b,bool f);
 [DllImport("kernel32.dll")]public static extern uint GetCurrentThreadId();
 [DllImport("user32.dll")]public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int cx,int cy,uint f);
 [DllImport("user32.dll")]public static extern bool BringWindowToTop(IntPtr h);
 [DllImport("user32.dll")]public static extern int GetWindowTextLength(IntPtr h);
 [DllImport("user32.dll")]public static extern int GetClassName(IntPtr h,System.Text.StringBuilder s,int n);
 [DllImport("user32.dll")]public static extern int GetWindowLong(IntPtr h,int i);
 [StructLayout(LayoutKind.Sequential)]public struct RECT{public int L,T,R,B;}
 [StructLayout(LayoutKind.Sequential)]public struct MONITORINFO{public int cb;public RECT mon,work;public uint flags;}
 public static int MinimizeOthers(uint[] pids,IntPtr keep){int n=0;
  EnumWindows((h,l)=>{uint p;GetWindowThreadProcessId(h,out p);if(h==keep||Array.IndexOf(pids,p)>=0||!IsWindowVisible(h)||GetWindowTextLength(h)==0)return true;
   if((GetWindowLong(h,-20)&0x80)!=0)return true;
   var sb=new System.Text.StringBuilder(64);GetClassName(h,sb,64);string c=sb.ToString();
   if(c=="Progman"||c=="WorkerW"||c=="Shell_TrayWnd"||c=="Shell_SecondaryTrayWnd")return true;
   ShowWindowAsync(h,6);n++;return true;},IntPtr.Zero);return n;}
 public static bool ForceFront(IntPtr h){
  IntPtr fg=GetForegroundWindow();uint d;uint ft=fg==IntPtr.Zero?0:GetWindowThreadProcessId(fg,out d);uint me=GetCurrentThreadId();
  bool at=ft!=0&&ft!=me&&AttachThreadInput(me,ft,true);
  keybd_event(0x12,0x38,0,UIntPtr.Zero);keybd_event(0x12,0x38,2,UIntPtr.Zero);
  ShowWindow(h,9);
  SetWindowPos(h,(IntPtr)(-1),0,0,0,0,3);SetWindowPos(h,(IntPtr)(-2),0,0,0,0,3);
  BringWindowToTop(h);SetForegroundWindow(h);
  if(at)AttachThreadInput(me,ft,false);
  return GetForegroundWindow()==h;}
 public static IntPtr FindMain(uint[] pids){
  IntPtr best=IntPtr.Zero;long area=0;
  EnumWindows((h,l)=>{uint p;GetWindowThreadProcessId(h,out p);if(Array.IndexOf(pids,p)<0||!IsWindowVisible(h))return true;
   RECT r;GetWindowRect(h,out r);long a=(long)(r.R-r.L)*(r.B-r.T);if(best==IntPtr.Zero||a>area){area=a;best=h;}return true;},IntPtr.Zero);
  return best;}
 public static bool IsFull(IntPtr h){
  RECT r;GetWindowRect(h,out r);MONITORINFO mi=new MONITORINFO();mi.cb=Marshal.SizeOf(typeof(MONITORINFO));
  GetMonitorInfo(MonitorFromWindow(h,2),ref mi);
  bool noCaption=(GetWindowLong(h,-16)&0xC00000)!=0xC00000;
  return noCaption&&r.L<=mi.mon.L+2&&r.T<=mi.mon.T+2&&r.R>=mi.mon.R-2&&r.B>=mi.mon.B-2;}
 public static void Key(byte vk,bool alt){
  if(alt)keybd_event(0x12,0x38,0,UIntPtr.Zero);keybd_event(vk,0,0,UIntPtr.Zero);keybd_event(vk,0,2,UIntPtr.Zero);if(alt)keybd_event(0x12,0x38,2,UIntPtr.Zero);}
}
"@
$h = [IntPtr]::Zero; $pids = @()
for ($i = 0; $i -lt 30 -and $h -eq [IntPtr]::Zero; $i++) {
    $pids = @(Get-Process -Name $app.Processes -ErrorAction SilentlyContinue | ForEach-Object { [uint32]$_.Id })
    if ($pids.Count) { $h = [FS]::FindMain([uint32[]]$pids) }
    if ($h -eq [IntPtr]::Zero) { Start-Sleep 1 }
}
if ($h -eq [IntPtr]::Zero) { L "$mode window not found"; exit 1 }
Start-Sleep 2
L "Windows minimized: $([FS]::MinimizeOthers([uint32[]]$pids, $h))"
Start-Sleep -Milliseconds 800
$fg = $false
for ($k = 0; $k -lt 5 -and -not $fg; $k++) { $fg = [FS]::ForceFront($h); if (-not $fg) { Start-Sleep -Milliseconds 700 } }
L "Foreground: $fg"
if ([FS]::IsFull($h)) { L 'Already full screen'; exit 0 }
foreach ($try in @(@{ n = 'Alt+Enter'; vk = 0x0D; alt = $true }, @{ n = 'F11'; vk = 0x7A; alt = $false })) {
    [FS]::Key([byte]$try.vk, $try.alt); Start-Sleep 2
    if ([FS]::IsFull($h)) { L "Full screen via $($try.n)"; exit 0 }
    L "No effect: $($try.n)"
}
L 'Failed: still not full screen'; exit 2
