' Silent widget launch: no flashing PowerShell console window.
' Double-click to start (or re-click anytime to reveal the widget).
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -STA -NoProfile -NonInteractive -ExecutionPolicy Bypass -File """ & dir & "\widget.ps1"""
sh.Run cmd, 0, False
