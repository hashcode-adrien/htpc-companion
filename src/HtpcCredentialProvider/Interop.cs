using System;
using System.Runtime.InteropServices;

// Credential provider COM interfaces, written from the Windows SDK header credentialprovider.h.
// .NET Framework COM interop does not inherit vtables: a derived interface repeats every base method, in order.
namespace HtpcCredentialProvider
{
    internal enum UsageScenario { Invalid = 0, Logon = 1, UnlockWorkstation = 2, ChangePassword = 3, CredUI = 4, Plap = 5 }

    internal enum FieldType { Invalid = 0, LargeText = 1, SmallText = 2, CommandLink = 3, EditText = 4, PasswordText = 5, TileImage = 6, Checkbox = 7, ComboBox = 8, SubmitButton = 9 }

    internal enum FieldState { Hidden = 0, DisplayInSelectedTile = 1, DisplayInDeselectedTile = 2, DisplayInBoth = 3 }

    internal enum FieldInteractiveState { None = 0, ReadOnly = 1, Disabled = 2, Focused = 3 }

    internal enum SerializationResponse { NoCredentialNotFinished = 0, NoCredentialFinished = 1, ReturnCredentialFinished = 2, ReturnNoCredentialFinished = 3 }

    internal enum StatusIcon { None = 0, Error = 1, Warning = 2, Success = 3 }

    [StructLayout(LayoutKind.Sequential)]
    internal struct FieldDescriptor
    {
        public uint dwFieldID;
        public FieldType cpft;
        public IntPtr pszLabel;
        public Guid guidFieldType;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct CredentialSerialization
    {
        public uint ulAuthenticationPackage;
        public Guid clsidCredentialProvider;
        public uint cbSerialization;
        public IntPtr rgbSerialization;
    }

