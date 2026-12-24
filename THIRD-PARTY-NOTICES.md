# Third-party notices

This project does not bundle third-party binaries or media. These are downloaded or installed by the user:

| Component | Source | License | How it is used |
|---|---|---|---|
| Aerial for Windows | https://github.com/AerialWindows/Aerial | MIT | `Aerial-x64.scr` downloaded by `Install.ps1` from the GitHub release and verified by SHA-256 |
| Apple Aerial videos | Apple (sylvan.apple.com) | © Apple Inc. | Downloaded from Apple's servers on the user's machine, never redistributed |
| .NET Framework 4.8 | Microsoft (part of Windows) | Windows license | Runs `HtpcCredentialProvider.dll` in the lock screen; nothing is bundled |
| System Bridge | https://github.com/timmo001/system-bridge | Apache-2.0 | Installed separately by the user |
| Apple Root CA certificate | https://www.apple.com/certificateauthority/ | Public certificate | Embedded (public key only) to pin TLS for the video download |
| .NET / ASP.NET Core runtime | https://github.com/dotnet | MIT | Included in the self-contained `HtpcUnlock.exe` |
