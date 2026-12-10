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
        return Invoke-LabFile $lua $lab $script $tmp
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
}

# runs a script of the lab (e.g. network.lua) with LuaJIT on a file (only read), its output (JSON text); a script that
# fails without output: { "error": its stderr }
function Invoke-LabFile([string]$lua, [string]$lab, [string]$script, [string]$file) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $lua
    $psi.Arguments = '"' + (Join-Path $lab $script) + '" "' + $file + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()      # both at once: a full stderr pipe must not block stdout
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    $err = $errTask.Result
    if ($p.ExitCode -ne 0 -and -not $out) {
        return '{"error":' + (ConvertTo-Json -Compress $err) + '}'
    }
    return $out
}

# ---------------------------------------------------------------------------------------------------------------
# AutoDrive road networks (decided by the user 2026-12-08: the road network of the mod AutoDrive). Only read: nothing
# is ever written to a savegame folder.

# the <MapName> of an AutoDrive config, read from the file's head only (it comes in the first lines); '' if none
function Get-MapName([string]$file) {
    $fs = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
                                          [System.IO.FileShare]'ReadWrite, Delete')
    try {
        $buf = New-Object byte[] 8192
        $n = $fs.Read($buf, 0, $buf.Length)
        $head = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
    } finally {
        $fs.Close()
    }
    if ($head -match '<MapName>\s*([^<]*?)\s*</MapName>') { return $Matches[1] }
    return ''
}

# the networks there are: { id, label, source ('savegame' | 'lab'), path }. Every <games>\savegameN\AutoDrive_config.xml
# (by N), labelled "savegameN (<MapName>)", then every <labNetworks>\*.xml with a plain name (letters, digits, - and _)
function Get-NetworkList([string]$games, [string]$labNetworks) {
    $list = @()
    if ($games -and (Test-Path $games -PathType Container)) {
        $dirs = Get-ChildItem $games -Directory | Where-Object { $_.Name -match '^savegame(\d+)$' } |
                Sort-Object { [int]($_.Name -replace '^savegame', '') }
        foreach ($d in $dirs) {
            $f = Join-Path $d.FullName 'AutoDrive_config.xml'
            if (-not (Test-Path $f -PathType Leaf)) { continue }
            $map = ''
            try { $map = Get-MapName $f } catch { }
            $label = if ($map) { "$($d.Name) ($map)" } else { $d.Name }
            $list += [pscustomobject]@{ id = $d.Name; label = $label; source = 'savegame'; path = $f }
        }
    }
    if ($labNetworks -and (Test-Path $labNetworks -PathType Container)) {
        foreach ($f in (Get-ChildItem $labNetworks -File -Filter '*.xml' | Sort-Object Name)) {
            if ($f.BaseName -notmatch '^[A-Za-z0-9_-]{1,64}$') { continue }
            $list += [pscustomobject]@{ id = 'lab-' + $f.BaseName; label = 'drive-lab: ' + $f.BaseName; source = 'lab'; path = $f.FullName }
        }
    }
    return $list
}

# the list for the page: [{ id, label, source }] (no paths)
function ConvertTo-NetworkListJson($list) {
    $items = @($list | ForEach-Object { '{"id":' + (ConvertTo-Json -Compress $_.id) + ',"label":' + (ConvertTo-Json -Compress $_.label) +
                                         ',"source":' + (ConvertTo-Json -Compress $_.source) + '}' })
    return '[' + ($items -join ',') + ']'
}

# the file of a network id, $null unless the id is one of the list's (an id is never used as a path)
function Resolve-NetworkFile($list, [string]$id) {
    if (-not $id) { return $null }
    foreach ($n in $list) { if ($n.id -ceq $id) { return $n.path } }
    return $null
}

# the lab script and network id of a GET path: /network/<id> -> network.lua (the network), /check/<id> -> check.lua
# (its network check); $null for any other path. The id is only looked up in the list (Resolve-NetworkFile)
function Get-NetworkRoute([string]$path) {
    if ($path -match '^/network/(.+)$') { return [pscustomobject]@{ script = 'network.lua'; id = $Matches[1] } }
    if ($path -match '^/check/(.+)$') { return [pscustomobject]@{ script = 'check.lua'; id = $Matches[1] } }
    return $null
}