    [ComImport, Guid("d27c3481-5a1c-45b2-8aaa-c20ebbe8229e"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface ICredentialProvider
    {
        [PreserveSig] int SetUsageScenario(int cpus, uint dwFlags);
        [PreserveSig] int SetSerialization(IntPtr pcpcs);
        [PreserveSig] int Advise(IntPtr pcpe, UIntPtr upAdviseContext);
        [PreserveSig] int UnAdvise();
        [PreserveSig] int GetFieldDescriptorCount(out uint pdwCount);
        [PreserveSig] int GetFieldDescriptorAt(uint dwIndex, out IntPtr ppcpfd);
        [PreserveSig] int GetCredentialCount(out uint pdwCount, out uint pdwDefault, out int pbAutoLogonWithDefault);
        [PreserveSig] int GetCredentialAt(uint dwIndex, [MarshalAs(UnmanagedType.Interface)] out ICredentialProviderCredential ppcpc);
    }

    [ComImport, Guid("63913a93-40c1-481a-818d-4072ff8c70cc"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface ICredentialProviderCredential
    {
        [PreserveSig] int Advise(IntPtr pcpce);
        [PreserveSig] int UnAdvise();
        [PreserveSig] int SetSelected(out int pbAutoLogon);
        [PreserveSig] int SetDeselected();
        [PreserveSig] int GetFieldState(uint dwFieldID, out int pcpfs, out int pcpfis);
        [PreserveSig] int GetStringValue(uint dwFieldID, out IntPtr ppsz);
        [PreserveSig] int GetBitmapValue(uint dwFieldID, out IntPtr phbmp);
        [PreserveSig] int GetCheckboxValue(uint dwFieldID, out int pbChecked, out IntPtr ppszLabel);
        [PreserveSig] int GetSubmitButtonValue(uint dwFieldID, out uint pdwAdjacentTo);
        [PreserveSig] int GetComboBoxValueCount(uint dwFieldID, out uint pcItems, out uint pdwSelectedItem);
        [PreserveSig] int GetComboBoxValueAt(uint dwFieldID, uint dwItem, out IntPtr ppszItem);
        [PreserveSig] int SetStringValue(uint dwFieldID, IntPtr psz);
        [PreserveSig] int SetCheckboxValue(uint dwFieldID, int bChecked);
        [PreserveSig] int SetComboBoxSelectedValue(uint dwFieldID, uint dwSelectedItem);
        [PreserveSig] int CommandLinkClicked(uint dwFieldID);
        [PreserveSig] int GetSerialization(out int pcpgsr, IntPtr pcpcs, out IntPtr ppszOptionalStatusText, out int pcpsiOptionalStatusIcon);
        [PreserveSig] int ReportResult(int ntsStatus, int ntsSubstatus, out IntPtr ppszOptionalStatusText, out int pcpsiOptionalStatusIcon);
    }

    /// <summary>V2 credential: GetUserSid ties the tile to the HTPC user (Windows 8+ shows credentials under user tiles).</summary>
    [ComImport, Guid("fd672c54-40ea-4d6e-9b49-cfb1a7507bd7"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface ICredentialProviderCredential2
    {
        [PreserveSig] int Advise(IntPtr pcpce);
        [PreserveSig] int UnAdvise();
        [PreserveSig] int SetSelected(out int pbAutoLogon);
        [PreserveSig] int SetDeselected();
        [PreserveSig] int GetFieldState(uint dwFieldID, out int pcpfs, out int pcpfis);
        [PreserveSig] int GetStringValue(uint dwFieldID, out IntPtr ppsz);
        [PreserveSig] int GetBitmapValue(uint dwFieldID, out IntPtr phbmp);
        [PreserveSig] int GetCheckboxValue(uint dwFieldID, out int pbChecked, out IntPtr ppszLabel);
        [PreserveSig] int GetSubmitButtonValue(uint dwFieldID, out uint pdwAdjacentTo);
        [PreserveSig] int GetComboBoxValueCount(uint dwFieldID, out uint pcItems, out uint pdwSelectedItem);
        [PreserveSig] int GetComboBoxValueAt(uint dwFieldID, uint dwItem, out IntPtr ppszItem);
        [PreserveSig] int SetStringValue(uint dwFieldID, IntPtr psz);
        [PreserveSig] int SetCheckboxValue(uint dwFieldID, int bChecked);
        [PreserveSig] int SetComboBoxSelectedValue(uint dwFieldID, uint dwSelectedItem);
        [PreserveSig] int CommandLinkClicked(uint dwFieldID);
        [PreserveSig] int GetSerialization(out int pcpgsr, IntPtr pcpcs, out IntPtr ppszOptionalStatusText, out int pcpsiOptionalStatusIcon);
        [PreserveSig] int ReportResult(int ntsStatus, int ntsSubstatus, out IntPtr ppszOptionalStatusText, out int pcpsiOptionalStatusIcon);
        [PreserveSig] int GetUserSid(out IntPtr sid);
    }

    internal static class HResult
    {
        public const int S_OK = 0;
        public const int S_FALSE = 1;
        public const int E_NOTIMPL = unchecked((int)0x80004001);
        public const int E_INVALIDARG = unchecked((int)0x80070057);
        public const int E_FAIL = unchecked((int)0x80004005);
    }

    /// <summary>
    /// ICredentialProviderEvents, called through its raw vtable (slot 3 = CredentialsChanged) from the watcher thread,
    /// as the native SDK samples do: no RCW, so no apartment marshaling inside LogonUI.
    /// </summary>
    internal static class ProviderEvents
    {
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int CredentialsChangedFn(IntPtr self, UIntPtr context);

        public static void CredentialsChanged(IntPtr events, UIntPtr context)
        {
            if (events == IntPtr.Zero) return;
            var vtable = Marshal.ReadIntPtr(events);
            var fn = (CredentialsChangedFn)Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(vtable, 3 * IntPtr.Size), typeof(CredentialsChangedFn));
            fn(events, context);
        }
    }
}
