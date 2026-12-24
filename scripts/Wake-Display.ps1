# Wakes the display (HTPC session). Called by Home Assistant before switching the TV input.
Add-Type @"
using System;using System.Runtime.InteropServices;
public class Wake{
[DllImport("user32.dll")]public static extern IntPtr SendMessage(IntPtr h,int m,IntPtr w,IntPtr l);
[DllImport("user32.dll")]public static extern void mouse_event(uint f,int dx,int dy,uint d,UIntPtr e);
[DllImport("kernel32.dll")]public static extern uint SetThreadExecutionState(uint f);
}
"@
[Wake]::SetThreadExecutionState(0x80000003) | Out-Null                           # ES_CONTINUOUS | SYSTEM | DISPLAY
[Wake]::SendMessage([IntPtr]0xFFFF, 0x112, [IntPtr]0xF170, [IntPtr](-1)) | Out-Null # SC_MONITORPOWER on
[Wake]::mouse_event(1, 1, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 100
[Wake]::mouse_event(1, -1, 0, 0, [UIntPtr]::Zero)
[Wake]::SetThreadExecutionState(0x80000000) | Out-Null
