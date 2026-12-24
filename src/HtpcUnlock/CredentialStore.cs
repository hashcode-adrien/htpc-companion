using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

// The HTPC user's Windows password, for the lock screen module (HtpcCredentialProvider).
// File: %ProgramData%\HtpcCompanion\secrets\unlock-credential.bin, DPAPI (machine scope) + ACL SYSTEM and Administrators
// (the secrets folder). Written after checking the password with LogonUser: "HtpcUnlock set-password"
// (Set-UnlockPassword.ps1) or PUT /admin/password (settings web page).
sealed record StoredCredential(string User, string Password);

sealed class CredentialStore(string path)
{
    static readonly byte[] Entropy = Encoding.UTF8.GetBytes("HtpcCompanion.Unlock.v1");
    readonly Lock _gate = new();
    StoredCredential? _current = Load(path);

    public StoredCredential? Current { get { lock (_gate) return _current; } }

    static StoredCredential? Load(string path)
    {
        if (!File.Exists(path)) return null;
        byte[] json;
        try { json = ProtectedData.Unprotect(File.ReadAllBytes(path), Entropy, DataProtectionScope.LocalMachine); }
        catch (CryptographicException) { return null; }   // other machine, or file damaged: set the password again
        try { return JsonSerializer.Deserialize<StoredCredential>(json); }
        catch (JsonException) { return null; }
        finally { CryptographicOperations.ZeroMemory(json); }
    }

    /// <summary>Checks the password with Windows, then stores it. Throws ArgumentException when Windows rejects it.</summary>
    public void Set(string user, string password)
    {
        user = NormalizeUser(user);
        if (string.IsNullOrEmpty(password)) throw new ArgumentException("Empty password");
        Check(user, password);
        var json = JsonSerializer.SerializeToUtf8Bytes(new StoredCredential(user, password));
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllBytes(path, ProtectedData.Protect(json, Entropy, DataProtectionScope.LocalMachine));
        }
        finally { CryptographicOperations.ZeroMemory(json); }
        lock (_gate) _current = new StoredCredential(user, password);
    }

    /// <summary>"Name" or ".\Name" → "COMPUTER\Name" (same rule as Install.ps1 for HtpcUser).</summary>
    public static string NormalizeUser(string user)
    {
        if (user.StartsWith(@".\", StringComparison.Ordinal)) user = user[2..];
        return user.Contains('\\') || user.Contains('@') ? user : $"{Environment.MachineName}\\{user}";
    }

    static void Check(string user, string password)
    {
        string name = user, domain = ".";
        if (user.Contains('\\')) { domain = user[..user.IndexOf('\\')]; name = user[(user.IndexOf('\\') + 1)..]; }
        else if (user.Contains('@')) domain = null!;
        if (LogonUser(name, domain, password, 2 /* INTERACTIVE */, 0, out var token)) { CloseHandle(token); return; }
        var error = Marshal.GetLastWin32Error();
        // 1326: wrong user name or password. Other errors (logon type not granted...) do not prove the password wrong.
        if (error == 1326) throw new ArgumentException($"Wrong password for {user}");
        Console.Error.WriteLine($"Warning: password not checked ({new Win32Exception(error).Message})");
    }

    /// <summary>"set-password --user DOMAIN\user": password read from stdin.</summary>
    public static int SetPassword(string[] args, string path)
    {
        var i = Array.IndexOf(args, "--user");
        var user = i >= 0 && i + 1 < args.Length ? args[i + 1] : throw new ArgumentException("--user DOMAIN\\user is required");
        new CredentialStore(path).Set(user, Console.In.ReadLine() ?? "");
        Console.WriteLine($"Password stored for {NormalizeUser(user)}: {path}");
        return 0;
    }

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool LogonUser(string user, string? domain, string password, int type, int provider, out IntPtr token);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
}
