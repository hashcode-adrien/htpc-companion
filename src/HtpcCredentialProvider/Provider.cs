using System;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Threading;

[assembly: ComVisible(false)]

namespace HtpcCredentialProvider
{
    /// <summary>
    /// Lock screen side of the Home Assistant unlock. Shows nothing until the HtpcUnlock service is armed; then exposes one
    /// credential for the HTPC user with auto-logon, so LogonUI asks for it and signs in at once. The password comes from the
    /// service (one-shot claim) at that moment and never touches the disk here. Any failure leaves the normal Windows
    /// sign-in in place: this provider only adds a credential, it never filters the others.
    /// </summary>
    [ComVisible(true), Guid(ClsidText), ClassInterface(ClassInterfaceType.None)]
    public sealed class Provider : ICredentialProvider
    {
        public const string ClsidText = "1fbbb257-eb71-4367-adb6-5831a3f3fda6";
        public static readonly Guid Clsid = new Guid(ClsidText);
        private const uint NoDefault = 0xFFFFFFFF;
        private const int PollMs = 1000;

        private readonly object _gate = new object();
        private UsageScenario _usage;
        private IntPtr _events;
        private UIntPtr _context;
        private Watcher _watcher;
        private volatile string _armedUser;
        private Credential _credential;

        /// <summary>Stop flag of one watcher thread (a new one per Advise).</summary>
        private sealed class Watcher
        {
            public volatile bool Stop;
            public Thread Thread;
        }

        public int SetUsageScenario(int cpus, uint dwFlags)
        {
            var usage = (UsageScenario)cpus;
            if (usage != UsageScenario.Logon && usage != UsageScenario.UnlockWorkstation) return HResult.E_NOTIMPL;
            _usage = usage;
            return HResult.S_OK;
        }

        public int SetSerialization(IntPtr pcpcs) => HResult.E_NOTIMPL;

        public int Advise(IntPtr pcpe, UIntPtr upAdviseContext)
        {
            UnAdvise();
            var watcher = new Watcher();
            lock (_gate)
            {
                if (pcpe != IntPtr.Zero) Marshal.AddRef(pcpe);
                _events = pcpe;
                _context = upAdviseContext;
                _watcher = watcher;
            }

            watcher.Thread = new Thread(() => Watch(watcher)) { IsBackground = true, Name = "HtpcUnlock watcher" };
            watcher.Thread.Start();
            return HResult.S_OK;
        }

        public int UnAdvise()
        {
            Watcher watcher;
            lock (_gate)
            {
                watcher = _watcher;
                _watcher = null;
                if (watcher != null) watcher.Stop = true;
                if (_events != IntPtr.Zero) Marshal.Release(_events);
                _events = IntPtr.Zero;
            }

            // Never join while holding the lock: the watcher takes it to read the events pointer.
            watcher?.Thread?.Join(2000);
            return HResult.S_OK;
        }

        /// <summary>Polls the service; tells LogonUI to enumerate again when the armed state changes.</summary>
        private void Watch(Watcher self)
        {
            // An unhandled exception on this thread would kill LogonUI: catch everything.
            try
            {
                string last = null;
                while (!self.Stop)
                {
                    var user = Broker.ArmedUser();
                    if (user != last)
                    {
                        last = user;
                        _armedUser = user;
                        Log.Write(user != null ? "Armed for " + user + " (" + _usage + ")" : "Not armed");
                        Notify(self);
                    }

                    for (var i = 0; i < PollMs / 100 && !self.Stop; i++) Thread.Sleep(100);
                }
            }
            catch (Exception e)
            {
                Log.Write("Watcher stopped: " + e);
            }
        }

        private void Notify(Watcher self)
        {
            IntPtr events;
            UIntPtr context;
            lock (_gate)
            {
                if (self.Stop || _events == IntPtr.Zero) return;
                events = _events;
                context = _context;
                Marshal.AddRef(events);
            }

            try
            {
                ProviderEvents.CredentialsChanged(events, context);
            }
            finally
            {
                Marshal.Release(events);
            }
        }

