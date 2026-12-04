# Packs probe\FS25_PerfProbe into FS25_PerfProbe.zip.
#   powershell -ExecutionPolicy Bypass -File .\tools\build.ps1            build into .\dist
#   powershell -ExecutionPolicy Bypass -File .\tools\build.ps1 -Install   build and copy into the FS25 mods folder
# -OutDir / -ModsDir override the target folders (used by the tests).
[CmdletBinding()]
param(
    [switch]$Install,
    [string]$OutDir,
    [string]$ModsDir
)
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'probe\FS25_PerfProbe'
if (-not $OutDir) { $OutDir = Join-Path $root 'dist' }
$icon = Join-Path $src 'icon_PerfProbe.dds'
if (-not (Test-Path $icon)) { & (Join-Path $PSScriptRoot 'make-icon.ps1') -Path $icon }

New-Item -ItemType Directory -Force $OutDir | Out-Null
$zip = Join-Path $OutDir 'FS25_PerfProbe.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::Open($zip, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    Get-ChildItem $src -File -Recurse | ForEach-Object {
        # forward slashes: FS expects zip entries like a normal zip tool writes them
        $rel = $_.FullName.Substring($src.Length + 1).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $rel) | Out-Null
    }
} finally {
    $archive.Dispose()
}
"Built: $zip"

if ($Install) {
    if (-not $ModsDir) {
        $docs = [Environment]::GetFolderPath('MyDocuments')
        $ModsDir = Join-Path $docs 'My Games\FarmingSimulator2025\mods'
        if (-not (Test-Path $ModsDir)) { $ModsDir = Join-Path $env:USERPROFILE 'Documents\My Games\FarmingSimulator2025\mods' }
    }
    if (-not (Test-Path $ModsDir)) { throw "FS25 mods folder not found: $ModsDir" }
    Copy-Item $zip $ModsDir -Force
    "Installed: $(Join-Path $ModsDir 'FS25_PerfProbe.zip')"
}
