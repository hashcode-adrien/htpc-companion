using System.Net;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Extensions.Logging.EventLog;

// HtpcUnlock: lets Home Assistant unlock the HTPC session.
//  - HTTP <ApiPort> (allow-listed IPs + API key): POST /unlock/arm, POST /unlock/disarm, GET /unlock/status.
//  - Named pipe "HtpcCompanion.Unlock" (SYSTEM only, PipeBroker.cs): the lock screen module (HtpcCredentialProvider, loaded
//    by LogonUI) asks whether an unlock is armed and claims the password, ONLY while armed (one shot, time limited).
// Secrets: %ProgramData%\HtpcCompanion\secrets\{unlock-settings.json, unlock-credential.bin} (SYSTEM + Administrators).

var dataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "HtpcCompanion", "secrets");
var credentialFile = Path.Combine(dataDir, "unlock-credential.bin");
switch (args.FirstOrDefault())
{
    case "--poke": return Poker.RunHelper();
    case "set-password":
        try { return CredentialStore.SetPassword(args, credentialFile); }
        catch (Exception ex) { Console.Error.WriteLine($"Password not stored: {ex.Message}"); return 1; }
    case "--help" or "-h" or "/?":
        Console.WriteLine("HtpcUnlock                                 run the service (or in a console for debugging)\n" +
                          "HtpcUnlock set-password --user DOMAIN\\user  store the HTPC user's password (read from stdin)");
        return 0;
}

var builder = WebApplication.CreateBuilder(args);
builder.Host.UseWindowsService(o => o.ServiceName = "HtpcUnlock");
builder.Configuration.AddJsonFile(Path.Combine(dataDir, "unlock-settings.json"), optional: false, reloadOnChange: false);
var cfg = builder.Configuration;
var apiKey = cfg["ApiKey"] is { Length: >= 32 } k ? k : throw new InvalidOperationException("ApiKey missing or too short");
var allowed = (cfg["AllowedIps"] ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).Select(IPAddress.Parse).ToArray();
var apiPort = int.Parse(cfg["ApiPort"] ?? "5098");
var defaultArm = int.Parse(cfg["ArmSeconds"] ?? "60");
var pokeEnabled = !string.Equals(cfg["Poke"], "false", StringComparison.OrdinalIgnoreCase);
var disconnectOthers = !string.Equals(cfg["DisconnectOtherSessions"], "false", StringComparison.OrdinalIgnoreCase);

var store = new CredentialStore(credentialFile);
var companionRoot = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "HtpcCompanion");
var configAdmin = new ConfigAdmin(companionRoot, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "HtpcCompanion"));
var adminKeyHash = cfg["AdminApiKey"] is { Length: >= 32 } ak ? SHA256.HashData(Encoding.UTF8.GetBytes(ak)) : null;

builder.WebHost.UseUrls($"http://0.0.0.0:{apiPort}");
builder.Logging.AddEventLog(s => s.SourceName = "HtpcUnlock");
builder.Logging.AddFilter<EventLogLoggerProvider>("Program", LogLevel.Information);
builder.Logging.AddFilter<EventLogLoggerProvider>("PipeBroker", LogLevel.Information);

var gate = new UnlockGate();
builder.Services.AddSingleton(gate);
builder.Services.AddSingleton(store);
builder.Services.AddHostedService<PipeBroker>();

var app = builder.Build();
var keyHash = SHA256.HashData(Encoding.UTF8.GetBytes(apiKey));
var pokeLock = new SemaphoreSlim(1, 1);
if (store.Current is null) app.Logger.LogWarning("No password stored: set it from the settings page or Set-UnlockPassword.ps1 (unlock requests will be refused)");

IResult? Auth(HttpContext ctx, ILogger log)
{
    var ip = ctx.Connection.RemoteIpAddress?.MapToIPv4();
    if (ip is null || !allowed.Contains(ip)) { log.LogWarning("Refused IP {Ip}", ip); return Results.StatusCode(403); }
    var given = SHA256.HashData(Encoding.UTF8.GetBytes(ctx.Request.Headers["X-Api-Key"].ToString()));
    if (!CryptographicOperations.FixedTimeEquals(given, keyHash)) { log.LogWarning("Invalid API key from {Ip}", ip); return Results.StatusCode(401); }
    return null;
}

// Settings page (Plex Remote on this machine): loopback only, separate key, never the Home Assistant one.
IResult? AdminAuth(HttpContext ctx, ILogger log)
{
    if (adminKeyHash is null) return Results.NotFound();
    var ip = ctx.Connection.RemoteIpAddress;
    if (ip is null || !IPAddress.IsLoopback(ip)) { log.LogWarning("Admin API refused for {Ip}", ip); return Results.StatusCode(403); }
    var given = SHA256.HashData(Encoding.UTF8.GetBytes(ctx.Request.Headers["X-Api-Key"].ToString()));
    if (!CryptographicOperations.FixedTimeEquals(given, adminKeyHash)) { log.LogWarning("Invalid admin key"); return Results.StatusCode(401); }
    return null;
}

