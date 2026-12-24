using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

// Configuration from a settings web page (Plex Remote, through its own PIN-protected API): read and write
// %ProgramData%\HtpcCompanion\config.json, then apply the changed parts with the installed copy of Install.ps1
// (%ProgramFiles%\HtpcCompanion\setup, admin-only), run as SYSTEM by scripts\Apply-Config.ps1. Only from 127.0.0.1,
// with AdminApiKey (unlock-settings.json), never with the Home Assistant key.
sealed partial class ConfigAdmin(string root, string programDir)
{
    readonly string _config = Path.Combine(root, "config.json");
    readonly string _status = Path.Combine(root, "state", "apply-status.json");
    readonly string _log = Path.Combine(root, "logs", "apply.log");
    readonly Lock _gate = new();
    Process? _running;

    static readonly JsonSerializerOptions Indented = new() { WriteIndented = true };

    /// <summary>Install.ps1 component for each top-level section (Plex and Output are read by the kiosk and the screensaver tasks).</summary>
    static readonly Dictionary<string, string[]> Components = new(StringComparer.OrdinalIgnoreCase)
    {
        ["HtpcUser"] = ["Kiosk", "Screensaver", "Power", "Unlock", "SystemBridge"],
        ["Kiosk"] = ["Kiosk"],
        ["Plex"] = ["Kiosk"],
        ["Output"] = ["Screensaver"],
        ["Screensaver"] = ["Screensaver"],
        ["Power"] = ["Power"],
        ["Unlock"] = ["Unlock"],
        ["SystemBridge"] = ["SystemBridge"],
    };

    public JsonNode Read() => JsonNode.Parse(File.ReadAllText(_config)) ?? new JsonObject();

    /// <summary>Validates, writes (previous file kept as config.json.bak) and starts applying the changed parts.</summary>
    public string[] Save(JsonObject next)
    {
        Validate(next);
        var current = Read().AsObject();
        var parts = next.Select(p => p.Key).Union(current.Select(p => p.Key))
            .Where(k => !JsonNode.DeepEquals(current[k], next[k]))
            .SelectMany(k => Components.TryGetValue(k, out var c) ? c : [])
            .Distinct().ToArray();
        lock (_gate)
        {
            if (_running is { HasExited: false }) throw new InvalidOperationException("Changes are still being applied");
            File.Copy(_config, _config + ".bak", overwrite: true);
            File.WriteAllText(_config, next.ToJsonString(Indented));
            if (parts.Length > 0) Start(parts);
        }
        return parts;
    }

    void Start(string[] parts)
    {
        var script = Path.Combine(root, "scripts", "Apply-Config.ps1");
        var install = Path.Combine(programDir, "setup", "Install.ps1");
        if (!File.Exists(install)) throw new InvalidOperationException("Installed setup copy missing: run Install.ps1 once as administrator");
        var psi = new ProcessStartInfo("powershell.exe")
        {
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        foreach (var a in new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script, "-Install", install, "-ConfigPath", _config, "-Only", string.Join(",", parts) })
            psi.ArgumentList.Add(a);
        _running = Process.Start(psi);
    }

    /// <summary>Last apply: written by Apply-Config.ps1 (survives a restart of this service, which the Unlock part does).</summary>
    public object Status()
    {
        JsonNode? status = null;
        try { if (File.Exists(_status)) status = JsonNode.Parse(File.ReadAllText(_status)); } catch (Exception e) when (e is IOException or JsonException) { }
        string[] tail = [];
        try { if (File.Exists(_log)) tail = File.ReadAllLines(_log).TakeLast(40).ToArray(); } catch (IOException) { }
        return new { status, log = tail };
    }

    /// <summary>Values reused in file names, task principals and paths run as SYSTEM: refused when malformed.</summary>
    static void Validate(JsonObject c)
    {
        string Text(JsonNode? n, string name) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : throw new ArgumentException($"{name}: text expected");
        if (!AccountName().IsMatch(Text(c["HtpcUser"], "HtpcUser"))) throw new ArgumentException("HtpcUser: invalid account name");
        if (c["Kiosk"]?["Apps"] is JsonObject apps)
        {
            foreach (var (mode, _) in apps)
                if (!ModeName().IsMatch(mode) || mode.Equals("off", StringComparison.OrdinalIgnoreCase))
                    throw new ArgumentException($"Kiosk mode '{mode}': letters, digits, - and _ only ('off' is reserved)");
            var def = c["Kiosk"]?["DefaultMode"];
            if (def is not null && !apps.ContainsKey(Text(def, "Kiosk.DefaultMode"))) throw new ArgumentException("Kiosk.DefaultMode: unknown mode");
        }
        if (c["Unlock"]?["HomeAssistantIp"] is { } ip && !System.Net.IPAddress.TryParse(Text(ip, "Unlock.HomeAssistantIp"), out _))
            throw new ArgumentException("Unlock.HomeAssistantIp: IP address expected");
        if (c["Screensaver"]?["AerialSha256"] is { } sha && !Sha256().IsMatch(Text(sha, "Screensaver.AerialSha256")))
            throw new ArgumentException("Screensaver.AerialSha256: 64 hex characters expected");
    }

    [GeneratedRegex(@"^([A-Za-z0-9._-]+\\)?[A-Za-z0-9._ -]{1,20}$")] private static partial Regex AccountName();
    [GeneratedRegex("^[A-Za-z0-9_-]{1,32}$")] private static partial Regex ModeName();
    [GeneratedRegex("^[A-Fa-f0-9]{64}$")] private static partial Regex Sha256();
}
