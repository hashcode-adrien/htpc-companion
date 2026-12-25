# Notes for AI agents and contributors (shared project memory)

## Conventions
- Scripts must run in **Windows PowerShell 5.1** (`powershell.exe`, what users have) and PowerShell 7. In `Add-Type` C#: C# 5 syntax only (no `$""`, `?.`, `=>` members), start with `#pragma warning disable` (pwsh treats obsolete APIs as errors). PS cannot pass a C# method as a delegate: keep callbacks inside the C# code.
- `.ps1` files: ASCII only, or UTF-8 **with BOM**. Without a BOM, Windows PowerShell 5.1 reads them as ANSI and non-ASCII text is garbled.
- No user-specific values in code (IPs, account names, device GUIDs, bridge ids): everything comes from `config.json` or HA `secrets.yaml`.
- icacls with SIDs (`*S-1-5-32-545`), never localized group names.
- Never disable TLS validation. Pin instead (see `Get-AerialHdrVideos.ps1`).
- Code, comments and docs in English.

## Layout once installed
`C:\ProgramData\HtpcCompanion\{config.json, scripts\, ha\ (vbs launchers for HA), bin\Aerial.scr, logs\ (users: modify), state\ (users: modify; kiosk-mode.txt), secrets\ (SYSTEM+Admins), aerial-hdr\}`; service exe in `C:\Program Files\HtpcCompanion`. Scheduled tasks under `\HtpcCompanion\`.

## Hard-won findings (keep)
- Anything run in the HTPC session must be started through `wscript //B Hidden.vbs` (window style 0). `powershell -WindowStyle Hidden` flashes a console and steals the focus from Plex.
- Synthetic input (`keybd_event`, `SendInput`, `mouse_event`) resets the Windows idle timer, so the screensaver never starts if the kiosk injects Alt in a loop. That is why it is rate-limited to once per 60 s.
- Plex HTPC: the real switches are `Screensaver=0` + `ScreensaverType=none` in `%LOCALAPPDATA%\Plex HTPC\plex.ini`, read only at startup. Full screen = Alt+Enter (F11 does nothing).
- HDMI AV receivers (Denon) expose a different WASAPI endpoint in standby and when on. Plex falls back to `auto` and loses passthrough. Windows keeps the HDMI monitor "active" while the AVR sleeps, so query the AVR (Telnet `PW?`). Generic fallback (`Output.Type = audio`): the sink's HDMI audio endpoint goes unplugged (state 8/4) when it is off; checked on a Denon in standby. With a receiver, compare against the "on" endpoint ids, since a standby endpoint can stay active.
- Aerial (Electron) has no HDR option. HDR = custom videos (`customVideos` + `allowedVideos` ids in `%APPDATA%\aerial\config.json`). Aerial rewrites its config on exit, so kill it before editing.
- Windows HDR toggle: `DisplayConfigSetDeviceInfo` type 10 (SET_ADVANCED_COLOR_STATE). Structs: target info 11 uints after LUID+id, ACI = header + value + colorEncoding + bitsPerColorChannel.
- Console lock after display off = power setting `SUB_VIDEO VIDEOCONLOCK` (hidden, `powercfg /attributes ... -ATTRIB_HIDE`).
- Lock screen: the clock screen is LockApp on desktop "Default". Only a real non-modifier key (F15 via SendInput scan code) brings the credential UI. Mouse input is denied. "Already unlocked" = target session active and no LogonUI.exe in it.
- Unlock (since 1.1.0, PulseUnlock no longer used): own credential provider `src/HtpcCredentialProvider` (net48, COM, RegAsm /codebase + key under `Authentication\Credential Providers`), written from the Windows SDK header only. Never copy PulseUnlock code: it is GPL-3.0, this project is PolyForm Noncommercial 1.0.0 (incompatible). It talks to HtpcUnlock over the pipe `HtpcCompanion.Unlock` (SYSTEM only). A credential provider only loads in a LogonUI started after its registration, and LogonUI keeps the DLL loaded (rename it to update). Any exception on a thread of our own kills LogonUI: catch everything there; COM methods return HRESULTs. Its log: `logs\credential-provider.log`.
- Admin API (`ConfigAdmin.cs`, `/admin/*`): loopback only + `AdminApiKey`, used by Plex Remote's PIN-protected settings page (https://github.com/hashcode-adrien/plex-htpc-remote). Applying runs `%ProgramFiles%\HtpcCompanion\setup\Install.ps1` as SYSTEM (copied by Install.ps1, admin-only folder): `config.json` values end up in file names, task principals and paths, so `ConfigAdmin.Validate` refuses malformed mode names, accounts, IPs. The Unlock part restarts the service that started the apply: `Apply-Config.ps1` runs detached and writes its status to a file.
- A non-admin cannot see the `\HtpcCompanion\` tasks nor the command lines of the HTPC user's processes: check the logs in `C:\ProgramData\HtpcCompanion\logs` instead.
- Upgrading from 1.0.0: `Install.ps1` removes the old `WatchAvr` task / `Watch-Avr.ps1`; the `Avr` config section is still read as `Output`.
- sylvan.apple.com chains to Apple Root CA (SHA-256 B0B1730E…F024), which Windows often cannot build.
