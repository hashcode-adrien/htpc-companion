# HTPC Companion

Turn a Windows 11 PC into a living-room HTPC driven by **Home Assistant**:

- **Unlock from Home Assistant**: one button unlocks the HTPC session (built-in lock screen module, nothing else to install), wakes the screen and starts Plex. If the session is already unlocked, nothing is touched.
- **Kiosk for Plex HTPC / Steam Big Picture**: the selected app stays full screen, on top and focused (so remote keys always land in it). The taskbar is hidden. Apps start on demand only. A crash restarts the app, a normal close does not.
- **Remote control** from Home Assistant (arrows, OK, back, play/pause) via [System Bridge](https://github.com/timmo001/system-bridge), with a ready-made dashboard card.
- **Apple TV Aerial screensaver** ([Aerial for Windows](https://github.com/AerialWindows/Aerial)) in **HDR** (Apple's HDR 4K HEVC files) or **SDR** (streamed catalogue). It runs while Plex is open but idle (the Plex screensaver is disabled). Windows HDR can be kept on, and the screensaver closes when the TV or AV receiver is off so the GPU does not decode video for a dark TV.
- **Plex HTPC audio fix** for HDMI AV receivers whose Windows audio endpoint changes between standby and on: the endpoint is pinned before every Plex launch.
- **No lock when the display sleeps**, and an optional System Bridge watchdog.

Every part is optional and set in one `config.json`, by hand or from a settings web page (see [Admin API](#admin-api-settings-page)).

## How it works

```
Home Assistant ──REST (API key, IP allow-list)──▶ HtpcUnlock service (SYSTEM)
      │                                               │ armed for 60 s, one shot
      │                                               ▼
      │                  HtpcCredentialProvider (lock screen, local pipe) ──▶ session unlocked
      │
      └──System Bridge (HTPC session)──▶ ha\Mode-plex.vbs ──▶ Kiosk.ps1 starts Plex, keeps it full screen & focused
                                         ha\Wake-Display.vbs, ha\Ensure-Fullscreen.vbs, key presses
```

`HtpcCredentialProvider.dll` is a Windows credential provider (lock screen module, .NET Framework 4.8, part of Windows). It shows nothing until Home Assistant arms an unlock. Then it asks the `HtpcUnlock` service for the HTPC user's password over a local named pipe (SYSTEM only, not reachable from the network) and signs in at once. The password is handed over once per arm, only in the last N seconds; otherwise the normal password prompt stays. It is stored encrypted (DPAPI, machine scope) in `secrets\unlock-credential.bin`, readable by SYSTEM and Administrators only.

## Requirements

- Windows 10 2004+ / Windows 11 x64, with a **dedicated local account** for the TV (`HtpcUser`) that has a password.
- [Plex HTPC](https://www.plex.tv/htpc/) and/or Steam.
- For remote control: [System Bridge](https://github.com/timmo001/system-bridge) running **in the HTPC user's session**, and its Home Assistant integration.
- Admin rights for the installation. No .NET runtime is needed with a release zip.

## Install

1. Download the latest release zip and extract it, or clone the repo and run `.\build.ps1` (needs the .NET 10 SDK).
2. `copy config.example.json config.json` and edit it (see below).
3. Sign in once as the HTPC user (the per-user steps run in that session), then from an **elevated** PowerShell:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Install.ps1
   ```
   Run it again whenever you change `config.json`. Use `-Only Screensaver` (or `Kiosk`, `Power`, `Unlock`, `SystemBridge`) to apply one part.
4. Unlock: run `.\Set-UnlockPassword.ps1` (elevated) and type the HTPC user's Windows password, or set it from the settings page. Do it again after changing that password.
5. Home Assistant: see [homeassistant/](homeassistant/). Copy `packages/htpc_companion.yaml`, add the secrets (the unlock ones are in `C:\ProgramData\HtpcCompanion\secrets\homeassistant-secrets.txt`), restart, and add `dashboard-remote.yaml` as a card.

Uninstall: `.\Uninstall.ps1` (add `-RemoveData` to delete config, logs, secrets and videos).

## Configuration (`config.json`)

| Key | Meaning |
|---|---|
| `HtpcUser` | Account shown on the TV (`Name`, or `DOMAIN\Name`). |
| `Kiosk.Apps.<mode>` | `Processes` (names without .exe), `Launch` (path or URI), `PlexHtpc: true` to patch `plex.ini` before launch. Each mode gets a `ha\Mode-<mode>.vbs`. `Mode-off.vbs` suspends the kiosk. |
| `Kiosk.DefaultMode` | Mode used when nothing was requested yet. |
| `Plex.DisableScreensaver` | Turns the Plex screensaver off so the Windows one (Aerial) can start. |
| `Plex.AudioDeviceNameMatch` | Regex on the Windows audio output name (e.g. `DENON`). Empty = Plex audio untouched. |
| `Plex.PreferredAudioDeviceIds` | Endpoint ids in priority order. List them with `scripts\Get-AudioEndpoints.ps1`, with the receiver on and then in standby. |
| `Output.Type` | How to know that the TV / AV receiver is off, to close the screensaver meanwhile. `audio` (any TV or receiver): the HDMI audio endpoint matching `Output.AudioDeviceNameMatch` (default: `Plex.AudioDeviceNameMatch`) is no longer active. If the receiver exposes another endpoint in standby, list the "on" ids in `Output.OnAudioDeviceIds` (default: `Plex.PreferredAudioDeviceIds`). `denon` / `marantz` with `Host`: asks the receiver over Telnet (most reliable). `none`: disabled. Check `logs\output.log` while switching the TV off and on. |
| `Screensaver.Mode` | `hdr`: Apple HDR 4K HEVC files, downloaded to `HdrVideoFolder` (URLs in `scripts\aerial-hdr-urls.txt`). `sdr`: Aerial's streamed catalogue. |
| `Screensaver.WindowsHdr` | `on`, `off` or `unchanged`. HDR videos need `on`. |
| `Screensaver.TimeoutSeconds` | Idle time before the screensaver starts. |
| `Power.NoLockOnDisplayOff` | Stops Windows from locking the session after the display turns off. |
| `Unlock.HomeAssistantIp` | The only IP (with localhost) allowed to call the API. A firewall rule enforces it. |
| `Unlock.ArmSeconds` | How long an arm request stays valid (one unlock max). |
| `Unlock.DisconnectOtherSessions` | Disconnects (does not log off) other users' sessions when arming, to avoid "another user is signed in". |
| `SystemBridge.Enabled` | Watchdog every 10 min. With `HomeAssistantUrl` and a long-lived token in `secrets\ha-token.txt`, it also reloads the HA integration. |

## Admin API (settings page)

The `HtpcUnlock` service also serves an admin API for a settings web page running **on the HTPC itself** (for example Plex Remote): requests from `127.0.0.1` only, with the `AdminApiKey` of `secrets\unlock-settings.json` (a different key from the Home Assistant one) in `X-Api-Key`.

| Route | Purpose |
|---|---|
| `GET /admin/config` | `config.json`, the account whose unlock password is stored, the API port |
| `PUT /admin/config` | Writes `config.json` (previous one kept as `config.json.bak`) and applies the changed parts with the installed copy of `Install.ps1` (`%ProgramFiles%\HtpcCompanion\setup`), run as SYSTEM by `scripts\Apply-Config.ps1` |
| `GET /admin/apply` | Last apply: `state\apply-status.json` and the end of `logs\apply.log` |
| `PUT /admin/password` | `{"password": "..."}`: checks it with Windows, then stores it for the unlock |

The page that calls it must protect itself (Plex Remote asks for a PIN): whoever reaches it can change what runs on the HTPC.

## Troubleshooting

All logs are in `C:\ProgramData\HtpcCompanion\logs`. The unlock service logs to the Windows **Application** event log (source `HtpcUnlock`).

- **The screensaver never starts.** As admin, run `scripts\Invoke-InHtpcSession.ps1 -Script C:\ProgramData\HtpcCompanion\scripts\Test-Screensaver.ps1`, then read `logs\screensaver-test.log`. If the idle timer keeps resetting, something injects input. Also check `powercfg /requests` (a `DISPLAY` request blocks screensavers) and make sure the Plex screensaver is off. Plex re-reads `plex.ini` only when it starts.
- **The Plex screensaver appears instead of Aerial.** Plex was already running when `plex.ini` was patched. Close Plex and start it again from Home Assistant.
- **Remote keys do nothing.** Another window has the focus: check `logs\kiosk.log` ("Focus taken by ..."). System Bridge must run in the HTPC session, not another user's.
- **The session gets locked by itself.** Set `Power.NoLockOnDisplayOff`, and the screensaver "on resume, display logon screen" option stays off.
- **Unlock does nothing.** The lock screen module is loaded by the next lock screen after `Install.ps1`: lock the session once. Then check the Application event log and `logs\credential-provider.log`. `GET /unlock/status` (same API key) shows `configured` (password stored), `armed` and `sessionUnlocked`. To take the module out without the installer, delete the registry key `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers\{1fbbb257-eb71-4367-adb6-5831a3f3fda6}`: the normal password prompt is never removed.
- **Not HDR?** Windows HDR must be on (`logs\hdr.log`). The TV/receiver chain must pass HDR, and only the HDR files (mode `hdr`) are HDR.

## Security notes

- Anyone who can run the arm action in Home Assistant can unlock the HTPC session. Restrict who has access to it.
- The API key is stored in `C:\ProgramData\HtpcCompanion\secrets` (SYSTEM and Administrators only). Only `Unlock.HomeAssistantIp` can reach the port. HTTP is used on the LAN, so keep it on a trusted network.
- Scripts are installed read-only for users, because they run as the HTPC user and, for the watchdog, as SYSTEM.
- Aerial is downloaded from its GitHub release and checked against a pinned SHA-256. Apple videos come from Apple's servers over TLS pinned to Apple Root CA, because Windows often cannot validate that chain. Certificate validation is never disabled.

## License

[PolyForm Noncommercial 1.0.0](LICENSE): free to use, modify and share for any noncommercial purpose. Commercial use requires a separate licence. Third-party software and content: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
Not affiliated with Plex, Apple, Valve, Denon/Marantz, System Bridge or Aerial.
