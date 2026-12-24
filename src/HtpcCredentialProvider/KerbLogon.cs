using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace HtpcCredentialProvider
{
    /// <summary>
    /// Builds the serialized credential LogonUI hands to LSA: a packed KERB_INTERACTIVE_UNLOCK_LOGON (string buffers are
    /// offsets from the start of the block, strings follow the structure), for the Negotiate authentication package.
    /// Layout (x64, ntsecapi.h): MessageType int @0, 3 x UNICODE_STRING {ushort Length, ushort MaximumLength, 4 bytes pad,
    /// pointer Buffer} @8/@24/@40, LUID LogonId @56; size 64.
    /// </summary>
    internal static class KerbLogon
    {
        private const int KerbInteractiveLogon = 2;
        private const int KerbWorkstationUnlockLogon = 7;
        private const int HeaderSize = 64;

        /// <returns>CoTaskMem block (freed by LogonUI) and its size.</returns>
        public static IntPtr Pack(UsageScenario usage, string domain, string user, string password, out int size)
        {
            if (IntPtr.Size != 8) throw new PlatformNotSupportedException("64-bit LogonUI only");
            var strings = new[] { domain, user, password };
            var bytes = new byte[3][];
            size = HeaderSize;
            for (var i = 0; i < 3; i++)
            {
                bytes[i] = Encoding.Unicode.GetBytes(strings[i]);
                if (bytes[i].Length > ushort.MaxValue) throw new ArgumentException("String too long");
                size += bytes[i].Length;
            }

            var block = Marshal.AllocCoTaskMem(size);
            try
            {
                for (var i = 0; i < size; i++) Marshal.WriteByte(block, i, 0);
                Marshal.WriteInt32(block, 0, usage == UsageScenario.UnlockWorkstation ? KerbWorkstationUnlockLogon : KerbInteractiveLogon);
                var offset = HeaderSize;
                for (var i = 0; i < 3; i++)
                {
                    var field = 8 + i * 16;
                    Marshal.WriteInt16(block, field, (short)bytes[i].Length);
                    Marshal.WriteInt16(block, field + 2, (short)bytes[i].Length);
                    Marshal.WriteInt64(block, field + 8, offset);
                    Marshal.Copy(bytes[i], 0, block + offset, bytes[i].Length);
                    offset += bytes[i].Length;
                }

                Array.Clear(bytes[2], 0, bytes[2].Length);
                return block;
            }
            catch
            {
                Marshal.FreeCoTaskMem(block);
                throw;
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct LsaString
        {
            public ushort Length;
            public ushort MaximumLength;
            public IntPtr Buffer;
        }

        [DllImport("secur32.dll")] private static extern int LsaConnectUntrusted(out IntPtr handle);
        [DllImport("secur32.dll")] private static extern int LsaLookupAuthenticationPackage(IntPtr handle, ref LsaString name, out uint package);
        [DllImport("secur32.dll")] private static extern int LsaDeregisterLogonProcess(IntPtr handle);
        [DllImport("advapi32.dll")] private static extern int LsaNtStatusToWinError(int status);

        /// <summary>Id of the "Negotiate" package (Kerberos or NTLM, local accounts included).</summary>
        public static uint NegotiatePackage()
        {
            Check(LsaConnectUntrusted(out var handle));
            var text = Marshal.StringToHGlobalAnsi("Negotiate");
            try
            {
                var name = new LsaString { Length = 9, MaximumLength = 10, Buffer = text };
                Check(LsaLookupAuthenticationPackage(handle, ref name, out var package));
                return package;
            }
            finally
            {
                Marshal.FreeHGlobal(text);
                LsaDeregisterLogonProcess(handle);
            }
        }

        private static void Check(int status)
        {
            if (status != 0) throw new Win32Exception(LsaNtStatusToWinError(status));
        }
    }
}
