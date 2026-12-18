' The desktop icon of the AutoDrive network editor runs this: Start-NetworkEditor.ps1 without any window.
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & dir & "\Start-NetworkEditor.ps1""", 0, False
