#requires -RunAsAdministrator
<#
.SYNOPSIS
  Stores the HTPC user's Windows password for the Home Assistant unlock.
.DESCRIPTION
  The password is checked (LogonUser), then stored in %ProgramData%\HtpcCompanion\secrets\unlock-credential.bin, encrypted
  with DPAPI (machine scope) and readable by SYSTEM and Administrators only. The lock screen module gets it from the
  HtpcUnlock service only while Home Assistant has armed an unlock. Run it again after changing that password.
#>
param([string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'))
$ErrorActionPreference = 'Stop'
$exe = Join-Path $env:ProgramFiles 'HtpcCompanion\HtpcUnlock.exe'
if (-not (Test-Path $exe)) { throw 'HtpcUnlock is not installed: run Install.ps1 first' }
$cfgFile = if (Test-Path $ConfigPath) { $ConfigPath } else { Join-Path $env:ProgramData 'HtpcCompanion\config.json' }
$cfg = Get-Content $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
$user = if ($cfg.HtpcUser -match '\\|@') { $cfg.HtpcUser } else { "$env:COMPUTERNAME\$($cfg.HtpcUser)" }
$sec = Read-Host "Windows password of $user (hidden)" -AsSecureString
$password = [Net.NetworkCredential]::new('', $sec).Password
if (-not $password) { throw 'Empty password' }
$password | & $exe set-password --user $user
$rc = $LASTEXITCODE; $password = $null
if ($rc -ne 0) { throw "Password not stored (code $rc)" }
Restart-Service HtpcUnlock
'Done. Test: lock the HTPC session, then use the Unlock button in Home Assistant.'
