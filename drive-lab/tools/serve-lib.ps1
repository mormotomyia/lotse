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

# ---------------------------------------------------------------------------------------------------------------
# the network editor (asked for by the user 2026-12-10): the page keeps a list of operations; every change replays
# them in Lua (drive-lab/edit.lua, network.ADEdit) on a snapshot of the network taken when editing starts (a copy:
# the game may save its file meanwhile). Saved networks go to drive-lab/networks only, never to a savegame folder.

# the editor's routes: POST /edit/start, POST /edit, POST /edit/xml, POST /networks/<name>; $null for anything else
function Get-EditRoute([string]$method, [string]$path) {
    if ($method -ne 'POST') { return $null }
    if ($path -eq '/edit/start') { return [pscustomobject]@{ action = 'start'; name = $null } }
    if ($path -eq '/edit') { return [pscustomobject]@{ action = 'edit'; name = $null } }
    if ($path -eq '/edit/xml') { return [pscustomobject]@{ action = 'xml'; name = $null } }
    if ($path -match '^/networks/(.+)$') { return [pscustomobject]@{ action = 'save'; name = $Matches[1] } }
    return $null
}

# an editing session's token: 16 lowercase hex digits (it names the snapshot's file)
function Test-EditToken([string]$token) {
    return [bool]($token -cmatch '^[0-9a-f]{16}$')
}

# a snapshot of a listed network (by id) in $editDir as <token>.xml; its token, $null for an id not listed.
# Snapshots older than a day are cleared away.
function New-EditSnapshot($list, [string]$id, [string]$editDir) {
    $file = Resolve-NetworkFile $list $id
    if (-not $file) { return $null }
    New-Item -ItemType Directory -Force $editDir | Out-Null
    Get-ChildItem $editDir -File -Filter '*.xml' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
        Remove-Item -ErrorAction SilentlyContinue
    $bytes = New-Object byte[] 8
    (New-Object System.Security.Cryptography.RNGCryptoServiceProvider).GetBytes($bytes)
    $token = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    # read with sharing: the game may have the file open
    $fs = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
                                          [System.IO.FileShare]'ReadWrite, Delete')
    try {
        $ms = New-Object System.IO.MemoryStream
        $fs.CopyTo($ms)
        [System.IO.File]::WriteAllBytes((Join-Path $editDir "$token.xml"), $ms.ToArray())
    } finally {
        $fs.Close()
    }
    return $token
}

# the snapshot file of a token, $null unless the token is one and its file exists
function Resolve-EditSnapshot([string]$editDir, [string]$token) {
    if (-not (Test-EditToken $token)) { return $null }
    $file = Join-Path $editDir "$token.xml"
    if (Test-Path $file -PathType Leaf) { return $file }
    return $null
}

# runs a lab script with LuaJIT on files given as arguments, its output (JSON text); a script that fails without
# output: { "error": its stderr }
function Invoke-LabArgs([string]$lua, [string]$lab, [string]$script, [string[]]$files) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $lua
    $psi.Arguments = (@('"' + (Join-Path $lab $script) + '"') + @($files | ForEach-Object { '"' + $_ + '"' })) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    $err = $errTask.Result
    if ($p.ExitCode -ne 0 -and -not $out) {
        return '{"error":' + (ConvertTo-Json -Compress $err) + '}'
    }
    return $out
}

# edit.lua on a network file with a request (JSON text: { ops, check, info }); with $outFile the edited network is
# written there as AutoDrive XML
function Invoke-LabEdit([string]$lua, [string]$lab, [string]$network, [string]$request, [string]$outFile = '') {
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($tmp, $request, (New-Object System.Text.UTF8Encoding($false)))
        $files = @($network, $tmp)
        if ($outFile) { $files += $outFile }
        return Invoke-LabArgs $lua $lab 'edit.lua' $files
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
}

# "Speichern als": the edited network (snapshot + request) as drive-lab/networks/<name>.xml. { status, body }:
# 400 a name that is not plain (letters, digits, - and _), 409 it exists and $overwrite is not set, 500 the edit failed
# (nothing written), 200 saved
function Save-EditedNetwork([string]$lua, [string]$lab, [string]$network, [string]$request, [string]$labNetworks,
                            [string]$name, [bool]$overwrite) {
    if (-not (Test-ChallengeName $name)) { return [pscustomobject]@{ status = 400; body = '{"error":"Name: Buchstaben, Ziffern, - und _"}' } }
    $root = [System.IO.Path]::GetFullPath($labNetworks)
    $target = [System.IO.Path]::GetFullPath((Join-Path $root "$name.xml"))
    if (-not $target.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        return [pscustomobject]@{ status = 400; body = '{"error":"Name: kein Pfad"}' }
    }
    if ((Test-Path $target) -and -not $overwrite) {
        return [pscustomobject]@{ status = 409; body = '{"error":"exists"}' }
    }
    $tmp = Join-Path $root ".$name.saving"
    try {
        $out = Invoke-LabEdit $lua $lab $network $request $tmp
        if ($out -notmatch '"saved":true' -or -not (Test-Path $tmp)) {
            if (-not $out) { $out = '{"error":"nichts geschrieben"}' }
            return [pscustomobject]@{ status = 500; body = $out }
        }
        Move-Item -Force $tmp $target
        return [pscustomobject]@{ status = 200; body = $out }
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
}
