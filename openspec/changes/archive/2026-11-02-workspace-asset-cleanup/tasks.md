## 1. Options and lock state (engine)

- [x] 1.1 Add `workspace.cleanup.enable` and `workspace.cleanup.record` options (bool, default `true`) to `workspaceOptions`; verify with `nix eval` that both default to `true` and existing checks still pass.
- [x] 1.2 In `buildProvisionDrv`, emit the single lock format (`alice-workspace-lock` version line, `workspace <name>` header, sorted tab-separated `file`/`dir`/`symlink`/`gitignore` records), adoption detection before first writes, path validation (reject absolute/`..`/tab/newline), and atomic replacement via `mktemp` + `mv`. Verify by provisioning `sample-workspace` twice and inspecting `.alice/workspace.lock`; the two locks must be identical.
- [x] 1.3 Append `.alice/workspace.lock` to the target `.gitignore` when recording is enabled, and suppress the lock entirely when `workspace.cleanup.record = false`. Verify both cases on temp targets.

## 2. Reconciliation and safety (engine)

- [x] 2.1 Enumerate every desired asset in Nix: single files, files and symlinks inside directory sources (`builtins.readDir`), and package links; emit them into the script. Verify the lock lists nested skill files and each `.local/bin` link.
- [x] 2.2 Compute the desired set and orphan set (`lock − new`), delete non-adopted unmodified orphans, treat missing paths as already clean, and report when the lock names a different workspace. Verify by provisioning configuration A (assets X and Y) then configuration B (only X) into one target: Y is removed, X remains, the lock names B.
- [x] 2.3 Preserve orphaned files whose current fingerprint differs from the lock, warn and continue; `--force` removes them. Preserve adopted orphans unless `--force`. Verify manually (edit an orphan, re-run; then re-run with `--force`).
- [x] 2.4 Prune recorded directories that are empty after orphan deletion, deepest first; keep directories containing unmanaged entries. Verify with a directory-source skill whose last file is orphaned, and with a sibling user file present.
- [x] 2.5 Record `.gitignore` lines alice appends and, when their asset is removed, delete only those exact lines; never delete `.gitignore` or rewrite other lines. Verify with a hand-written `.gitignore` line plus one provisioned path.
- [x] 2.6 Parse `--dry-run`, `--force`, `--no-clean`, `--clean`, and `--clean-only` before the single positional target; honor baked `CLEAN_DEFAULT`/`RECORD_DEFAULT`; `--dry-run` must report writes, links, deletions, prunes, and `.gitignore` changes while changing nothing, including the lock. Verify each flag on a temp target.
- [x] 2.7 Implement `--clean-only` (no writes; reconcile against the desired set and rewrite the lock from existing assets) and carry over lock directory entries that remain ancestors of desired paths. Verify included assets keep their content and mtime.

## 3. CLI (`packages/alice/default.nix`)

- [x] 3.1 Extend `cmd_switch` with `--dry-run`, `--force`, `--no-clean`, and `--clean`, forward them to `workspace-<name>`, and add them to the switch usage text. Verify `alice switch --help` lists them.
- [x] 3.2 Add the `clean` subcommand: resolve file/target/name/system, build the workspace derivation, and run `workspace-<name> --clean-only` (plus `--dry-run`/`--force`); add a `clean` usage block. Verify `alice clean --help` and `alice clean --dry-run`.
- [x] 3.3 Confirm `alice --help` documents both `switch` cleanup flags and `clean`; verify the output text.

## 4. Hermetic flake checks

- [x] 4.1 Add a cleanup-orphans check: two `writeText` modules (A with rule/skill/MCP/file, B reduced) provisioned into one temp target via `runCommand`; assert the removed asset is gone, the retained asset is present, and the lock names B. Run the check.
- [x] 4.2 Add preservation checks: a modified orphan is kept with a warning, `--force` removes it, and an adopted pre-existing destination is kept unless `--force`.
- [x] 4.3 Add a migration check: a target pre-populated with a user file and no lock provisions without deleting anything, records a baseline with the user file marked adopted, and a second reduced run removes only baseline-created orphans.
- [x] 4.4 Add dry-run, `--no-clean`, `cleanup.enable = false`, and `cleanup.record = false` checks: orphans survive and no lock/writes change under `--dry-run`; `--no-clean` and the enable opt-out leave orphans but update the lock; the record opt-out writes no lock and removes an existing one.
- [x] 4.5 Add scope checks: an unmanaged `.bob/rules/hand-written.md` is never removed; a removed package's `.local/bin` symlink is removed while a user symlink remains; an emptied recorded directory is pruned while one with user content is kept.
- [x] 4.6 Add a `.gitignore` check: alice's recorded line is pruned when its asset is removed, the user's line and the file survive, and no other line changes.
- [x] 4.7 Add a lock self-ignore check: `.alice/workspace.lock` exists and `.gitignore` contains the exact line `.alice/workspace.lock`.
- [x] 4.8 Add an `alice clean` CLI check using `callPackage ./packages/alice { pkgs = pkgs // { nix = mockNix; }; }`, where the mock answers `nix eval` (name/system/native) and `nix build` with a prepared provisioning script; assert `--clean-only` is passed and `--dry-run`/`--force` are forwarded.
- [x] 4.9 Run the full `nix flake check` and update existing tree assertions that enumerate exact file sets for the new `.alice/workspace.lock`.

## 5. Documentation and validation

- [x] 5.1 Update `README.md`: `alice switch` option table (`--dry-run`, `--force`, `--no-clean`, `--clean`), a "Cleaning up removed assets" section (single lock, switching configurations, adopted files, modified files, dry-run, opt-outs, `record`, `alice clean`), the migration note, and the shared-`.gitignore` behavior.
- [x] 5.2 Update `docs/` with the cleanup checks and their intent; verify docs match the implemented flags and lock path.
- [x] 5.3 Run `nix build .#alice` and `alice --help`, `nix flake check`, and `openspec validate workspace-asset-cleanup --strict`; fix any reported issues.
