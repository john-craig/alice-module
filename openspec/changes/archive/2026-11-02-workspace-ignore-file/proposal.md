## Why

Alice currently appends one line per provisioned asset to the target's root `.gitignore`. That file is shared and user-owned: alice's writes create review noise in a file users consider theirs, lines go stale when a lock is removed by hand, and alice must maintain exact-line bookkeeping inside a file it does not own. A dedicated, fully alice-owned ignore file keeps the root `.gitignore` untouched while still ignoring every asset alice creates.

## What Changes

- Alice stops writing to the target root `.gitignore` entirely — never creates it, never appends to it, never deletes it.
- New dedicated ignore file at `<target>/.alice/.gitignore`, fully owned and deterministically rewritten by alice on every provisioning or clean run: one sorted, unique line per alice-created asset still present in the target (the same target-relative patterns alice appends today), plus `.alice/workspace.lock` when lock recording is enabled, plus the file's own path. Hand edits are overwritten; users who want the rules shared can still `git add -f` the file.
- Repository activation: a `.gitignore` inside `.alice/` only affects paths under `.alice/`, so git must be pointed at the file. When the target is a git repository, provisioning sets the repository's `core.excludesFile` to the ignore file — the relative value `.alice/.gitignore` when the target is the working-tree top level (verified on git 2.55 to resolve against the top level and apply tree-wide, including from subdirectories), an absolute path otherwise — warning when it replaces a different existing value. Non-repository targets keep the maintained file but skip the configuration with an informational note.
- **Behavior extension**: symlinks alice creates under `.local/bin/` are now ignored too. They are alice-created assets that currently surface as untracked; after this change every alice-created asset is ignored and `git status` stays clean.
- Migration: the first run against a legacy deployment (existing lock) removes exactly the ignore lines the lock records — plus the `.alice/workspace.lock` line alice previously appended — from the root `.gitignore`, leaving every other line and the file itself untouched, then maintains ignores exclusively in the dedicated file. Fresh targets never have their root `.gitignore` touched. Migration is idempotent.
- `dontIgnore` semantics are unchanged (a file can still opt out of the ignore set); only the destination of the lines changes.
- Dry-run reports the ignore-file rewrite and the repository-config change as `would …` and performs neither.
- No CLI flag changes: `alice switch` and `alice clean` keep their interfaces; only output messages change.

## Capabilities

### New Capabilities

- `workspace-ignore-file`: the dedicated alice-owned ignore file at `.alice/.gitignore` — content and determinism, full alice ownership, repository activation via `core.excludesFile`, package-symlink coverage, non-repository handling, and migration from legacy root-`.gitignore` lines.

### Modified Capabilities

- `workspace-cleanup`: the lock requirement's self-ignore and owned-line wording moves from the root `.gitignore` to the dedicated ignore file; the dry-run requirement's reported changes include the ignore-file rewrite and the repository-config change; the asset-class scope requirement no longer needs to shield the root `.gitignore` from deletion because alice never writes it, and its selective line-pruning scenario becomes the legacy-migration guarantee.
- `multi-harness-options`: the `dontIgnore`-related requirement texts and scenarios ("rules participate in the workspace .gitignore", "any fragment opts out of gitignore") name the dedicated ignore file instead of the target `.gitignore`.

## Impact

- `modules/workspaces.nix`: `buildProvisionDrv` — ignore-line set computation (file assets, package symlinks, self lines), atomic rewrite of `.alice/.gitignore`, `git` added to `runtimeInputs`, `core.excludesFile` configuration with its guards, legacy root-`.gitignore` line migration; `dontIgnore` option documentation reworded.
- `flake.nix`: new checks (provisioning into a real git repository including `git check-ignore` from the root and a subdirectory, legacy migration, non-repository target, symlink coverage, dry-run, determinism); existing cleanup checks that assert root-`.gitignore` behavior are updated to the new location.
- `packages/alice/default.nix`: usage and summary text mentioning `.gitignore` (no flag or interface changes).
- `README.md` / `docs/`: the shared-`.gitignore` documentation is replaced by the dedicated-file mechanism, repository activation, migration notes, and the hand-edit warning.
- Consumers inherit the behavior through the engine. One user-visible change beyond the location: `.local/bin` symlinks become ignored. No lock-format change; existing locks migrate automatically on the next run.
