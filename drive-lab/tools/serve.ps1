# drive-lab local web server (Windows PowerShell 5.1, no installation needed).
#   powershell -ExecutionPolicy Bypass -File drive-lab/tools/serve.ps1 [-Port 8770]
# Serves drive-lab/web, runs challenges with LuaJIT and keeps the user's challenges in drive-lab/challenges.
#   GET  /                      web/index.html (and every other file of web/)
#   POST /run                   body: a challenge (JSON) -> the run (JSON, from drive-lab/run.lua)
#   POST /plan                  body: start, goal, waypoints, obstacles, gap (JSON) -> the way (drive-lab/plan.lua)
#   GET  /challenges            the names of the saved challenges (JSON array)
#   GET  /challenges/<name>     one challenge
#   POST /challenges/<name>     save one (name: letters, digits, - and _)
#   GET  /networks              the AutoDrive road networks: every savegame's AutoDrive_config.xml (in -Games) and
#                               drive-lab/networks/*.xml, as a JSON array of { id, label, source }
#   GET  /network/<id>          one of them, read by drive-lab/network.lua (JSON). Only ids of that list; nothing is
#                               ever written to a savegame folder
#   GET  /check/<id>            the network check of one of them (drive-lab/check.lua, JSON): findings
#                               with German texts and a summary per kind. The same ids, only read
#   POST /edit/start            the network editor: body { base: <id> } -> { token }: a snapshot of that network to edit
#                               (a copy in the temp folder; the original is only read)
#   POST /edit                  body { token, ops, check, info } -> the snapshot with the operations replayed
#                               (drive-lab/edit.lua): the network, each operation's result, its check (JSON)
#   POST /edit/xml              body { token, ops } -> the edited network as AutoDrive XML (download)
#   POST /networks/<name>       body { token, ops, overwrite } -> saved as drive-lab/networks/<name>.xml (409 when it
#                               exists and overwrite is not set). Never into a savegame folder
#   POST /savegame/save         body { token, ops, force } -> the edited network into the savegame it was copied from,
#                               after a backup (only savegames; 423 while FS25 runs, 409 when the savegame changed since
#                               it was opened, unless force)
#   GET  /savegame/backups/<id> the backups of a savegame, newest first (JSON array of { name, label })
#   GET  /savegame/version/<id>/<name> one backup of a savegame as a network (network.lua, JSON), to look at
#   POST /savegame/restore      body { base, name } -> that backup back into the savegame (after a backup; 423 while FS25 runs)
#   GET  /game                  { running }: whether FS25 runs (the save button says so)
#   POST /alive                 the page is open (with -IdleStop the server stops when nothing calls for that long)
# Only http://localhost: nothing outside this computer can reach it.
param([int]$Port = 8770, [string]$Games = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\FarmingSimulator2025'),
      [string]$BackupRoot = '',      # the backups of saved savegames (default: <Games>\AutoDrive-Netz-Editor\Sicherungen)
      [int]$IdleStop = 0,            # seconds without any call from the page after which the server stops (0: never)
      [string[]]$GameProcesses = @())   # the game's process names (default: FS25's; tests give others)
if (-not $BackupRoot) { $BackupRoot = Join-Path $Games 'AutoDrive-Netz-Editor\Sicherungen' }
if ($env:PORT) { $Port = [int]$env:PORT }      # the port the preview assigned
$ErrorActionPreference = 'Stop'

$lab = Split-Path -Parent $PSScriptRoot
$web = Join-Path $lab 'web'
$challenges = Join-Path $lab 'challenges'
$labNetworks = Join-Path $lab 'networks'       # the lab's own AutoDrive networks (the editor saves here)
$editDir = Join-Path ([System.IO.Path]::GetTempPath()) 'drive-lab-edit'      # the editor's snapshots
New-Item -ItemType Directory -Force $challenges | Out-Null

. (Join-Path $PSScriptRoot 'serve-lib.ps1')

$lua = Find-LuaJit
if (-not $lua) { throw 'luajit not found (winget install DEVCOM.LuaJIT)' }

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Host "drive-lab: http://localhost:$Port/  (Ctrl+C to stop)"

function Send($ctx, [int]$status, [string]$type, [byte[]]$bytes) {
    $ctx.Response.StatusCode = $status
    $ctx.Response.ContentType = $type
    $ctx.Response.Headers.Add('Cache-Control', 'no-store')
    $ctx.Response.ContentLength64 = $bytes.Length
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.OutputStream.Close()
}
function SendText($ctx, [int]$status, [string]$type, [string]$text) {
    Send $ctx $status $type ([System.Text.Encoding]::UTF8.GetBytes($text))
}

