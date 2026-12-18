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
    Get-ChildItem $editDir -File | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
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
        [System.IO.File]::WriteAllText((Join-Path $editDir "$token.base"), $id)      # which network it is a copy of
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

# ---------------------------------------------------------------------------------------------------------------
# saving into the savegame, backups, the FS25 lock and stopping when idle (decided by the user 2026-12-18,
# features/network_editor_start.feature). AutoDrive reads its AutoDrive_config.xml only when a savegame is loaded and
# writes it again whenever the game saves: so nothing is written while FS25 runs, and before writing, the file the
# editor replaces is backed up (the newest 10 per savegame are kept).

$script:GameProcessNames = @('FarmingSimulator2025Game', 'FarmingSimulator2025')

# whether one of these processes runs (by default FS25's)
function Test-GameRunning([string[]]$names = $script:GameProcessNames) {
    foreach ($n in $names) {
        if (Get-Process -Name $n -ErrorAction SilentlyContinue) { return $true }
    }
    return $false
}

# whether the server should stop: nothing from the page for longer than $seconds (0: never)
function Test-IdleTimeout([datetime]$lastSeen, [datetime]$now, [int]$seconds) {
    if ($seconds -le 0) { return $false }
    return ($now - $lastSeen).TotalSeconds -gt $seconds
}

# the routes of this part: POST /savegame/save, POST /savegame/restore, GET /savegame/backups/<id>, POST /alive
function Get-SavegameRoute([string]$method, [string]$path) {
    if ($method -eq 'POST' -and $path -eq '/savegame/save') { return [pscustomobject]@{ action = 'save'; id = $null } }
    if ($method -eq 'POST' -and $path -eq '/savegame/restore') { return [pscustomobject]@{ action = 'restore'; id = $null } }
    if ($method -eq 'POST' -and $path -eq '/alive') { return [pscustomobject]@{ action = 'alive'; id = $null } }
    if ($method -eq 'GET' -and $path -eq '/game') { return [pscustomobject]@{ action = 'game'; id = $null } }
    if ($method -eq 'GET' -and $path -match '^/savegame/backups/(.+)$') { return [pscustomobject]@{ action = 'backups'; id = $Matches[1] } }
    if ($method -eq 'GET' -and $path -match '^/savegame/version/([^/]+)/([^/]+)$') { return [pscustomobject]@{ action = 'version'; id = $Matches[1]; name = $Matches[2] } }
    return $null
}

# the SHA-256 of a file (read with sharing: the game may have it open), '' when it is missing
function Get-FileSha([string]$file) {
    if (-not (Test-Path $file -PathType Leaf)) { return '' }
    $fs = New-Object System.IO.FileStream($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
                                          [System.IO.FileShare]'ReadWrite, Delete')
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        return -join ($sha.ComputeHash($fs) | ForEach-Object { $_.ToString('x2') })
    } finally {
        $fs.Close()
    }
}

# a copy of $file in $dir as "AutoDrive_config <yyyy-MM-dd HH-mm-ss>.xml" (" (2)" ... when that exists); then only the
# newest $keep are kept. The backup's path
function New-Backup([string]$file, [string]$dir, [int]$keep = 10, [datetime]$now = (Get-Date)) {
    New-Item -ItemType Directory -Force $dir | Out-Null
    $stem = 'AutoDrive_config ' + $now.ToString('yyyy-MM-dd HH-mm-ss')
    $target = Join-Path $dir "$stem.xml"
    for ($i = 2; Test-Path $target; $i++) { $target = Join-Path $dir "$stem ($i).xml" }
    [System.IO.File]::WriteAllBytes($target, [System.IO.File]::ReadAllBytes($file))
    $all = @(Get-ChildItem $dir -File -Filter 'AutoDrive_config *.xml' | Sort-Object Name -Descending)
    if ($all.Count -gt $keep) { $all[$keep..($all.Count - 1)] | Remove-Item -ErrorAction SilentlyContinue }
    return $target
}

# a savegame's id is plain (savegameN): its backup folder, $null for anything else
function Get-BackupDir([string]$backupRoot, [string]$id) {
    if ($id -notmatch '^savegame\d{1,4}$') { return $null }
    return Join-Path $backupRoot $id
}

# the backups of one savegame, newest first: [{ name, label }] (label: "18.12.2026 10:30:00")
function Get-BackupList([string]$backupRoot, [string]$id) {
    $dir = Get-BackupDir $backupRoot $id
    if (-not $dir -or -not (Test-Path $dir -PathType Container)) { return @() }
    $list = @()
    foreach ($f in (Get-ChildItem $dir -File -Filter 'AutoDrive_config *.xml' | Sort-Object Name -Descending)) {
        $label = $f.Name
        if ($f.Name -match '^AutoDrive_config (\d{4})-(\d\d)-(\d\d) (\d\d)-(\d\d)-(\d\d)( \(\d+\))?\.xml$') {
            $label = "$($Matches[3]).$($Matches[2]).$($Matches[1]) $($Matches[4]):$($Matches[5]):$($Matches[6])"
        }
        $list += [pscustomobject]@{ name = $f.Name; label = $label }
    }
    return $list
}

