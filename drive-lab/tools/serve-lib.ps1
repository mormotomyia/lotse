# Helpers of the drive-lab web server (serve.ps1); tests: drive-lab/tools/serve-lib.Tests.ps1

function Find-LuaJit {
    $cmd = Get-Command luajit -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($c in @("$env:LOCALAPPDATA\Programs\LuaJIT\bin\luajit.exe", "$env:ProgramFiles\LuaJIT\bin\luajit.exe")) {
        if (Test-Path $c) { return $c }
    }
    return $null
}

# a challenge's name: letters, digits, - and _ only (no paths)
function Test-ChallengeName([string]$name) {
    return $name -match '^[A-Za-z0-9_-]{1,64}$'
}

function Get-ContentType([string]$file) {
    switch ([System.IO.Path]::GetExtension($file).ToLower()) {
        '.html' { 'text/html; charset=utf-8' }
        '.js' { 'text/javascript; charset=utf-8' }
        '.css' { 'text/css; charset=utf-8' }
        '.json' { 'application/json' }
        '.png' { 'image/png' }
        '.svg' { 'image/svg+xml' }
        default { 'application/octet-stream' }
    }
}

# the file of web/ for a URL path, $null if there is none or the path leaves web/
function Resolve-WebFile([string]$web, [string]$path) {
    if ($path -eq '/' -or $path -eq '') { $path = '/index.html' }
    $full = [System.IO.Path]::GetFullPath((Join-Path $web $path.TrimStart('/')))
    $root = [System.IO.Path]::GetFullPath($web)
    if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
    if (Test-Path $full -PathType Leaf) { return $full }
    return $null
}

# runs one challenge (JSON text) with LuaJIT (run.lua, or the script given, e.g. plan.lua), its answer as JSON text
function Invoke-LabRun([string]$lua, [string]$lab, [string]$challenge, [string]$script = 'run.lua') {
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($tmp, $challenge, (New-Object System.Text.UTF8Encoding($false)))
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $lua
        $psi.Arguments = '"' + (Join-Path $lab $script) + '" "' + $tmp + '"'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd()
        $err = $p.StandardError.ReadToEnd()
        $p.WaitForExit()
        if ($p.ExitCode -ne 0 -and -not $out) {
            return '{"error":' + (ConvertTo-Json -Compress $err) + '}'
        }
        return $out
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
}