$lastSeen = Get-Date
while ($listener.IsListening) {
    # wait for a call, a few seconds at a time, so the server can stop when the page has been closed (-IdleStop)
    $pending = $listener.BeginGetContext($null, $null)
    while (-not $pending.AsyncWaitHandle.WaitOne(2000)) {
        if (Test-IdleTimeout $lastSeen (Get-Date) $IdleStop) { $listener.Stop(); exit 0 }
    }
    $ctx = $listener.EndGetContext($pending)
    $lastSeen = Get-Date
    try {
        $req = $ctx.Request
        $path = [System.Uri]::UnescapeDataString($req.Url.AbsolutePath)
        $body = ''
        if ($req.HasEntityBody) {
            $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $body = $reader.ReadToEnd()
            $reader.Close()
        }
        if ($req.HttpMethod -eq 'POST' -and $path -eq '/run') {
            SendText $ctx 200 'application/json' (Invoke-LabRun $lua $lab $body)
        } elseif ($req.HttpMethod -eq 'POST' -and $path -eq '/plan') {
            SendText $ctx 200 'application/json' (Invoke-LabRun $lua $lab $body 'plan.lua')
        } elseif ($req.HttpMethod -eq 'GET' -and $path -eq '/challenges') {
            $names = @(Get-ChildItem $challenges -Filter '*.json' | ForEach-Object { '"' + $_.BaseName + '"' })
            SendText $ctx 200 'application/json' ('[' + ($names -join ',') + ']')
        } elseif ($req.HttpMethod -eq 'GET' -and $path -eq '/networks') {
            SendText $ctx 200 'application/json' (ConvertTo-NetworkListJson (Get-NetworkList $Games $labNetworks))
        } elseif ($sg = Get-SavegameRoute $req.HttpMethod $path) {
            if ($sg.action -eq 'alive') { SendText $ctx 200 'application/json' '{"alive":true}'; continue }
            if ($sg.action -eq 'game') { SendText $ctx 200 'application/json' ('{"running":' + ([string](Test-GameRunningOf $GameProcesses)).ToLower() + '}'); continue }
            $list = Get-NetworkList $Games $labNetworks
            if ($sg.action -eq 'version') {
                $file = Resolve-BackupFile $BackupRoot $sg.id $sg.name
                if (-not $file) { SendText $ctx 404 'application/json' '{"error":"no such version"}'; continue }
                SendText $ctx 200 'application/json' (Invoke-LabFile $lua $lab 'network.lua' $file); continue
            }
            if ($sg.action -eq 'backups') { SendText $ctx 200 'application/json' (ConvertTo-BackupListJson (Get-BackupList $BackupRoot $sg.id)); continue }
            $q = $null
            try { $q = $body | ConvertFrom-Json } catch { }
            if (-not $q) { SendText $ctx 400 'application/json' '{"error":"no JSON"}'; continue }
            if ($sg.action -eq 'save') {
                $r = Save-IntoSavegame $lua $lab $editDir ([string]$q.token) $body $list $BackupRoot (Test-GameRunningOf $GameProcesses) ([bool]$q.force)
            } else {
                $r = Restore-Backup $list ([string]$q.base) ([string]$q.name) $BackupRoot (Test-GameRunningOf $GameProcesses)
            }
            SendText $ctx $r.status 'application/json' $r.body
        } elseif ($edit = Get-EditRoute $req.HttpMethod $path) {
            $q = $null
            try { $q = $body | ConvertFrom-Json } catch { }
            if (-not $q) { SendText $ctx 400 'application/json' '{"error":"kein JSON"}'; continue }
            if ($edit.action -eq 'start') {
                $token = New-EditSnapshot (Get-NetworkList $Games $labNetworks) ([string]$q.base) $editDir
                if (-not $token) { SendText $ctx 404 'application/json' '{"error":"unbekanntes Netz"}'; continue }
                SendText $ctx 200 'application/json' ('{"token":"' + $token + '"}')
                continue
            }
            $snap = Resolve-EditSnapshot $editDir ([string]$q.token)
            if (-not $snap) { SendText $ctx 410 'application/json' '{"error":"Bearbeitung abgelaufen: bitte neu beginnen"}'; continue }
            if ($edit.action -eq 'edit') {
                SendText $ctx 200 'application/json' (Invoke-LabEdit $lua $lab $snap $body)
            } elseif ($edit.action -eq 'xml') {
                $tmp = Join-Path $editDir ([string]$q.token + '.download')
                try {
                    $out = Invoke-LabEdit $lua $lab $snap $body $tmp
                    if ($out -notmatch '"saved":true' -or -not (Test-Path $tmp)) { SendText $ctx 500 'application/json' $out; continue }
                    $ctx.Response.Headers.Add('Content-Disposition', 'attachment; filename="AutoDrive_config.xml"')
                    Send $ctx 200 'application/xml' ([System.IO.File]::ReadAllBytes($tmp))
                } finally {
                    Remove-Item $tmp -ErrorAction SilentlyContinue
                }
            } else {
                $r = Save-EditedNetwork $lua $lab $snap $body $labNetworks $edit.name ([bool]$q.overwrite)
                SendText $ctx $r.status 'application/json' $r.body
            }
        } elseif ($req.HttpMethod -eq 'GET' -and ($route = Get-NetworkRoute $path)) {
            $file = Resolve-NetworkFile (Get-NetworkList $Games $labNetworks) $route.id
            if (-not $file) { SendText $ctx 404 'text/plain' 'unknown network'; continue }
            SendText $ctx 200 'application/json' (Invoke-LabFile $lua $lab $route.script $file)
        } elseif ($path -match '^/challenges/(.+)$') {
            $name = $Matches[1]
            if (-not (Test-ChallengeName $name)) { SendText $ctx 400 'text/plain' 'bad name'; continue }
            $file = Join-Path $challenges "$name.json"
            if ($req.HttpMethod -eq 'POST') {
                [System.IO.File]::WriteAllText($file, $body, (New-Object System.Text.UTF8Encoding($false)))
                SendText $ctx 200 'application/json' '{"saved":true}'
            } elseif (Test-Path $file) {
                SendText $ctx 200 'application/json' ([System.IO.File]::ReadAllText($file))
            } else {
                SendText $ctx 404 'text/plain' 'not found'
            }
        } else {
            $file = Resolve-WebFile $web $path
            if ($file) {
                Send $ctx 200 (Get-ContentType $file) ([System.IO.File]::ReadAllBytes($file))
            } else {
                SendText $ctx 404 'text/plain' 'not found'
            }
        }
    } catch {
        try { SendText $ctx 500 'text/plain' $_.Exception.Message } catch { }
    }
}