        public int GetFieldDescriptorCount(out uint pdwCount)
        {
            pdwCount = 1;
            return HResult.S_OK;
        }

        public int GetFieldDescriptorAt(uint dwIndex, out IntPtr ppcpfd)
        {
            ppcpfd = IntPtr.Zero;
            if (dwIndex != 0) return HResult.E_INVALIDARG;
            var descriptor = new FieldDescriptor { dwFieldID = 0, cpft = FieldType.LargeText, pszLabel = Marshal.StringToCoTaskMemUni(Credential.Label) };
            ppcpfd = Marshal.AllocCoTaskMem(Marshal.SizeOf(typeof(FieldDescriptor)));
            Marshal.StructureToPtr(descriptor, ppcpfd, false);
            return HResult.S_OK;
        }

        public int GetCredentialCount(out uint pdwCount, out uint pdwDefault, out int pbAutoLogonWithDefault)
        {
            var user = _armedUser;
            pdwCount = user != null ? 1u : 0u;
            pdwDefault = user != null ? 0u : NoDefault;
            pbAutoLogonWithDefault = user != null ? 1 : 0;
            return HResult.S_OK;
        }

        public int GetCredentialAt(uint dwIndex, out ICredentialProviderCredential ppcpc)
        {
            ppcpc = null;
            var user = _armedUser;
            if (dwIndex != 0 || user == null) return HResult.E_INVALIDARG;
            lock (_gate)
            {
                if (_credential == null || _credential.User != user) _credential = new Credential(_usage, user);
                ppcpc = _credential;
            }

            return HResult.S_OK;
        }
    }

