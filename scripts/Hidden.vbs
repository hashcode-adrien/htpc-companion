' Runs a PowerShell script with no window at all (no console flash, no focus theft).
' Usage: wscript.exe //B //nologo Hidden.vbs "C:\path\script.ps1" [args...]
' Waits for the script and returns its exit code (so scheduled tasks show the real state).
Set sh = CreateObject("WScript.Shell")
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & WScript.Arguments(0) & """"
For i = 1 To WScript.Arguments.Count - 1
  cmd = cmd & " """ & WScript.Arguments(i) & """"
Next
WScript.Quit sh.Run(cmd, 0, True)
