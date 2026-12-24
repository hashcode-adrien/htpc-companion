# Downloads Apple's Aerial HDR 4K HEVC videos (listed in aerial-hdr-urls.txt) to Screensaver.HdrVideoFolder.
# TLS: sylvan.apple.com chains to "Apple Root CA", which Windows often cannot build a path to. Instead of disabling
# validation, the chain is rebuilt against Apple Root CA embedded below and pinned by its SHA-256 fingerprint
# (B0B1730E...F024, https://www.apple.com/certificateauthority/). Host name must match. Nothing else is accepted.
param([string]$Destination, [string]$UrlFile = "$PSScriptRoot\aerial-hdr-urls.txt")
. "$PSScriptRoot\Common.ps1"
if (-not $Destination) { $Destination = [string](Get-HtpcConfig).Screensaver.HdrVideoFolder }
New-Item -ItemType Directory -Force $Destination | Out-Null
Add-Type -TypeDefinition @'
#pragma warning disable
using System; using System.IO; using System.Net; using System.Net.Security;
using System.Security.Cryptography; using System.Security.Cryptography.X509Certificates;
public static class AppleTls {
  const string RootB64 = "MIIEuzCCA6OgAwIBAgIBAjANBgkqhkiG9w0BAQUFADBiMQswCQYDVQQGEwJVUzETMBEGA1UEChMKQXBwbGUgSW5jLjEmMCQGA1UECxMdQXBwbGUgQ2VydGlmaWNhdGlvbiBBdXRob3JpdHkxFjAUBgNVBAMTDUFwcGxlIFJvb3QgQ0EwHhcNMDYwNDI1MjE0MDM2WhcNMzUwMjA5MjE0MDM2WjBiMQswCQYDVQQGEwJVUzETMBEGA1UEChMKQXBwbGUgSW5jLjEmMCQGA1UECxMdQXBwbGUgQ2VydGlmaWNhdGlvbiBBdXRob3JpdHkxFjAUBgNVBAMTDUFwcGxlIFJvb3QgQ0EwggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEKAoIBAQDkkakJH5HbHkdQ6wXtXnmELes2oldMVeyLGYne+Uts9QerIjAC6Bg++FAJ039BqJj50cpmnCRrEdCju+QbKsMflZ56DKRHi1vUFjczy8QPTc4UadHJGXL1XQ7Vf1+b8iUDulWPTV0N8WQ1IxVLFVkds5T39pyez1C6wVhQZ48ItCD3y6wsIG9wtj8BMIy3Q88PnT3zK0koGsj+zrW5DtleHNbLPbU6rfQPDgCSC7EhFi501TwN22IWq6NxkkdTVcGvL0Gz+PvjcM3mo0xFfh9Ma1CWQYnEdGILEINBhzOKgbEwWOxaBDKMaLOPHd5lc/9nXmW8Sdh2nzMUZaF3lMktAgMBAAGjggF6MIIBdjAOBgNVHQ8BAf8EBAMCAQYwDwYDVR0TAQH/BAUwAwEB/zAdBgNVHQ4EFgQUK9BpR5R2Cf70a40uQKb3R01/CF4wHwYDVR0jBBgwFoAUK9BpR5R2Cf70a40uQKb3R01/CF4wggERBgNVHSAEggEIMIIBBDCCAQAGCSqGSIb3Y2QFATCB8jAqBggrBgEFBQcCARYeaHR0cHM6Ly93d3cuYXBwbGUuY29tL2FwcGxlY2EvMIHDBggrBgEFBQcCAjCBthqBs1JlbGlhbmNlIG9uIHRoaXMgY2VydGlmaWNhdGUgYnkgYW55IHBhcnR5IGFzc3VtZXMgYWNjZXB0YW5jZSBvZiB0aGUgdGhlbiBhcHBsaWNhYmxlIHN0YW5kYXJkIHRlcm1zIGFuZCBjb25kaXRpb25zIG9mIHVzZSwgY2VydGlmaWNhdGUgcG9saWN5IGFuZCBjZXJ0aWZpY2F0aW9uIHByYWN0aWNlIHN0YXRlbWVudHMuMA0GCSqGSIb3DQEBBQUAA4IBAQBcNplMLXi37Yyb3PN3m/J20ncwT8EfhYOFG5k9RzfyqZtAjizUsZAS2L70c5vu0mQPy3lPNNiiPvl4/2vIB+x9OYOLUyDTOMSxv5pPCmv/K/xZpwUJfBdAVhEedNO3iyM7R6PVbyTi69G3cN8PReEnyvFteO3ntRcXqNx+IjXKJdXZD9Zr1KIkIxH3oayPc4FgxhtbCS+SsvhESPBgOJ4V9T0mZyCKM2r3DYLP3uujL/lTaltkwGMzd/c6ByxW69oPIQ7aunMZT7XZNn/Bh1XZp5m5MkL72NVxnn6hUrcbvZNCJBIqxw8dtk2cXmPIS4AXUKqK1drk/NAJBzewdXUh";
  const string RootSha256 = "B0B1730ECBC7FF4505142C49F1295E6EDA6BCAED7E2C68C5BE91B5A11001F024";
  static readonly X509Certificate2 Root = new X509Certificate2(Convert.FromBase64String(RootB64));

