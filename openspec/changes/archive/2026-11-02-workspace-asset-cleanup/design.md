## Context

See `proposal.md` — Why. The write path is `buildProvisionDrv` in `modules/workspaces.nix` (lines ~812-919): it renders the evaluated config into `writeStatements` (`install -D --mode=0644`, `cp -r` for directory sources) and `linkStatements` (`ln -sf` into `.local/bin/`), then appends every non-`dontIgnore` path to the target `.gitignore`. `alice switch` (`packages/alice/default.nix`) builds that derivation and runs `workspace-<name> <target>`. Nothing records what was written; `.alice/host-binaries` is read-only input.

Constraints: the mechanism must live entirely in alice-module (public repo) and add no dependency on internal repos; the provisioning script currently requires only coreutils; targets are user-owned trees, often git repositories; the same engine is consumed by nixpkgs-alice via `mkWorkspaceConfig`/`.provision`.

## Goals / Non-Goals

**Goals:**

- Record the deployed workspace in one lock, remove lock entries the new configuration no longer declares, and never delete unrecorded content.
- Preserve user-modified and adopted assets by default; preview (`--dry-run`), per-run opt-out (`--no-clean`), persistent opt-out (`workspace.cleanup.enable = false`), image escape hatch (`workspace.cleanup.record = false`), and `--force`.
- Keep the script dependency-free (bash + coreutils), the lock deterministic across targets, and `workspace-<name> <dir>` compatibility.

**Non-Goals:**

- Reconciling files alice did not write.
- Content-level merging of MCP JSON: each harness config remains a whole-file alice-owned document.
- Garbage-collecting Nix store paths or packages.
- Journaling/transactional filesystems; single-writer per target is assumed.

## Decisions

### D1: One TSV lock per target, with a producing-workspace header

State lives at `<target>/.alice/workspace.lock`. It describes the deployed workspace, not a named configuration, so a single lock is rewritten on every switch. Format: a version header, a `workspace` line naming the producing configuration, then tab-separated records:

```
alice-workspace-lock	1
workspace	<name>
file	<bob/rules/x.md>	sha256:<hex>	-
dir	<.claude/skills/old>	-	-
symlink	<.local/bin/rg>	<store-path>	-
gitignore	<bob/rules/x.md>	-	-
```

