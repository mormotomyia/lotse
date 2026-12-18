# Claude Code PreToolUse hook (.claude/settings.json): no session works in the main checkout. Every session works in a
# worktree of its own (AGENTS.md, "First: a worktree of your own"); on 2026-12-18 one made its branch in the main checkout
# instead, and the next one edited files there without noticing which branch it was on.
#
# Refuses (exit 2, the reason on stderr, which Claude Code hands to the session):
#   - Edit, Write, NotebookEdit of a file of the main checkout, from any session
#   - a git command run in the main checkout (or pointed at it with git -C) that commits, changes its files or switches its
#     branch. Let through there: git switch/checkout main, git merge --ff-only, git pull --ff-only (how work gets onto
#     main, AGENTS.md), git worktree, and everything that only reads (git stash list and show too).
# Not seen: files changed by other shell commands (sed -i, >, Set-Content). The rule in AGENTS.md still holds for them.
# Tests: tests/guard-main-checkout.Tests.ps1.

$ErrorActionPreference = 'Stop'

function Get-Normal([string]$path) {
    return ([IO.Path]::GetFullPath($path) -replace '\\', '/').TrimEnd('/')
}

#--- the checkout a folder is in: @{ Top; Main } (Main: the main checkout of its repository), or $null outside git
function Get-Checkout([string]$dir) {
    while ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { $dir = Split-Path -Parent $dir }
    if (-not $dir) { return $null }
    $ErrorActionPreference = 'Continue'
    $lines = @(& git -C $dir rev-parse --path-format=absolute --show-toplevel --git-common-dir 2>$null)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -lt 2) { return $null }
    $common = Get-Normal $lines[1]
    if (-not $common.EndsWith('/.git')) { return $null }    # a bare repository: no main checkout
    return @{ Top = (Get-Normal $lines[0]); Main = $common.Substring(0, $common.Length - 5) }
}

function Test-InMainCheckout([string]$dir) {
    $c = Get-Checkout $dir
    return ($null -ne $c) -and ($c.Top -ieq $c.Main)
}

function Deny([string]$what, [string]$where) {
    [Console]::Error.WriteLine(
        "Refused ($what): $where is the main checkout. No session works there or on main (AGENTS.md). " +
        "Make a worktree of your own first and work only in it: EnterWorktree, or " +
        "'git worktree add .claude/worktrees/<name> -b <name> main' in the main checkout, then switch the session into it.")
    exit 2
}

#--- what in one git command commits, changes the checkout's files or switches its branch; $null if nothing
function Get-Forbidden([string]$sub, [string]$rest) {
    $words = @($rest.Trim() -split '\s+' | Where-Object { $_ -ne '' })
    switch -Regex ($sub) {
        '^(commit|reset|rebase|cherry-pick|revert|am|apply|restore|rm|mv|add)$' { return "git $sub" }
        '^stash$' {
            # looking at the stash only reads; everything else (also a bare "git stash") puts away or brings back files
            if ($words.Count -gt 0 -and $words[0] -in 'list', 'show') { return $null }
            return "git stash $($rest.Trim())".Trim()
        }
        '^(switch|checkout)$' {
            if ($words.Count -eq 1 -and $words[0] -eq 'main') { return $null }
            return "git $sub $($rest.Trim())"
        }
        '^(merge|pull)$' {
            if ($words -contains '--ff-only') { return $null }
            return "git $sub without --ff-only"
        }
    }
    return $null
}

$hook = [Console]::In.ReadToEnd() | ConvertFrom-Json
$cwd = if ($hook.cwd) { $hook.cwd } else { (Get-Location).Path }
$toolInput = $hook.tool_input

switch ($hook.tool_name) {
    { $_ -in 'Edit', 'Write', 'NotebookEdit', 'MultiEdit' } {
        $path = if ($toolInput.file_path) { $toolInput.file_path } else { $toolInput.notebook_path }
        if (-not $path) { exit 0 }
        if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $cwd $path }
        if (Test-InMainCheckout (Split-Path -Parent ([IO.Path]::GetFullPath($path)))) { Deny "$($hook.tool_name) $path" (Get-Checkout (Split-Path -Parent ([IO.Path]::GetFullPath($path)))).Main }
        exit 0
    }
    { $_ -in 'Bash', 'PowerShell' } {
        $command = [string]$toolInput.command
        # each git command of a chain: its -C folder (or the session's), its subcommand, the rest
        $global = '(?:\s+(?:-C\s+(?<dir>"[^"]+"|''[^'']+''|\S+)|-c\s+\S+|--?[\w-]+(?:=\S+)?))*'
        $pattern = '(?<![\w/.-])git' + $global + '\s+(?<sub>[a-z][\w-]*)(?<rest>[^;&|\r\n]*)'
        foreach ($m in [regex]::Matches($command, $pattern)) {
            $dir = $cwd
            if ($m.Groups['dir'].Success) {
                $d = $m.Groups['dir'].Value.Trim('"', "'")
                $dir = if ([IO.Path]::IsPathRooted($d)) { $d } else { Join-Path $cwd $d }
            }
            $bad = Get-Forbidden $m.Groups['sub'].Value $m.Groups['rest'].Value
            if ($bad -and (Test-InMainCheckout $dir)) { Deny $bad (Get-Checkout $dir).Main }
        }
        exit 0
    }
}
exit 0
