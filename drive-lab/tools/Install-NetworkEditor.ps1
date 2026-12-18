# Installs the AutoDrive network editor for starting it alone (decided by the user 2026-12-18,
# features/network_editor_start.feature): copies what it needs from drive-lab into a folder of its own (so working on
# drive-lab never breaks it; running this again brings it up to date) and puts the icon "AutoDrive-Netz-Editor" on
# the desktop. Nothing else on the computer is changed.
#   powershell -ExecutionPolicy Bypass -File drive-lab/tools/Install-NetworkEditor.ps1
param([string]$Target = (Join-Path $HOME 'AutoDrive-Netz-Editor'),
      [string]$Desktop = [Environment]::GetFolderPath('Desktop'))
$ErrorActionPreference = 'Stop'
$lab = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)

# what the editor's server and page need: the page, the Lua, the scripts the server runs, the server and the launcher
New-Item -ItemType Directory -Force $Target | Out-Null
foreach ($d in @('web', 'lua')) {
    $to = Join-Path $Target $d
    if (Test-Path $to) { Remove-Item -Recurse -Force $to }
    Copy-Item -Recurse (Join-Path $lab $d) $to
}
foreach ($f in @('edit.lua', 'network.lua', 'check.lua', 'run.lua', 'plan.lua')) {
    Copy-Item -Force (Join-Path $lab $f) (Join-Path $Target $f)
}
New-Item -ItemType Directory -Force (Join-Path $Target 'tools') | Out-Null
foreach ($f in @('serve.ps1', 'serve-lib.ps1', 'Start-NetworkEditor.ps1', 'start-editor.vbs')) {
    Copy-Item -Force (Join-Path $lab "tools\$f") (Join-Path $Target "tools\$f")
}

# the icon's picture: a road with two lanes and AutoDrive's points on a green square (PNG inside an .ico)
Add-Type -AssemblyName System.Drawing
$size = 256
$bmp = New-Object System.Drawing.Bitmap($size, $size)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'
$g.Clear([System.Drawing.Color]::Transparent)
$bg = New-Object System.Drawing.Drawing2D.GraphicsPath
$r = 48
$bg.AddArc(8, 8, $r, $r, 180, 90); $bg.AddArc(248 - $r, 8, $r, $r, 270, 90)
$bg.AddArc(248 - $r, 248 - $r, $r, $r, 0, 90); $bg.AddArc(8, 248 - $r, $r, $r, 90, 90); $bg.CloseFigure()
$g.FillPath((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 62, 122, 52))), $bg)
$road = New-Object System.Drawing.Drawing2D.GraphicsPath
$road.AddBezier(40, 220, 60, 120, 150, 150, 216, 40)
$g.DrawPath((New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 70, 70, 70), 64)), $road)
$dash = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 7)
$dash.DashPattern = @(2.5, 2)
$g.DrawPath($dash, $road)
foreach ($p in @(@(46, 200), @(92, 150), @(150, 128), @(196, 74))) {
    $g.FillEllipse([System.Drawing.Brushes]::Gold, $p[0] - 13, $p[1] - 13, 26, 26)
    $g.DrawEllipse((New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 40, 40, 40), 4)), $p[0] - 13, $p[1] - 13, 26, 26)
}
$g.Dispose()
$ms = New-Object System.IO.MemoryStream
$bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
$png = $ms.ToArray()
$ico = New-Object System.IO.MemoryStream
$w = New-Object System.IO.BinaryWriter($ico)
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]1)                     # icon, one image
$w.Write([byte]0); $w.Write([byte]0); $w.Write([byte]0); $w.Write([byte]0)        # 256 x 256, no palette
$w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$png.Length); $w.Write([uint32]22)
$w.Write($png)
$w.Flush()
$icon = Join-Path $Target 'editor.ico'
[System.IO.File]::WriteAllBytes($icon, $ico.ToArray())

# the desktop icon: wscript runs the launcher without any window
$lnk = Join-Path $Desktop 'AutoDrive-Netz-Editor.lnk'
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$s.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
$s.Arguments = '"' + (Join-Path $Target 'tools\start-editor.vbs') + '"'
$s.WorkingDirectory = $Target
$s.IconLocation = "$icon,0"
$s.Description = 'AutoDrive-Netz-Editor: AutoDrive-Wege im Browser bearbeiten'
$s.Save()
"Installed into $Target, icon: $lnk"