  static string Sha256Hex(byte[] d) { using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(d)).Replace("-", ""); }

  public static bool Validate(object sender, X509Certificate cert, X509Chain sysChain, SslPolicyErrors errors) {
    if (errors == SslPolicyErrors.None) return true;
    if ((errors & (SslPolicyErrors.RemoteCertificateNameMismatch | SslPolicyErrors.RemoteCertificateNotAvailable)) != 0) return false;
    if (Sha256Hex(Root.RawData) != RootSha256) return false;
    var leaf = new X509Certificate2(cert);
    using (var chain = new X509Chain()) {
      chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
      chain.ChainPolicy.VerificationFlags = X509VerificationFlags.AllowUnknownCertificateAuthority;
      chain.ChainPolicy.ExtraStore.Add(Root);
      if (sysChain != null) foreach (var e in sysChain.ChainElements) chain.ChainPolicy.ExtraStore.Add(e.Certificate);
      if (!chain.Build(leaf)) return false;
      var els = chain.ChainElements;
      if (els.Count < 2 || Sha256Hex(els[els.Count - 1].Certificate.RawData) != RootSha256) return false;
      foreach (X509ChainElement e in els)
        foreach (var s in e.ChainElementStatus)
          if (s.Status != X509ChainStatusFlags.NoError && s.Status != X509ChainStatusFlags.UntrustedRoot) return false;
      return true;
    }
  }

  // HEAD request with the pinned validation: returns the size, throws if the certificate is refused.
  public static long Probe(string url) {
    var req = (HttpWebRequest)WebRequest.Create(url);
    req.Method = "HEAD"; req.ServerCertificateValidationCallback = Validate; req.Timeout = 15000;
    using (var resp = req.GetResponse()) return resp.ContentLength;
  }

  public static void Download(string url, string file) {
    var req = (HttpWebRequest)WebRequest.Create(url);
    req.ServerCertificateValidationCallback = Validate;
    req.Timeout = 30000; req.ReadWriteTimeout = 60000;
    using (var resp = req.GetResponse())
    using (var src = resp.GetResponseStream())
    using (var dst = File.Create(file)) src.CopyTo(dst, 1 << 20);
  }
}
'@
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$urls = Get-Content $UrlFile | Where-Object { $_ -match '^https://sylvan\.apple\.com/' }
foreach ($u in $urls) {
    $f = Join-Path $Destination ([IO.Path]::GetFileName($u))
    $tmp = "$f.part"
    try {
        $size = [AppleTls]::Probe($u)
        if ((Test-Path $f) -and ($size -le 0 -or (Get-Item $f).Length -eq $size)) { "Already there: $(Split-Path $f -Leaf)"; continue }
        if (Test-Path $f) { "Incomplete ($([int]((Get-Item $f).Length / 1MB)) of $([int]($size / 1MB)) MB): downloading again" }
        "Downloading $(Split-Path $f -Leaf) ($([int]($size / 1MB)) MB)..."
        [AppleTls]::Download($u, $tmp)
        if ($size -gt 0 -and (Get-Item $tmp).Length -ne $size) { Remove-Item $tmp -Force; "INCOMPLETE download, try again later: $u"; continue }
        $fs = [IO.File]::OpenRead($tmp); $hdr = New-Object byte[] 8; [void]$fs.Read($hdr, 0, 8); $fs.Close()
        if ([Text.Encoding]::ASCII.GetString($hdr, 4, 4) -ne 'ftyp') { Remove-Item $tmp -Force; "REJECTED (not a QuickTime file): $u"; continue }
        Move-Item $tmp $f -Force
        "OK {0} MB: {1}" -f [int]((Get-Item $f).Length / 1MB), (Split-Path $f -Leaf)
    } catch {
        "FAILED $u : $($_.Exception.InnerException.Message) $($_.Exception.Message)"
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    }
}