    /// <summary>The single credential: its serialization claims the password from the service.</summary>
    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    public sealed class Credential : ICredentialProviderCredential2, ICredentialProviderCredential
    {
        public const string Label = "HTPC Companion";
        private readonly UsageScenario _usage;

        internal Credential(UsageScenario usage, string user)
        {
            _usage = usage;
            User = user;
        }

        public string User { get; }

        public int Advise(IntPtr pcpce) => HResult.S_OK;

        public int UnAdvise() => HResult.S_OK;

        public int SetSelected(out int pbAutoLogon)
        {
            pbAutoLogon = 1;
            return HResult.S_OK;
        }

        public int SetDeselected() => HResult.S_OK;

        public int GetFieldState(uint dwFieldID, out int pcpfs, out int pcpfis)
        {
            pcpfs = (int)FieldState.DisplayInBoth;
            pcpfis = (int)FieldInteractiveState.None;
            return dwFieldID == 0 ? HResult.S_OK : HResult.E_INVALIDARG;
        }

        public int GetStringValue(uint dwFieldID, out IntPtr ppsz)
        {
            ppsz = IntPtr.Zero;
            if (dwFieldID != 0) return HResult.E_INVALIDARG;
            ppsz = Marshal.StringToCoTaskMemUni(Label);
            return HResult.S_OK;
        }

        public int GetBitmapValue(uint dwFieldID, out IntPtr phbmp)
        {
            phbmp = IntPtr.Zero;
            return HResult.E_NOTIMPL;
        }

        public int GetCheckboxValue(uint dwFieldID, out int pbChecked, out IntPtr ppszLabel)
        {
            pbChecked = 0;
            ppszLabel = IntPtr.Zero;
            return HResult.E_NOTIMPL;
        }

        public int GetSubmitButtonValue(uint dwFieldID, out uint pdwAdjacentTo)
        {
            pdwAdjacentTo = 0;
            return HResult.E_NOTIMPL;
        }

        public int GetComboBoxValueCount(uint dwFieldID, out uint pcItems, out uint pdwSelectedItem)
        {
            pcItems = pdwSelectedItem = 0;
            return HResult.E_NOTIMPL;
        }

        public int GetComboBoxValueAt(uint dwFieldID, uint dwItem, out IntPtr ppszItem)
        {
            ppszItem = IntPtr.Zero;
            return HResult.E_NOTIMPL;
        }

        public int SetStringValue(uint dwFieldID, IntPtr psz) => HResult.E_NOTIMPL;

        public int SetCheckboxValue(uint dwFieldID, int bChecked) => HResult.E_NOTIMPL;

        public int SetComboBoxSelectedValue(uint dwFieldID, uint dwSelectedItem) => HResult.E_NOTIMPL;

        public int CommandLinkClicked(uint dwFieldID) => HResult.E_NOTIMPL;

        public int GetSerialization(out int pcpgsr, IntPtr pcpcs, out IntPtr ppszOptionalStatusText, out int pcpsiOptionalStatusIcon)
        {
            pcpgsr = (int)SerializationResponse.NoCredentialNotFinished;
            ppszOptionalStatusText = IntPtr.Zero;
            pcpsiOptionalStatusIcon = (int)StatusIcon.None;
            try
            {
                if (!Broker.TryClaim(out var account, out var password))
                {
                    Log.Write("Serialization refused: not armed any more");
                    ppszOptionalStatusText = Marshal.StringToCoTaskMemUni("Unlock not armed: use Home Assistant again.");
                    pcpsiOptionalStatusIcon = (int)StatusIcon.Warning;
                    return HResult.S_OK;
                }

                SplitAccount(account, out var domain, out var name);
                var block = KerbLogon.Pack(_usage, domain, name, password, out var size);
                var serialization = new CredentialSerialization
                {
                    ulAuthenticationPackage = KerbLogon.NegotiatePackage(),
                    clsidCredentialProvider = Provider.Clsid,
                    cbSerialization = (uint)size,
                    rgbSerialization = block,
                };
                Marshal.StructureToPtr(serialization, pcpcs, false);
                pcpgsr = (int)SerializationResponse.ReturnCredentialFinished;
                Log.Write("Credential returned for " + domain + "\\" + name + " (" + _usage + ")");
                return HResult.S_OK;
            }
            catch (Exception e)
            {
                Log.Write("Serialization failed: " + e);
                return HResult.E_FAIL;
            }
        }

        public int ReportResult(int ntsStatus, int ntsSubstatus, out IntPtr ppszOptionalStatusText, out int pcpsiOptionalStatusIcon)
        {
            ppszOptionalStatusText = IntPtr.Zero;
            pcpsiOptionalStatusIcon = (int)StatusIcon.None;
            var text = ntsStatus.ToString("X8") + " " + ntsSubstatus.ToString("X8");
            Log.Write("Logon result " + text);
            Broker.Report(text);
            return HResult.S_OK;
        }

        public int GetUserSid(out IntPtr sid)
        {
            sid = IntPtr.Zero;
            try
            {
                var value = ((SecurityIdentifier)new NTAccount(User).Translate(typeof(SecurityIdentifier))).Value;
                sid = Marshal.StringToCoTaskMemUni(value);
                return HResult.S_OK;
            }
            catch (Exception e)
            {
                Log.Write("SID of " + User + " not found: " + e.Message);
                return HResult.S_FALSE;
            }
        }

        /// <summary>"DOMAIN\user" → (DOMAIN, user); ".\user" or "user" → (computer name, user); UPN → ("", upn).</summary>
        internal static void SplitAccount(string account, out string domain, out string name)
        {
            var slash = account.IndexOf('\\');
            if (slash >= 0)
            {
                domain = account.Substring(0, slash);
                name = account.Substring(slash + 1);
                if (domain == "." || domain.Length == 0) domain = Environment.MachineName;
            }
            else if (account.Contains("@"))
            {
                domain = "";
                name = account;
            }
            else
            {
                domain = Environment.MachineName;
                name = account;
            }
        }
    }
}
