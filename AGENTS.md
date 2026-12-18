# Rules for agents working in this repository

The user decided these. They are not suggestions; breaking them has cost real time and trust before.

## First: a worktree of your own

The very first thing a session does, before it edits a file, runs a test that writes, or touches git: it makes a worktree of
its own on a branch of its own, made from the current `main`, and moves into it. Everything after that happens there.

- With Claude Code: `EnterWorktree`. By hand, in the main checkout: `git worktree add .claude/worktrees/<name> -b <name> main`,
  then work only in `.claude/worktrees/<name>`. Check there with `git branch --show-current`.
- The main checkout (the folder the repository was cloned into) always stays on `main` and is never worked in. Never edit a
  file there, never switch its branch, never make a branch in it (`git switch -c` / `git checkout -b`), never commit in it.
  On 2026-12-18 a session made its branch right in the main checkout; a merge meant for `main` landed on that branch, and the
  next session edited files there without noticing which branch it was on.
- The only things done in the main checkout: `git worktree add`, reading (`status`, `log`, `diff`), and, on the user's word,
  `git merge --ff-only <branch>` (below), `git pull --ff-only`, tagging and building a release.
- A session that finds its own edits in the main checkout moves them into its worktree at once and tells the user.
- `.claude/settings.json` enforces this: a hook (`tools/guard-main-checkout.ps1`) refuses edits of files in the main checkout and
  git commands there that commit, change its files or switch its branch. It does not see files changed by other shell commands
  (`sed -i`, `>`, `Set-Content`); this rule holds for those all the same.

## Branches: main is the only line

- `main` is the main branch. There is no other integration or collecting branch, and none is to be made.
- Each session works on a branch of its own, made from the current `main` (`git log -1 main` first), in a worktree of its own.
- Never commit to `main` directly and never merge into it with a merge commit.
- Back to `main` only by rebase, and only when the user says so: rebase the branch onto the current `main`, run the whole
  suite on the branch (`tools/test-all.ps1`: every Lua and Pester test on all cores, all green), then `git merge --ff-only <branch>` on
  `main`. If that cannot fast-forward, stop and tell the user; do not make a merge commit.
- Ask about bringing work back to `main` only after the suite is green on the branch.

## Versions, builds, installs: only from main

- Version numbers exist only on `main`, as annotated git tags `lotse-v<x.x.x.x>` (PerfProbe has its own). A branch never bumps a
  version and never builds a zip for installing.
- A release: the work is on `main` (above), the user says so, `git tag -a lotse-v<n>` on that commit, then
  `tools/build-lotse.ps1` there: it takes the number from the tag and checks the mod with the game's own scripts.
- Install only that build, only on the user's word, and tell the user to restart Farming Simulator 25 (the game keeps the mods it
  read at its start). Never offer to install from a branch.

## Working

- Tests first (any level). Behaviour is written as Gherkin scenarios in `drive-lab/features/*.feature` (English), each bound to
  its tests; the user reviews those, not the unit tests.
- Commit locally after each finished step, one topic each. Push only when the user says so.
- Code and authoritative docs in English; talk with the user in German.