function ConvertTo-BackupListJson($list) {
    $items = @($list | ForEach-Object { '{"name":' + (ConvertTo-Json -Compress $_.name) + ',"label":' + (ConvertTo-Json -Compress $_.label) + '}' })
    return '[' + ($items -join ',') + ']'
}

function New-Answer([int]$status, [string]$body) { return [pscustomobject]@{ status = $status; body = $body } }
# the page says it in German (Windows PowerShell reads this file as ANSI: no umlauts in it)
$script:GameRunningText = 'FS25 is running'

# "In den Spielstand speichern": the edited network (snapshot of $token + request) into the savegame it was copied
# from. { status, body }: 410 unknown editing, 400 not a savegame, 423 FS25 runs, 409 the file changed since it was
# opened (or since this editor last saved it) and not $force, 500 the edit failed (nothing written), 200 saved
# { saved, nodes, savegame, backup }
function Save-IntoSavegame([string]$lua, [string]$lab, [string]$editDir, [string]$token, [string]$request, $list,
                           [string]$backupRoot, [bool]$gameRunning, [bool]$force) {
    $snap = Resolve-EditSnapshot $editDir $token
    if (-not $snap) { return New-Answer 410 '{"error":"Bearbeitung abgelaufen: bitte neu beginnen"}' }
    $baseFile = Join-Path $editDir "$token.base"
    $id = if (Test-Path $baseFile) { [System.IO.File]::ReadAllText($baseFile) } else { '' }
    $target = Resolve-NetworkFile $list $id
    $entry = @($list | Where-Object { $_.id -ceq $id })
    if (-not $target -or $entry.Count -eq 0 -or $entry[0].source -ne 'savegame') {
        return New-Answer 400 '{"notSavegame":true,"error":"not a savegame"}'
    }
    if ($gameRunning) { return New-Answer 423 ('{"game":true,"error":' + (ConvertTo-Json -Compress $script:GameRunningText) + '}') }
    $lastFile = Join-Path $editDir "$token.last"
    $known = if (Test-Path $lastFile) { [System.IO.File]::ReadAllText($lastFile) } else { Get-FileSha $snap }
    $now = Get-FileSha $target
    if ($now -ne $known -and -not $force) {
        return New-Answer 409 '{"changed":true,"error":"the savegame changed since it was opened"}'
    }
    $tmp = Join-Path $editDir "$token.saving"
    try {
        $out = Invoke-LabEdit $lua $lab $snap $request $tmp
        if ($out -notmatch '"saved":true' -or -not (Test-Path $tmp)) {
            if (-not $out) { $out = '{"error":"nichts geschrieben"}' }
            return New-Answer 500 $out
        }
        $backup = New-Backup $target (Get-BackupDir $backupRoot $id)
        [System.IO.File]::WriteAllBytes($target, [System.IO.File]::ReadAllBytes($tmp))
        [System.IO.File]::WriteAllText($lastFile, (Get-FileSha $target))
        $nodes = if ($out -match '"nodes":(\d+)') { $Matches[1] } else { 'null' }
        return New-Answer 200 ('{"saved":true,"nodes":' + $nodes + ',"savegame":' + (ConvertTo-Json -Compress $id) +
                               ',"backup":' + (ConvertTo-Json -Compress $backup) + '}')
    } finally {
        Remove-Item $tmp -ErrorAction SilentlyContinue
    }
}

# "zurueckholen" (restore): a backup ($name, one of Get-BackupList's) back into its savegame; the file it replaces is backed up
# first. { status, body }: 400 not a savegame, 404 no such backup, 423 FS25 runs, 200 { restored, backup }
function Restore-Backup($list, [string]$id, [string]$name, [string]$backupRoot, [bool]$gameRunning) {
    $entry = @($list | Where-Object { $_.id -ceq $id })
    if ($entry.Count -eq 0 -or $entry[0].source -ne 'savegame') { return New-Answer 400 '{"error":"kein Spielstand"}' }
    $known = @(Get-BackupList $backupRoot $id | Where-Object { $_.name -ceq $name })
    if ($known.Count -eq 0) { return New-Answer 404 '{"error":"no such backup"}' }
    if ($gameRunning) { return New-Answer 423 ('{"game":true,"error":' + (ConvertTo-Json -Compress $script:GameRunningText) + '}') }
    $dir = Get-BackupDir $backupRoot $id
    $bytes = [System.IO.File]::ReadAllBytes((Join-Path $dir $name))      # read first: the backup below may prune it
    $backup = New-Backup $entry[0].path $dir
    [System.IO.File]::WriteAllBytes($entry[0].path, $bytes)
    return New-Answer 200 ('{"restored":true,"backup":' + (ConvertTo-Json -Compress $backup) + '}')
}

# Test-GameRunning with the given names, FS25's when none are given
function Test-GameRunningOf([string[]]$names) {
    if ($names -and $names.Count -gt 0) { return Test-GameRunning $names }
    return Test-GameRunning
}

# the file of a backup ("Version") of a savegame: only a name Get-BackupList gives; $null for anything else
function Resolve-BackupFile([string]$backupRoot, [string]$id, [string]$name) {
    $known = @(Get-BackupList $backupRoot $id | Where-Object { $_.name -ceq $name })
    if ($known.Count -eq 0) { return $null }
    return Join-Path (Get-BackupDir $backupRoot $id) $name
}
