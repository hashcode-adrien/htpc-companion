using System;
using System.IO;
using System.IO.Pipes;
using System.Text;

namespace HtpcCredentialProvider
{
    /// <summary>
    /// Client of the HtpcUnlock service, over the local named pipe "HtpcCompanion.Unlock" (SYSTEM only; LogonUI runs as SYSTEM).
    /// One line per request, one connection per request:
    ///   STATUS            -> "ARMED\t&lt;user&gt;" or "IDLE"
    ///   CLAIM             -> "OK\t&lt;user&gt;\t&lt;password&gt;" (consumes the one-shot arm) or "NO"
    ///   REPORT &lt;status&gt;  -> "OK" (logon result, for the service log)
    /// </summary>
    internal static class Broker
    {
        public const string PipeName = "HtpcCompanion.Unlock";

        public static string Request(string line, int timeoutMs = 500)
        {
            using (var pipe = new NamedPipeClientStream(".", PipeName, PipeDirection.InOut))
            {
                pipe.Connect(timeoutMs);
                var utf8 = new UTF8Encoding(false);
                using (var writer = new StreamWriter(pipe, utf8, 1024, true) { AutoFlush = true, NewLine = "\n" })
                using (var reader = new StreamReader(pipe, utf8, false, 1024, true))
                {
                    writer.WriteLine(line);
                    return reader.ReadLine() ?? "";
                }
            }
        }

        /// <summary>Armed user (DOMAIN\user), or null when not armed or when the service is unreachable.</summary>
        public static string ArmedUser()
        {
            try
            {
                var reply = Request("STATUS");
                return reply.StartsWith("ARMED\t", StringComparison.Ordinal) ? reply.Substring(6) : null;
            }
            catch (Exception e) when (e is IOException || e is TimeoutException || e is UnauthorizedAccessException)
            {
                return null;
            }
        }

        /// <summary>User and password if the arm is still valid (consumed by this call), otherwise null.</summary>
        public static bool TryClaim(out string user, out string password)
        {
            user = password = null;
            var parts = Request("CLAIM", 2000).Split(new[] { '\t' }, 3);
            if (parts.Length != 3 || parts[0] != "OK") return false;
            user = parts[1];
            password = parts[2];
            return true;
        }

        public static void Report(string text)
        {
            try { Request("REPORT " + text); }
            catch (Exception e) when (e is IOException || e is TimeoutException || e is UnauthorizedAccessException) { }
        }
    }

    /// <summary>Last-resort log (LogonUI has no console): %ProgramData%\HtpcCompanion\logs\credential-provider.log, kept small.</summary>
    internal static class Log
    {
        private static readonly object Gate = new object();

        public static void Write(string message)
        {
            try
            {
                lock (Gate)
                {
                    var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "HtpcCompanion", "logs");
                    var path = Path.Combine(dir, "credential-provider.log");
                    if (File.Exists(path) && new FileInfo(path).Length > 256 * 1024) File.Delete(path);
                    File.AppendAllText(path, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + " " + message + Environment.NewLine);
                }
            }
            catch
            {
                // Logging must never break the lock screen.
            }
        }
    }
}
