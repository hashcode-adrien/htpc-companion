# Builds bin\HtpcUnlock.exe (self-contained single file: no .NET runtime needed on the HTPC) and
# bin\HtpcCredentialProvider.dll (lock screen module, .NET Framework 4.8, which ships with Windows). Needs the .NET 10 SDK.
# -Package also creates dist\htpc-companion-<version>.zip (what a GitHub release contains).
param([switch]$Package)
$ErrorActionPreference = 'Stop'
$proj = Join-Path $PSScriptRoot 'src\HtpcUnlock\HtpcUnlock.csproj'
dotnet publish $proj -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=none -o (Join-Path $PSScriptRoot 'bin') --nologo
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
$cp = Join-Path $PSScriptRoot 'src\HtpcCredentialProvider\HtpcCredentialProvider.csproj'
dotnet build $cp -c Release -o (Join-Path $PSScriptRoot 'bin') --nologo
if ($LASTEXITCODE -ne 0) { throw 'Build failed (credential provider)' }
if ($Package) {
    $ver = ([xml](Get-Content $proj)).Project.PropertyGroup.Version | Where-Object { $_ } | Select-Object -First 1
    $stage = Join-Path $PSScriptRoot "dist\htpc-companion-$ver"
    Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force "$stage\bin" | Out-Null
    foreach ($f in 'HtpcUnlock.exe', 'HtpcCredentialProvider.dll') { Copy-Item (Join-Path $PSScriptRoot "bin\$f") "$stage\bin" }
    foreach ($i in 'scripts', 'homeassistant', 'Install.ps1', 'Uninstall.ps1', 'Set-UnlockPassword.ps1', 'config.example.json', 'README.md', 'LICENSE', 'THIRD-PARTY-NOTICES.md') { Copy-Item (Join-Path $PSScriptRoot $i) $stage -Recurse }
    Compress-Archive "$stage\*" "$stage.zip" -Force
    "Package: $stage.zip"
}
