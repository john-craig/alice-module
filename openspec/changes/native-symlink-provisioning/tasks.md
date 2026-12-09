## 1. Native symlink deployment

- [x] 1.1 In `modules/workspaces.nix`, emit `kind = "symlink"` for every
  file-declared entry when the effective `workspace.native` is true
  (module value or CLI override), keeping `kind = "file"` for non-native
  and existing source-symlink kinds; verify with a `mkWorkspaceConfig`
  eval that `fileWrites` reports symlink kinds for a native text
  `workspace.file` entry
- [x] 1.2 Update the provisioning script's write branch so symlink-kind
  entries link directly to their store `src` (`ln -sfn "$src"`) instead
  of reading `readlink "$src"`; verify by provisioning a native
  workspace and checking `readlink` output of a deployed text file
  points into `/nix/store/`
- [x] 1.3 Implement the replacement rule at desired paths: replace
  store-resolving symlinks unconditionally; preserve any other artifact
  with a named warning unless `--force` replaces it; verify with a
  manual run against a target holding a user file at a desired path
  (preserved + warning, then replaced under `--force`)
- [x] 1.4 Verify non-native mode still deploys text entries as copied
  regular files and rejects store sources, using the existing
  non-native flake checks as the harness

## 2. Global GC-root profile

- [x] 2.1 Replace `<target>/.alice/gcroot` registration in the
  provisioning script with the global profile from design D2
  (`$XDG_STATE_HOME/alice/gcroots/<key>/gcroot` via `nix-store
  --add-root`, plus the `target` sidecar file); verify a switch creates
  the entry and the target's `.alice/` contains no root
- [x] 2.2 Add profile maintenance: prune entries whose recorded target
  directory no longer exists, run on every registering run; verify by
  provisioning, deleting the target, running alice elsewhere, and
  confirming the profile entry is gone
- [x] 2.3 Preserve degradation semantics (skip outside the store,
  best-effort on failure, `--dry-run` reports only); verify via the
  existing out-of-store invocation path and a dry-run run

## 3. Lock and ignore-file removal

- [x] 3.1 Delete lock read/write, ignore-file rewrite, git
  `core.excludesFile` configuration, and root-gitignore migration from
  the provisioning script; verify a switch leaves the target with no
  `.alice/workspace.lock`, `.alice/.gitignore`, or git config changes
- [x] 3.2 Implement legacy relic removal (design D5): remove
  `.alice/workspace.lock`, `.alice/.gitignore`, `.alice/gcroot`, and
  `.alice/{workspace.lock,gitignore}.*` staging leftovers when present,
  reporting each; verify against a fixture target seeded with relics
  and confirm `.alice/workspace.nix` survives
- [x] 3.3 Make `workspace.cleanup.record` and `workspace.file`'s
  `dontIgnore` documented no-ops (deprecation warning for `record =
  false` at run time); verify an old workspace file setting them still
  evaluates and provisions
- [x] 3.4 Update `alice clean`, usage text, and run messages to drop
  lock/ignore vocabulary; verify `alice clean --help` and a clean run
  read correctly

## 4. Scan-based cleanup

- [x] 4.1 Implement the ownership scan (store dir via
  `nix-store --print-store-dir` with `/nix/store` fallback; exclusions
  for `.git/`, `.alice/`, top-level `result`/`result-*`); verify a
  target with a `result` symlink, a `.git` dir, and a user file is
  scanned to exactly alice's links
- [x] 4.2 Implement orphan removal (scanned minus desired, only
  alice-owned symlinks, never touched by `--force`) and bottom-up empty
  directory pruning that stops at the target root and `.alice/`;
  verify the orphan scenarios from the `workspace-cleanup` delta spec
  (removed skill, emptied MCP file, package link removal)
- [x] 4.3 Implement the non-native exemption with its warning; verify a
  non-native orphan is preserved and the run warns
- [x] 4.4 Verify `alice clean` and `--dry-run` behavior against the
  delta spec scenarios (removals without touching included assets;
  dry-run changes nothing)

## 5. Checks and documentation

- [x] 5.1 Rewrite flake checks that assert the old model (lock content,
  ignore-file lines, per-target gcroot, adoption/fingerprint cleanup)
  as checks for the new model; verify each renamed/replaced check fails
  when its new invariant is broken
- [x] 5.2 Add new checks: native symlink deployment + replacement rules,
  global profile registration and pruning, relic removal, scan-based
  cleanup safety (user artifacts never removed); verify
  `nix flake check --no-update-lock-file` passes with them
- [x] 5.3 Update `README.md` and `docs/` for the symlink model, global
  profile location, removal of lock/ignore machinery, `--force`
  semantics, and the commit-symlinks-at-your-discretion guidance;
  verify docs mention no removed artifacts
- [x] 5.4 Run `openspec validate native-symlink-provisioning --strict`
  and the full `nix flake check --no-update-lock-file`; fix any
  findings until both are green