The fourth column is the adoption flag (`A` = destination pre-existed alice's first write). Paths are target-relative; absolute paths, `..` segments, tabs, and newlines are rejected when writing and skipped with a warning when read. Records are emitted in `LC_ALL=C` sorted order so the lock is deterministic. `sha256sum` is available from the existing coreutils runtime input.

*Alternatives:* JSON lock (needs `jq`/Python, breaking coreutils-only); per-workspace manifests (rejected by the user — switching configurations must clean the previous set); baking the lock into the derivation (cannot know adoption or user modifications); a single manifest without the producing-workspace header (loses the diagnostic that a target was last deployed from a different configuration).

### D2: Adoption decided at first sighting; ownership never re-derived

Before the first write to a destination, the script checks `[ -e ] || [ -L ]`. An existing destination is recorded `adopted` (sticky across runs); a destination alice creates is not. Adopted orphans are never removed automatically — only with `--force`. This makes the first run a safe migration: today's overwrite behavior is unchanged, but alice will not later delete a file the user had before alice first touched it. A single lock means switching A→B cleans A's assets; the header's workspace name lets the summary report that the target was previously deployed from a different configuration.

*Alternatives:* treat every overwritten path as owned (risks deleting original user content); never adopt (a pre-existing file replaced by alice would be silently deleted later).

### D3: Reconcile in the provisioning script; CLI delegates

The script computes the desired set from the config baked into it, loads the lock into bash associative arrays, writes/refreshes included assets while recording entries, computes `orphans = old − new`, applies the safety checks, prunes recorded empty directories deepest-first, prunes lock-owned `.gitignore` lines, and rewrites the lock atomically (`mktemp` in `.alice/` → `mv`). Cleanup runs before the new lock is written; an interrupted run leaves the previous lock and the next run re-converges (missing paths are no-ops).

Script interface: `workspace-<name> [--dry-run] [--force] [--no-clean] [--clean] [--clean-only] <target>`. The first positional argument remains the target, preserving existing invocations and checks. `--clean-only` skips writes and only reconciles/deletes (used by `alice clean`). `--clean` re-enables cleanup when the module disabled it; `--no-clean` wins over `--clean`.

*Alternatives:* cleanup in `alice` (duplicates the desired-set computation owned by the engine); a separate clean derivation (doubles evaluation and can drift).

### D4: Safety checks before every deletion

For each orphan: skip if not in the lock; skip (warn) if adopted without `--force`; skip (warn) if the current fingerprint differs from the recorded one and `--force` is not set; otherwise remove files/links (never following symlinks) or `rmdir` recorded directories (only if empty). Missing paths are treated as already removed. Preserved-modification warnings do not fail the run.

### D5: Module options — `cleanup.enable` and `cleanup.record`

`workspace.cleanup.enable` (default `true`) bakes `CLEAN_DEFAULT` into the script and is overridden by `--clean`/`--no-clean`. `workspace.cleanup.record` (default `true`) controls whether the lock is written at all: when `false`, alice writes no lock, performs no state-based cleanup, and removes any existing lock (reported), so image builds can opt out of state entirely. Excluded from tracking: `.alice/workspace.nix`, `.alice/host-binaries`, the lock itself, and any path not in the lock.

*Alternatives:* CLI-only opt-out (no persistent declaration for images); `record = false` still cleaning against a stale lock (unpredictable).

### D6: Scope and shared files

Tracked as whole-file assets: `workspace.file`, directory-mode rules, skills (every file inside directory sources is enumerated at build time via `builtins.readDir` and recorded), concatenated `AGENTS.md`/`.hermes.md`, and each harness MCP config. `ln -sf` targets are recorded per link name. `.gitignore` is shared and user-owned: alice records only lines it actually appended and, when an orphan is removed, deletes that exact line only; it never deletes or rewrites the rest of the file. The lock's own `.alice/workspace.lock` line is appended when recording and is not a prunable asset. When the last server of a harness is removed the generated MCP file becomes an orphan and is deleted (wholly alice-generated); while at least one server remains it is rewritten as today. Still-included files are overwritten unconditionally; `--force` governs only orphan deletion.

*Alternatives:* parse/merge MCP JSON with pre-existing user servers (changes whole-file semantics; deferred); never prune `.gitignore` lines (leaves stale ignore entries).

### D7: Directory pruning limited to recorded directories

Every directory alice creates is recorded as a `dir` entry (`ensure_dir_chain` records only levels that did not exist). Cleanup removes a directory only if it is recorded and empty after orphan deletion, processing deepest-first; directories containing unmanaged entries are kept. `--clean-only` carries over lock dir entries that remain ancestors of desired paths and never claims new ones.

### D8: CLI wiring

`alice switch` gains `--dry-run`, `--force`, `--no-clean`, `--clean` and forwards them to the script. `alice clean` uses the same name/system detection and `nix build` path but invokes the script with `--clean-only` (plus `--dry-run`/`--force` and the usual `--file`/`--target`/`--name`/`--system`). Both are documented in the `usage` heredoc and the README option tables. No separate flake app.

### D9: Determinism keeps comparisons and images reproducible

The lock excludes timestamps, absolute target paths, and host data, and records only content hashes/link targets/relative paths. Two targets provisioned from the same config get byte-identical locks (same workspace header), preserving `diff -r` checks and deterministic images.

### D10: Hermetic checks

Engine-level checks run `writeText` workspace modules against one temp target inside `runCommand` (no daemon): orphan removal, modified/adopted preservation, `--force`, baseline migration, dry-run, `--no-clean`, `cleanup.enable = false`, `cleanup.record = false`, unmanaged-file preservation, symlink/directory pruning, `.gitignore` pruning, lock self-ignore, and switching a target from configuration A to B. `alice clean` is checked by building the CLI with a mocked `nix` (as `alice-init-from-flake-creates-file` does) that answers `nix eval` (name/system/native) and `nix build` (a prepared script path), then asserts `--clean-only` and flag forwarding.

## Risks / Trade-offs

- [Deleting user data] → lock-only candidates, adopted flag, fingerprint verification, `--dry-run`, opt-outs; first run never deletes.
- [Paths with tabs/newlines] → rejected at write and skipped on read; tab-delimited fields allow spaces.
- [Interrupted run] → lock written last and atomically; missing paths are no-ops on the next run.
- [Switching configurations deletes previous assets] → intended, first-class behavior; the header reports the previous workspace, and `--dry-run`/`--no-clean` preview or defer it.
- [Packaged images gain a lock] → `workspace.cleanup.record = false` writes none.
- [Existing checks compare trees] → deterministic lock; update checks that enumerate exact file sets.

## Migration Plan

First switch with no lock: provision as today, record a baseline (marking pre-existing destinations adopted), print that cleanup begins next run, and append the lock line to `.gitignore`. No configuration change is required. Rollback: revert the engine/CLI change; deleting `.alice/workspace.lock` restores additive behavior for a target. `alice switch --no-clean` is the per-run escape hatch.

## Open Questions

None — resolved with the governor: `alice clean` is a subcommand only; `.gitignore` line pruning stays; included files keep unconditional overwrite; `workspace.cleanup.record = false` is the image escape hatch.
