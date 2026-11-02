## Context

The engine currently appends one line per provisioned asset to the target's root `.gitignore` (`claim_gitignore` / `prune_gitignore` in `modules/workspaces.nix`), records those lines as `gitignore` entries in `.alice/workspace.lock`, and appends a `.alice/workspace.lock` self-ignore line. See proposal.md — Why for the motivation.

A hard git constraint shapes this design, verified empirically on git 2.55: a `.gitignore` inside a subdirectory only applies to paths at or below that directory, and patterns cannot reference parent directories (`../` does not match). Alice's assets live throughout the target (`.bob/`, `.claude/`, root `AGENTS.md`, `.local/bin/`), so a bare `.alice/.gitignore` cannot ignore them. The only whole-tree ignore sources git honors are the root `.gitignore`, `.git/info/exclude`, and `core.excludesFile`. Verified: a repository with `core.excludesFile = .alice/.gitignore` (relative) resolves the path against the working-tree top level, and its patterns behave exactly like root-`.gitignore` patterns — `git check-ignore` reports matches from the root and from nested directories alike.

## Goals / Non-Goals

**Goals:**
- The root `.gitignore` becomes entirely user-owned: alice never creates, appends to, or deletes it (migration pruning excepted).
- Every alice-created asset — files, `.local/bin` symlinks, the lock, the ignore file itself — is ignored in git repositories, with `git status` staying clean.
- Existing deployments migrate automatically, idempotently, and without touching user lines.
- The ignore file is deterministic and consistent with the lock.
- Non-repository targets keep working without failure.

**Non-Goals:**
- No change to `dontIgnore` semantics, the lock format, CLI flags, or the set of provisioned asset locations.
- No management of the user's global git configuration or global excludes file.
- No un-setting of `core.excludesFile` by `alice clean` or any uninstall path (a stale config entry pointing at a maintained file is harmless).
- No support for targets that are subdirectories of a repository beyond picking the correct config value.

## Decisions

**1. Mechanism: `core.excludesFile` pointing at `.alice/.gitignore`.**
Alternatives considered: `.git/info/exclude` (works tree-wide with no config change, but it is a file the user may already use for their own local excludes — shared-file bookkeeping again, just invisible; and it is per-clone only); per-directory `.gitignore` files in each harness directory (strictly more files touched than one root file); a single alice-owned line in the root `.gitignore` (contradicts the goal). `core.excludesFile` gives alice a file it wholly owns, one idempotent `git config` call to activate, and — uniquely — the option for users to share the rules by committing the file.

**2. Relative config value when the target is the working-tree top level; absolute otherwise.**
A relative value survives repository relocation and reads naturally in `.git/config`. When `git -C <target> rev-parse --show-toplevel` differs from the target (target is a subdirectory of a larger repository), a relative value would resolve against the outer top level and silently fail to cover the target's assets, so that case uses the absolute path of the target's ignore file — correctness over relocation-resilience in the rare case. An always-absolute value was rejected because it breaks on every repository move in the common case.

**3. The ignore file is fully rewritten, not claimed and pruned.**
The line set is computed per run: desired ignore paths (file assets without `dontIgnore`, plus `.local/bin` link paths) unioned with lock-recorded lines whose asset still exists on disk (this keeps lines for preserved modified/adopted orphans and for orphans kept by `--no-clean` / `workspace.cleanup.enable = false`), plus the self lines (`.alice/workspace.lock` when recording is enabled; `.alice/.gitignore` always). Lines are sorted, deduplicated, and the file is atomically replaced with `mktemp` + `mv`. This eliminates all line-level bookkeeping for the new file and makes its content derivable; hand edits are overwritten by design and documented as such.

**4. The ignore file is not a lock entry.**
Like the lock itself, it is derived state: unconditionally recomputed, never an orphan or adoption candidate. The lock's `gitignore` entries continue to be recorded — they remain the durable record of owned lines, are required to drive migration, and let `--clean-only` reconstruct the set. Recording the file as a `file` asset with a fingerprint was rejected because it would add adoption/fingerprint semantics to a file alice unconditionally rewrites.

**5. Migration is lock-driven and exact-line.**
On any run with an existing lock, alice removes from the root `.gitignore` exactly the lines the lock records plus the statically known `.alice/workspace.lock` self-ignore line, using the same `grep -vxF` exact-line semantics as today's prune, leaving the file and every other line untouched — including when the file becomes empty (alice cannot distinguish a root `.gitignore` it created from one it adopted, and an empty `.gitignore` is harmless). Exact-line matching makes migration idempotent and safe against user lines that happen to resemble alice's.

**6. `git` joins the derivation's `runtimeInputs`.**
The engine previously needed only coreutils and gnugrep. The git version is therefore the one pinned by the flake's nixpkgs, which makes the verified relative-`core.excludesFile` resolution a property of the build, not of the host. Flake checks that exercise git run inside sandboxes with `GIT_CONFIG_GLOBAL=/dev/null` and `GIT_CONFIG_NOSYSTEM=1` so no `HOME` or system config is consulted; `safe.directory` is not an issue because the check itself creates the repository as the same user that reads it.

**7. Package symlinks join the ignore set.**
`.local/bin/<name>` symlinks are alice-created assets that currently surface as untracked. Adding their paths as lines (they contain slashes, so they anchor at the top level) closes the gap and fulfills "ignore all created assets". This is the one behavior extension beyond moving the lines, and it is called out in the proposal.

## Risks / Trade-offs

- [Setting `core.excludesFile` per repository overrides the user's global excludes file for that repository] → Alice warns and prints the previous value whenever it replaces something different; users can restore global patterns in the root `.gitignore`, which alice never touches. Documented in README.
- [Relative `core.excludesFile` resolution could differ on other git versions] → The engine ships pinned nixpkgs git via `runtimeInputs`; the `ignore-file-provisions` check asserts subdirectory resolution so a nixpkgs bump that changed the behavior fails loudly.
- [Hand edits to `.alice/.gitignore` are lost] → By design; the README states the file is alice-owned and points users who want persistent custom ignores at the root `.gitignore`, or at committing the file (`git add -f`) when they want the rules shared.
- [Teammates cloning a migrated repository lose alice's ignore lines until they provision] → Only machines that provision hold alice's assets anyway; one `alice switch` per clone restores both file and config. Users who want the rules present without provisioning can commit `.alice/.gitignore`.
- [Sandboxed flake checks need a functioning git repository] → `git init` and local `git config` work offline in build sandboxes; checks set `GIT_CONFIG_GLOBAL` / `GIT_CONFIG_NOSYSTEM` to avoid `HOME` dependence.

## Migration Plan

Ship as a single release. Existing targets migrate on their next `alice switch` or `alice clean` (lock-driven, exact-line, idempotent); fresh targets never touch the root `.gitignore`. Rollback to the previous engine is safe: it re-appends its lines to the root `.gitignore` from the lock records, while the leftover `.alice/.gitignore` and `core.excludesFile` entry remain inert-but-correct — both mechanisms ignore the same assets without conflicting.
