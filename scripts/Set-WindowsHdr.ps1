# HTPC session: turns Windows HDR ("advanced color") on or off on every display that supports it.
# The setting persists across reboots. Log: logs\hdr.log
param([ValidateSet('on', 'off')][string]$State = 'on')
. "$PSScriptRoot\Common.ps1"
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class Hdr {
  [StructLayout(LayoutKind.Sequential)] public struct LUID { public uint L; public int H; }
  [StructLayout(LayoutKind.Sequential)] public struct SRC { public LUID a; public uint id; public uint mi; public uint st; }
  [StructLayout(LayoutKind.Sequential)] public struct TGT { public LUID a; public uint id; public uint mi; public uint ot; public uint rot; public uint sc; public uint n, d; public uint so; public uint ta; public uint st; }
  [StructLayout(LayoutKind.Sequential)] public struct PATH { public SRC s; public TGT t; public uint f; }
  [StructLayout(LayoutKind.Sequential)] public struct HDR { public uint type; public uint size; public LUID a; public uint id; }
  [StructLayout(LayoutKind.Sequential)] public struct ACI { public HDR h; public uint v; public uint cs; public uint bits; }
  [StructLayout(LayoutKind.Sequential)] public struct SET { public HDR h; public uint v; }
  [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint f, out uint p, out uint m);
  [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint f, ref uint p, [Out] byte[] paths, ref uint m, [Out] byte[] modes, IntPtr t);
  [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref ACI i);
  [DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(ref SET i);
  static ACI Get(PATH pa) { ACI a = new ACI(); a.h.type = 9; a.h.size = (uint)Marshal.SizeOf(typeof(ACI)); a.h.a = pa.t.a; a.h.id = pa.t.id; DisplayConfigGetDeviceInfo(ref a); return a; }
  public static string Run(bool on) {
    uint p, m; GetDisplayConfigBufferSizes(2, out p, out m);   // QDC_ONLY_ACTIVE_PATHS
    int ps = Marshal.SizeOf(typeof(PATH));
    byte[] pb = new byte[p * ps], mb = new byte[m * 64];
    if (QueryDisplayConfig(2, ref p, pb, ref m, mb, IntPtr.Zero) != 0) return "QueryDisplayConfig failed";
    string r = "";
    GCHandle g = GCHandle.Alloc(pb, GCHandleType.Pinned);
    try {
      for (int i = 0; i < p; i++) {
        PATH pa = (PATH)Marshal.PtrToStructure(IntPtr.Add(g.AddrOfPinnedObject(), i * ps), typeof(PATH));
        ACI a = Get(pa); bool sup = (a.v & 1) != 0, en = (a.v & 2) != 0;
        r += "display " + pa.t.id + " supported=" + sup + " before=" + en;
        if (sup && en != on) {
          SET s = new SET(); s.h.type = 10; s.h.size = (uint)Marshal.SizeOf(typeof(SET)); s.h.a = pa.t.a; s.h.id = pa.t.id; s.v = on ? 1u : 0u;
          int rc = DisplayConfigSetDeviceInfo(ref s);
          System.Threading.Thread.Sleep(1500);
          r += " rc=" + rc + " after=" + ((Get(pa).v & 2) != 0);
        }
        r += "\n";
      }
    } finally { g.Free(); }
    return r;
  }
}
'@
Write-HtpcLog hdr ("HDR $State requested`n" + [Hdr]::Run($State -eq 'on'))
