# Handover: finishing nixpkgs PR #586143 (`pi-bolt: init at 1.7.4`)

Updated 2026-12-29. The push and the `gh` writes are yours — the agent is blocked from both by
design (see `.agents/skills/nixpkgs-contributing/`).

## State

| | |
| --- | --- |
| PR | **#586143**, open (not draft), title `pi-bolt: init at 1.7.3`, head on GitHub `25395fd92b05` |
| Local branch | **`pi-bolt-131`** @ **`253a8d1b0b28`** — `pi-bolt: init at 1.7.4` on master `ede7a10003f8`; **not pushed** |
| Difference vs pushed | 1.7.3 → 1.7.4: source, three runtime hashes and `npmDepsHash`; `RUNTIME_STAMP` unchanged (`50b837c76c76e482`, Bun 1.5.1) |
| Commits | `pi-bolt: init at 1.7.4` and `maintainers: add darrenmeehan`, both carrying the trailer |
| Local checks on `253a8d1` | ✅ `nixpkgs-vet` vs base `ede7a10` → `Validated successfully`, zero findings · ✅ `ci -A fmt.check` → 50 086 files, 0 changed · ✅ `nixpkgs-review rev HEAD --no-shell` → **1 package built: `pi-bolt`**, 0 failed · ✅ `nix-build -A pi-bolt.passthru.tests` |
| CI / ofBorg | green on the pushed `941f061`: all Lint, Eval and Build jobs pass; ofBorg built `pi-bolt` on x86_64-linux, skipped aarch64-linux (`meta.platforms`), darwin rows queued |
| PR body | `docs/pi-bolt-nixpkgs-pr-body.md` is current for 1.7.3; **needs re-applying** after this push |
| Reviewer | none — only fk29g's old `COMMENTED` review on the 1.2.1 draft; `reviewDecision` empty |
| Clone | `~/code/nix-config/nixpkgs-pr`, **full** clone (6.3 GB; `--unshallow` took ~40 min). A shallow clone breaks `nixpkgs-review rev` and plain `git rebase` |

## What to run

```bash
cd ~/code/nix-config/nixpkgs-pr
```

**1. Read the final diff** (AI-policy: a responsible person in the loop; the push is the sign-off).

```bash
git log --oneline origin/master..HEAD
git diff origin/master..HEAD -- pkgs/by-name/pi/pi-bolt maintainers/maintainer-list.nix
```

**2. Push.** The fork is at `25395fd92b05`, so the lease holds; expect `253a8d1b0b28` on the PR.

```bash
git push --force-with-lease fork pi-bolt-131:pi-bolt-nixpkgs
```

**3. Re-apply the body** and confirm the head. `-R NixOS/nixpkgs` is required: this clone has two
remotes, so bare `gh` commands fail with "No default remote repository has been set".

```bash
gh pr edit -R NixOS/nixpkgs 586143 --body-file ~/code/nix-config/docs/pi-bolt-nixpkgs-pr-body.md
gh pr view -R NixOS/nixpkgs 586143 --json headRefOid,isDraft,state,title
gh pr checks -R NixOS/nixpkgs 586143 --watch      # minutes, not a hang
```

**4.** When CI is green on the new head, `nixpkgs-review pr 586143 --no-shell` (optional: it already
built this tree locally) and ask for a review — the PR has `7.no default reviewers`, so nobody is
assigned until someone picks it up:

```bash
gh pr comment -R NixOS/nixpkgs 586143 --body 'Ready for review — CI and ofBorg are green, and the 1.7.4 bump builds with and without compiled-in extensions.'
```

## Traps in this clone

- The clone must stay full. If `nixpkgs-review rev HEAD` ever fails with `refusing to merge
  unrelated histories`, the clone has become shallow again — `git fetch --unshallow`.
- `gh` needs `-R NixOS/nixpkgs` on every write (two remotes, no default).
- Keep the PR at two commits — amend, never add fixups.
- Vet's base must be a commit the branch descends from; otherwise it reports every upstream commit
  since the branch point as introduced by this PR.
