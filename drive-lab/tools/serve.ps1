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
# Only http://localhost: nothing outside this computer can reach it.
param([int]$Port = 8770, [string]$Games = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\FarmingSimulator2025'))
if ($env:PORT) { $Port = [int]$env:PORT }      # the port the preview assigned
$ErrorActionPreference = 'Stop'

$lab = Split-Path -Parent $PSScriptRoot
$web = Join-Path $lab 'web'
$challenges = Join-Path $lab 'challenges'
$labNetworks = Join-Path $lab 'networks'       # the lab's own AutoDrive networks (only read)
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

while ($listener.IsListening) {
    $ctx = $listener.GetContext()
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
