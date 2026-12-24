using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

// "Poker": presses F15 on the lock screen of the console session, which wakes the display and brings the
// credential UI, where the HtpcCredentialProvider tile (armed) signs in automatically.
//  - Service side (SYSTEM, session 0): LaunchInConsole() starts this exe again with "--poke" in the console
//    session, on winsta0\winlogon (duplicated SYSTEM token with the session id changed).
//  - Helper side (--poke): RunHelper() only acts when the input desktop is the lock screen.
// Findings: the clock screen is LockApp on the "Default" desktop; only a real non-modifier key dismisses it
// (Shift does not, F15 does); SendInput with a scan code works where keybd_event does not; mouse input is denied.
static class Poker
{
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll", SetLastError = true)] static extern bool CloseDesktop(IntPtr h);
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool GetUserObjectInformation(IntPtr h, int idx, StringBuilder buf, int len, out int needed);
    [DllImport("user32.dll", SetLastError = true)] static extern bool SetThreadDesktop(IntPtr h);

    [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public UIntPtr extra; }
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort vk, scan; public uint flags, time; public UIntPtr extra; }
    [StructLayout(LayoutKind.Explicit)] struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public INPUTUNION u; }
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, INPUT[] inputs, int size);

    /// <returns>0 = key sent, 10 = not locked (nothing done), other = error</returns>
    public static int RunHelper()
    {
        var h = OpenInputDesktop(0, false, 0x000F01FF /* DESKTOP_ALL */);
        if (h == IntPtr.Zero) return 2;
        try
        {
            var sb = new StringBuilder(256);
            if (!GetUserObjectInformation(h, 2 /* UOI_NAME */, sb, sb.Capacity * 2, out _)) return 3;
            var name = sb.ToString();
            var mySession = Process.GetCurrentProcess().SessionId;
            bool locked = name.Equals("Winlogon", StringComparison.OrdinalIgnoreCase)
                || (name.Equals("Default", StringComparison.OrdinalIgnoreCase) && Process.GetProcessesByName("LockApp").Any(p => p.SessionId == mySession));
            if (!locked) return 10;
            if (!SetThreadDesktop(h)) return 4;
            int err = Key(0x64, false); Thread.Sleep(60); err |= Key(0x64, true);   // F15 scan code
            return err == 0 ? 0 : 1000 + err;
        }
        finally { CloseDesktop(h); }
    }

    static int Key(ushort scan, bool up)
    {
        var input = new INPUT { type = 1, u = new INPUTUNION { ki = new KEYBDINPUT { scan = scan, flags = 0x0008 /* SCANCODE */ | (up ? 0x0002u : 0u) } } };
        return SendInput(1, [input], Marshal.SizeOf<INPUT>()) == 0 ? Marshal.GetLastWin32Error() : 0;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO
    {
        public int cb; public string? lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

    [DllImport("kernel32.dll")] static extern uint WTSGetActiveConsoleSessionId();
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr proc, uint access, out IntPtr tok);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool DuplicateTokenEx(IntPtr tok, uint access, IntPtr attrs, int impLevel, int type, out IntPtr dup);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr tok, int cls, ref uint info, int len);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcessAsUser(IntPtr tok, string? app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string? dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out uint code);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    /// <summary>Runs "--poke" in the console session on winsta0\winlogon and returns its exit code.</summary>
    public static int LaunchInConsole(string exePath)
    {
        var session = WTSGetActiveConsoleSessionId();
        if (session == 0xFFFFFFFF) throw new InvalidOperationException("no active console session");
        if (!OpenProcessToken(Process.GetCurrentProcess().Handle, 0xF01FF, out var tok)) throw new Win32Exception();
        IntPtr dup = IntPtr.Zero;
        try
        {
            if (!DuplicateTokenEx(tok, 0x02000000, IntPtr.Zero, 2 /* SecurityImpersonation */, 1 /* TokenPrimary */, out dup)) throw new Win32Exception();
            if (!SetTokenInformation(dup, 12 /* TokenSessionId */, ref session, sizeof(uint))) throw new Win32Exception();
            var si = new STARTUPINFO { cb = Marshal.SizeOf<STARTUPINFO>(), lpDesktop = @"winsta0\winlogon" };
            var cmd = new StringBuilder($"\"{exePath}\" --poke");
            if (!CreateProcessAsUser(dup, null, cmd, IntPtr.Zero, IntPtr.Zero, false, 0x08000000 /* CREATE_NO_WINDOW */, IntPtr.Zero, null, ref si, out var pi)) throw new Win32Exception();
            try
            {
                if (WaitForSingleObject(pi.hProcess, 8000) != 0) return -1;
                GetExitCodeProcess(pi.hProcess, out var code);
                return (int)code;
            }
            finally { CloseHandle(pi.hThread); CloseHandle(pi.hProcess); }
        }
        finally { CloseHandle(tok); if (dup != IntPtr.Zero) CloseHandle(dup); }
    }
}
