## Why

`alice switch` and the `workspace-<name>` provisioning derivations it runs are purely additive. When a later configuration drops a skill, rule, MCP server, file, or package, the previously written file or symlink stays in the target and keeps affecting the workspace, so the deployed tree silently drifts from the declared intent. Nothing records what alice actually wrote — `.alice/host-binaries` is a user-supplied host expectation list, not ownership state.

## What Changes

- Provisioning records the state of the **deployed workspace** in a single lock file at `.alice/workspace.lock`: one entry per provisioned asset (relative path, kind, SHA-256 of file content or symlink target, `adopted` flag, and any `.gitignore` lines alice owns), plus a header naming the workspace configuration that produced the lock, for diagnostics. The lock belongs to the target directory, not to any one named workspace.
- On each `alice switch` with an existing lock, alice diffs the lock against the desired asset set computed from the newly evaluated configuration and removes assets that are no longer included, prunes directories it emptied, prunes the `.gitignore` lines it owns, and atomically rewrites the lock. Switching a target from workspace configuration A to B therefore cleans up A's no-longer-included files — this is first-class behavior.
- Safety model: cleanup touches only lock paths; an asset alice created (never adopted) is deleted automatically; a file the user has since modified (content/target mismatch) is preserved with a warning unless `--force`; `--dry-run` prints every planned write, link, deletion, prune, and `.gitignore` change without changing anything; `--no-clean` (and the persistent module option `workspace.cleanup.enable = false`) disables deletion. Still-included files keep today's unconditional overwrite; `--force` governs only orphan deletion.
- Module options: `workspace.cleanup.enable` (bool, default `true`, the cleanup opt-out) and `workspace.cleanup.record` (bool, default `true`; `false` means alice writes no lock and performs no state-based cleanup — the packaged-image escape hatch).
- The lock is self-ignoring: alice appends `.alice/workspace.lock` to the target `.gitignore` like its other provisioned paths (same `dontIgnore` conventions). The lock line is not itself a prunable provisioned asset.
- New `alice clean` subcommand removes orphans against the current configuration without provisioning included assets (`--dry-run`, `--force`, plus the usual `--file`/`--target`/`--name`/`--system`). It is a subcommand only — no separate flake app.
- Scope covers every file-declared asset (`workspace.file`, directory-mode rules, skills from files and directories, concatenated `AGENTS.md`/`.hermes.md`, each harness's generated MCP config) and `.local/bin` symlinks. The target `.gitignore` is shared and user-owned: alice prunes only the exact lines it recorded, never deletes the file, and all other lines are untouched.
- Migration: the first switch with no lock performs no cleanup; it records a baseline, marks destinations that already existed as `adopted` (never auto-deleted), and reports that cleanup begins on the next switch.
- Engine and CLI: `workspace-<name>` gains the state/cleanup logic and `--dry-run` / `--force` / `--no-clean` / `--clean` / `--clean-only` handling; `alice switch` passes flags through and `alice --help` documents them per the repo's usage conventions. README and docs are updated.
- Hermetic Nix flake checks exercise the mechanism: orphan removal, preservation of user-modified and adopted assets, `--force`, first-run baseline, `--dry-run`, both opt-outs, unmanaged-file preservation, symlink/directory pruning, `.gitignore` pruning, lock self-ignore, switching a target between workspace configurations, and `alice clean`.

## Capabilities

### New Capabilities

- `workspace-cleanup`: single deployed-workspace lock, orphan detection diffed from the new configuration, the safety model (modified/adopted preservation, dry-run, opt-outs), the covered and explicitly excluded asset classes, `alice switch` / `alice clean` UX, and first-run migration.

### Modified Capabilities

- `workspace-config-object`: the `wsCfg.provision pkgs` derivation contract gains deployed-state recording at `.alice/workspace.lock` and removal of assets no longer declared by the configuration.

## Impact

- `modules/workspaces.nix`: `buildProvisionDrv` — `workspace.cleanup` options, lock read/diff/write, orphan deletion, directory pruning, `.gitignore` ownership, flag parsing; uses only coreutils.
- `packages/alice/default.nix`: `cmd_switch` flag passthrough (`--dry-run`, `--force`, `--no-clean`, `--clean`), new `cmd_clean`, usage/help text.
- `flake.nix`: new cleanup checks; existing tree-comparison checks may observe the new `.alice/workspace.lock`.
- `README.md` / `docs/`: provisioning, idempotency, and cleanup documentation.
- Consumers such as nixpkgs-alice inherit the behavior through the engine; the mechanism lives entirely in alice-module and adds no dependency on any internal repository. Packaged workspace images can pass `workspace.cleanup.record = false`.
- No breaking CLI or flake-output changes: a switch with no prior lock behaves as today plus baseline recording.
