# Rules for agents working in this repository

The user decided these. They are not suggestions; breaking them has cost real time and trust before.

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
