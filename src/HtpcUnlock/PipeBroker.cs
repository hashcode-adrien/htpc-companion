using System.IO.Pipes;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;

// Local named pipe "HtpcCompanion.Unlock", SYSTEM only (LogonUI, which loads HtpcCredentialProvider, runs as SYSTEM).
// Not reachable from the network or from user accounts. One line per request (see HtpcCredentialProvider\Broker.cs):
//   STATUS -> "ARMED\t<user>" | "IDLE";  CLAIM -> "OK\t<user>\t<password>" (one shot) | "NO";  REPORT <ntstatus> -> "OK".
sealed class PipeBroker(UnlockGate gate, CredentialStore store, ILogger<PipeBroker> log) : BackgroundService
{
    public const string PipeName = "HtpcCompanion.Unlock";

    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        var security = new PipeSecurity();
        security.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), PipeAccessRights.FullControl, AccessControlType.Allow));
        log.LogInformation("Waiting for the lock screen module on pipe {P}", PipeName);
        while (!ct.IsCancellationRequested)
        {
            var server = NamedPipeServerStreamAcl.Create(PipeName, PipeDirection.InOut, NamedPipeServerStream.MaxAllowedServerInstances,
                PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 0, 0, security);
            try { await server.WaitForConnectionAsync(ct); }
            catch (OperationCanceledException) { await server.DisposeAsync(); break; }
            _ = Task.Run(() => Handle(server, ct), ct);
        }
    }

    async Task Handle(NamedPipeServerStream server, CancellationToken ct)
    {
        await using var _ = server;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(5));
            var utf8 = new UTF8Encoding(false);
            using var reader = new StreamReader(server, utf8, false, 1024, leaveOpen: true);
            await using var writer = new StreamWriter(server, utf8, 1024, leaveOpen: true) { AutoFlush = true, NewLine = "\n" };
            var line = await reader.ReadLineAsync(timeout.Token) ?? "";
            var credential = store.Current;
            switch (line.Split(' ', 2)[0])
            {
                case "STATUS":
                    await writer.WriteLineAsync(credential is not null && gate.IsArmed ? $"ARMED\t{credential.User}" : "IDLE");
                    break;
                case "CLAIM" when credential is not null && gate.TryConsume():
                    await writer.WriteLineAsync($"OK\t{credential.User}\t{credential.Password}");
                    log.LogInformation("Unlock granted for {U}", credential.User);
                    break;
                case "CLAIM":
                    await writer.WriteLineAsync("NO");
                    log.LogWarning("Unlock refused: {R}", credential is null ? "no password stored" : "not armed");
                    break;
                case "REPORT":
                    await writer.WriteLineAsync("OK");
                    var status = line.Length > 7 ? line[7..] : "";
                    if (status.StartsWith("00000000", StringComparison.Ordinal)) log.LogInformation("Session unlocked");
                    else log.LogWarning("Windows refused the unlock: NTSTATUS {S}", status);
                    break;
                default:
                    log.LogWarning("Unknown pipe request");
                    break;
            }
        }
        catch (Exception ex) when (ex is IOException or OperationCanceledException) { log.LogWarning("Pipe client error: {M}", ex.Message); }
    }
}
