# Pester 3.4 tests for tools/guard-main-checkout.ps1, the hook that keeps every session out of the main checkout
# (AGENTS.md, "First: a worktree of your own"). A repository of its own in TEMP: main checkout on main, one worktree.
#   powershell -ExecutionPolicy Bypass -Command "Invoke-Pester .\tests\guard-main-checkout.Tests.ps1"
$root = Split-Path -Parent $PSScriptRoot
$guard = Join-Path $root 'tools\guard-main-checkout.ps1'

$repo = Join-Path ([IO.Path]::GetTempPath()) ("guard-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$work = Join-Path $repo '.claude\worktrees\work'
$outside = Join-Path ([IO.Path]::GetTempPath()) ("guard-outside-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))

function Invoke-Git([string]$dir, [string[]]$arguments) {
    $ErrorActionPreference = 'Continue'
    & git -C $dir @arguments 2>&1 | Out-Null
}

New-Item -ItemType Directory -Force $repo, $outside | Out-Null
Invoke-Git $repo @('init', '-q', '-b', 'main')
Invoke-Git $repo @('config', 'user.email', 'guard@example.invalid')
Invoke-Git $repo @('config', 'user.name', 'guard')
Set-Content -Path (Join-Path $repo 'a.txt') -Value 'a'
Invoke-Git $repo @('add', 'a.txt')
Invoke-Git $repo @('commit', '-q', '-m', 'first')
Invoke-Git $repo @('worktree', 'add', '-q', '.claude/worktrees/work', '-b', 'work')
Set-Content -Path (Join-Path $outside 'x.txt') -Value 'x'

#--- the hook's answer to a tool call: its exit code (2 refuses) and what it says
function Invoke-Guard([string]$tool, [hashtable]$toolInput, [string]$cwd) {
    $ErrorActionPreference = 'Continue'
    $json = @{ tool_name = $tool; tool_input = $toolInput; cwd = $cwd; hook_event_name = 'PreToolUse' } | ConvertTo-Json -Compress
    $out = $json | & powershell -NoProfile -ExecutionPolicy Bypass -File $guard 2>&1 | Out-String
    return @{ ExitCode = $LASTEXITCODE; Output = $out }
}
function Test-Edit([string]$path, [string]$cwd = $repo) { Invoke-Guard 'Edit' @{ file_path = $path } $cwd }
function Test-Shell([string]$command, [string]$cwd = $repo, [string]$tool = 'Bash') { Invoke-Guard $tool @{ command = $command } $cwd }

Describe 'guard-main-checkout.ps1: files' {
    It 'refuses to edit a file of the main checkout' {
        $r = Test-Edit (Join-Path $repo 'a.txt')
        $r.ExitCode | Should Be 2
        $r.Output | Should Match 'worktree'
    }
    It 'refuses to write a new file in a new folder of the main checkout' {
        (Invoke-Guard 'Write' @{ file_path = (Join-Path $repo 'new\deeper\b.txt'); content = 'b' } $repo).ExitCode | Should Be 2
    }
    It 'refuses a notebook of the main checkout' {
        (Invoke-Guard 'NotebookEdit' @{ notebook_path = (Join-Path $repo 'n.ipynb') } $repo).ExitCode | Should Be 2
    }
    It 'refuses a path relative to a session that sits in the main checkout' {
        (Test-Edit 'a.txt' $repo).ExitCode | Should Be 2
    }
    It 'refuses a file of the main checkout from a session in a worktree too' {
        (Test-Edit (Join-Path $repo 'a.txt') $work).ExitCode | Should Be 2
    }
    It 'lets a file of a worktree be edited' {
        (Test-Edit (Join-Path $work 'a.txt') $work).ExitCode | Should Be 0
    }
    It 'lets a file outside any repository be edited, also from the main checkout' {
        (Test-Edit (Join-Path $outside 'x.txt') $repo).ExitCode | Should Be 0
    }
}

Describe 'guard-main-checkout.ps1: git in the main checkout' {
    It 'refuses to commit there' {
        $r = Test-Shell 'git commit -am "x"'
        $r.ExitCode | Should Be 2
        $r.Output | Should Match 'git worktree add'
    }
    It 'refuses to make a branch there and switch to it' {
        (Test-Shell 'git switch -c spec-separation').ExitCode | Should Be 2
        (Test-Shell 'git checkout -b spec-separation').ExitCode | Should Be 2
    }
    It 'refuses to switch it to another branch' {
        (Test-Shell 'git checkout work').ExitCode | Should Be 2
        (Test-Shell 'git switch work').ExitCode | Should Be 2
    }
    It 'refuses what changes its files or its branch: reset, stash, restore, add, rebase, cherry-pick' {
        foreach ($c in @('git reset --hard HEAD~1', 'git stash', 'git restore a.txt', 'git add a.txt', 'git rebase work',
                         'git cherry-pick work', 'git checkout -- a.txt', 'git revert HEAD', 'git rm a.txt', 'git mv a.txt b.txt')) {
            (Test-Shell $c).ExitCode | Should Be 2
        }
    }
    It 'lets the stash be looked at, but not changed' {
        foreach ($c in @('git stash list', "git stash list --format='%H %gs'", 'git stash show', 'git stash show -p stash@{0}')) {
            "$c -> $((Test-Shell $c).ExitCode)" | Should Be "$c -> 0"
        }
        foreach ($c in @('git stash', 'git stash push -m x', 'git stash -u', 'git stash pop', 'git stash apply stash@{0}',
                         'git stash drop', 'git stash clear', 'git stash save x')) {
            "$c -> $((Test-Shell $c).ExitCode)" | Should Be "$c -> 2"
        }
    }
    It 'refuses a merge that is not a fast-forward, and a pull that may merge' {
        (Test-Shell 'git merge work').ExitCode | Should Be 2
        (Test-Shell 'git pull').ExitCode | Should Be 2
    }
    It 'finds the git command in a chain of commands' {
        (Test-Shell 'git status && git commit -m x').ExitCode | Should Be 2
        (Test-Shell "git log -1; git switch -c x").ExitCode | Should Be 2
    }
    It 'finds it behind options of git itself' {
        (Test-Shell 'git -c core.autocrlf=false --no-pager commit -m x').ExitCode | Should Be 2
    }
    It 'refuses it from the PowerShell tool as well' {
        (Test-Shell 'git commit -m x' $repo 'PowerShell').ExitCode | Should Be 2
    }
    It 'refuses git -C on the main checkout from a session in a worktree' {
        (Test-Shell "git -C `"$repo`" commit -m x" $work).ExitCode | Should Be 2
    }
    It 'lets work back onto main only as a fast-forward, and main be updated from the remote the same way' {
        (Test-Shell 'git merge --ff-only work').ExitCode | Should Be 0
        (Test-Shell 'git pull --ff-only').ExitCode | Should Be 0
    }
    It 'lets the checkout go back to main' {
        (Test-Shell 'git switch main').ExitCode | Should Be 0
        (Test-Shell 'git checkout main').ExitCode | Should Be 0
    }
    It 'lets a worktree be made there, and what only reads' {
        foreach ($c in @('git worktree add .claude/worktrees/next -b next main', 'git status', 'git log --oneline -5',
                         'git diff', 'git fetch', 'git tag -a lotse-v1 -m x', 'git branch -d old', 'ls', 'luajit tools/run-unit.lua')) {
            (Test-Shell $c).ExitCode | Should Be 0
        }
    }
}

Describe 'guard-main-checkout.ps1: git in a worktree' {
    It 'lets a session commit, switch and stash there' {
        foreach ($c in @('git commit -am x', 'git switch -c other', 'git stash push -m x', 'git rebase main')) {
            (Test-Shell $c $work).ExitCode | Should Be 0
        }
    }
}

Describe 'guard-main-checkout.ps1: outside any repository' {
    It 'lets anything through' {
        (Test-Shell 'git commit -m x' $outside).ExitCode | Should Be 0
    }
}

Invoke-Git $repo @('worktree', 'remove', '--force', '.claude/worktrees/work')
Remove-Item -Recurse -Force $repo, $outside -ErrorAction SilentlyContinue
