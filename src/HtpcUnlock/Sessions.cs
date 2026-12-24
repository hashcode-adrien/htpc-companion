using System.Diagnostics;
using System.Runtime.InteropServices;

static class Sessions
{
    const int WTSActive = 0, WTSConnected = 1, WTSUserName = 5;

    [StructLayout(LayoutKind.Sequential)]
    struct WTS_SESSION_INFO { public int SessionId; public IntPtr WinStationName; public int State; }
    [DllImport("wtsapi32.dll", SetLastError = true)]
    static extern bool WTSEnumerateSessions(IntPtr h, int r, int v, out IntPtr p, out int count);
    [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr p);
    [DllImport("wtsapi32.dll", SetLastError = true)]
    static extern bool WTSQuerySessionInformation(IntPtr h, int sid, int cls, out IntPtr buf, out int len);
    [DllImport("wtsapi32.dll", SetLastError = true)]
    static extern bool WTSDisconnectSession(IntPtr h, int sid, bool wait);

    static string ShortName(string user) => user.Contains('\\') ? user[(user.LastIndexOf('\\') + 1)..] : user;

    static IEnumerable<(int id, int state, string user)> Enumerate()
    {
        var list = new List<(int, int, string)>();
        if (!WTSEnumerateSessions(IntPtr.Zero, 0, 1, out var p, out var n)) return list;
        try
        {
            var size = Marshal.SizeOf<WTS_SESSION_INFO>();
            for (int i = 0; i < n; i++)
            {
                var s = Marshal.PtrToStructure<WTS_SESSION_INFO>(p + i * size);
                if (s.SessionId == 0) continue;
                if (!WTSQuerySessionInformation(IntPtr.Zero, s.SessionId, WTSUserName, out var b, out _)) continue;
                var user = Marshal.PtrToStringUni(b) ?? ""; WTSFreeMemory(b);
                list.Add((s.SessionId, s.State, user));
            }
        }
        finally { WTSFreeMemory(p); }
        return list;
    }

    /// <summary>
    /// Disconnects (does NOT log off) active sessions of other users, so Windows does not show
    /// "another user is signed in" on the HTPC lock screen. Their programs keep running.
    /// </summary>
    public static List<string> DisconnectOthers(string targetUser)
    {
        var target = ShortName(targetUser);
        var done = new List<string>();
        foreach (var (id, state, user) in Enumerate())
        {
            if (state != WTSActive && state != WTSConnected) continue;
            if (user.Length == 0 || user.Equals(target, StringComparison.OrdinalIgnoreCase)) continue;
            if (WTSDisconnectSession(IntPtr.Zero, id, true)) done.Add($"{user} (session {id})");
        }
        return done;
    }

    /// <summary>
    /// True when the target user's session is active and shows no lock screen (no LogonUI.exe in that session).
    /// WTSINFOEX.SessionFlags is unreliable across Windows builds; LogonUI presence is not.
    /// </summary>
    public static bool IsAlreadyUnlocked(string targetUser, out string detail)
    {
        var target = ShortName(targetUser);
        foreach (var (id, state, user) in Enumerate())
        {
            if (!user.Equals(target, StringComparison.OrdinalIgnoreCase)) continue;
            if (state != WTSActive) { detail = $"session {id} state {state} (not active)"; return false; }
            bool logonUi = Process.GetProcessesByName("LogonUI").Any(x => x.SessionId == id);
            detail = $"session {id} active, LogonUI={(logonUi ? "yes" : "no")}";
            return !logonUi;
        }
        detail = "target session not found";
        return false;
    }
}