app.MapPost("/unlock/arm", (HttpContext c, ILogger<Program> l, int? seconds) =>
{
    if (Auth(c, l) is { } denied) return denied;
    var client = store.Current;
    if (client is null) return Results.Conflict(new { error = "no password stored" });
    var s = Math.Clamp(seconds ?? defaultArm, 5, 300);
    // Target session already unlocked: touch nothing (no arming, no disconnection of other sessions).
    try
    {
        if (Sessions.IsAlreadyUnlocked(client.User, out var det))
        {
            l.LogInformation("Session already unlocked ({D}): arming skipped", det);
            return Results.Ok(new { armed = false, alreadyUnlocked = true });
        }
        l.LogInformation("Session locked or inactive ({D}): arming", det);
    }
    catch (Exception ex) { l.LogError("Lock detection failed, arming anyway: {M}", ex.Message); }
    if (disconnectOthers)
    {
        try { foreach (var d in Sessions.DisconnectOthers(client.User)) l.LogWarning("Disconnected session (avoids 'another user is signed in'): {S}", d); }
        catch (Exception ex) { l.LogError("Could not disconnect other sessions: {M}", ex.Message); }
    }
    gate.Arm(TimeSpan.FromSeconds(s));
    l.LogInformation("Unlock armed for {S}s by {Ip}", s, c.Connection.RemoteIpAddress);
    if (pokeEnabled) _ = PokeLoop(gate, pokeLock, l);
    return Results.Accepted(value: new { armed = true, seconds = s, poke = pokeEnabled });
});
app.MapPost("/unlock/disarm", (HttpContext c, ILogger<Program> l) =>
{
    if (Auth(c, l) is { } denied) return denied;
    gate.Disarm(); l.LogInformation("Unlock disarmed by {Ip}", c.Connection.RemoteIpAddress);
    return Results.Ok(new { armed = false });
});
app.MapGet("/unlock/status", (HttpContext c, ILogger<Program> l) =>
{
    if (Auth(c, l) is { } denied) return denied;
    bool? unlocked = null;
    var client = store.Current;
    if (client is not null) try { unlocked = Sessions.IsAlreadyUnlocked(client.User, out _); } catch { }
    return Results.Ok(new { configured = client is not null, armed = gate.IsArmed, secondsLeft = gate.SecondsLeft, lastUnlockUtc = gate.LastUnlockUtc, sessionUnlocked = unlocked });
});

app.MapGet("/admin/config", (HttpContext c, ILogger<Program> l) =>
{
    if (AdminAuth(c, l) is { } denied) return denied;
    var current = store.Current;
    return Results.Ok(new { config = configAdmin.Read(), passwordUser = current?.User, apiPort });
});
app.MapPut("/admin/config", (HttpContext c, ILogger<Program> l, System.Text.Json.Nodes.JsonObject config) =>
{
    if (AdminAuth(c, l) is { } denied) return denied;
    try
    {
        var parts = configAdmin.Save(config);
        l.LogInformation("Configuration changed from the settings page; applying: {P}", parts.Length > 0 ? string.Join(", ", parts) : "nothing");
        return Results.Ok(new { parts });
    }
    catch (ArgumentException e) { return Results.Problem(title: e.Message, statusCode: 400); }
    catch (InvalidOperationException e) { return Results.Problem(title: e.Message, statusCode: 409); }
});
app.MapGet("/admin/apply", (HttpContext c, ILogger<Program> l) =>
    AdminAuth(c, l) ?? Results.Ok(configAdmin.Status()));
app.MapPut("/admin/password", (HttpContext c, ILogger<Program> l, PasswordRequest request) =>
{
    if (AdminAuth(c, l) is { } denied) return denied;
    var user = configAdmin.Read()["HtpcUser"]?.GetValue<string>() ?? "";
    try { store.Set(user, request.Password); }
    catch (ArgumentException e) { return Results.Problem(title: e.Message, statusCode: 400); }
    l.LogInformation("Unlock password stored for {U} from the settings page", CredentialStore.NormalizeUser(user));
    return Results.NoContent();
});

app.Run();
return 0;

// While armed: press F15 on the lock screen every 3 s (wakes the display and triggers the unlock request).
static async Task PokeLoop(UnlockGate gate, SemaphoreSlim only, ILogger log)
{
    if (!await only.WaitAsync(0)) return;
    try
    {
        var exe = Environment.ProcessPath!;
        await Task.Delay(1000);
        var unlock0 = gate.LastUnlockUtc;
        for (int i = 0; i < 40 && gate.IsArmed && gate.LastUnlockUtc == unlock0; i++)
        {
            try
            {
                var code = await Task.Run(() => Poker.LaunchInConsole(exe));
                if (code == 0) log.LogInformation("Key sent to the lock screen (try {I})", i + 1);
                else if (code == 10) { log.LogInformation("Session unlocked: no key sent"); break; }
                else log.LogWarning("Key helper exit code {C}", code);
            }
            catch (Exception ex) { log.LogError("Key helper failed: {M}", ex.Message); break; }
            await Task.Delay(3000);
        }
    }
    finally { only.Release(); }
}

record PasswordRequest(string Password);

sealed class UnlockGate
{
    readonly Lock _l = new(); DateTime _until = DateTime.MinValue;
    public DateTime? LastUnlockUtc { get; private set; }
    public void Arm(TimeSpan d) { lock (_l) _until = DateTime.UtcNow + d; }
    public void Disarm() { lock (_l) _until = DateTime.MinValue; }
    public bool IsArmed { get { lock (_l) return DateTime.UtcNow < _until; } }
    public int SecondsLeft { get { lock (_l) return Math.Max(0, (int)(_until - DateTime.UtcNow).TotalSeconds); } }
    public bool TryConsume() { lock (_l) { if (DateTime.UtcNow >= _until) return false; _until = DateTime.MinValue; LastUnlockUtc = DateTime.UtcNow; return true; } }
}
