# Alice Module — Test Cases

---

## TEST 1 — Nix flake check

### What it does
Validates all Nix code without Docker. Checks that `flake.nix` and
`modules/workspaces.nix` are syntactically and semantically correct.

> **Note:** Nix is already installed on this Mac (`which nix` confirms it).

### Command
```bash
nix flake check --no-warn-dirty -L
echo "Exit code: $?"
```

### Expected output
```
warning: app '...' lacks attribute 'meta'    ← harmless, ignore
warning: The check omitted these systems...  ← harmless, ignore
Exit code: 0
```

> Exit code `0` = PASS. Exit code `1` = FAIL.
> Lines starting with `warning:` are safe to ignore.
> Only lines starting with `error:` indicate a real failure.

---

## Cleanup reconciliation checks

The cleanup behavior (deployed-state lock + orphan removal on
`alice switch`) is exercised by a family of checks that run as part of
TEST 1. Each check provisions temporary directories by switching one target
between two test configurations — `cleanup-full` (files, rules, skills, MCP
config, a package link) and `cleanup-reduced` (a subset) — and asserts the
resulting tree and `.alice/workspace.lock`.

**Intent.** The safety model under test:

- assets the new configuration no longer declares are removed, together
  with their lines in alice's ignore file (`.alice/.gitignore`);
- files the user modified since provisioning, files that pre-existed
  before alice first wrote them (*adopted*, flagged `A` in the lock), and
  anything alice never recorded are never removed without `--force`;
- preserved orphans stay recorded in the lock so a later `--force` run
  (or `alice clean`) can still reconcile them — the lock describes the
  deployed tree, not just the desired one;
- the lock is deterministic and self-ignored.

Run one check in isolation (rebuild log on stdout):

```bash
nix build -L --no-link .#checks.x86_64-linux.cleanup-preserves-modified
```

| Check | Scenario | Passes when |
|---|---|---|
| `cleanup-removes-orphans` | switch `cleanup-full` → `cleanup-reduced` | dropped assets are gone, kept assets remain, lock names `cleanup-reduced` |
| `cleanup-preserves-modified` | modify a file, then switch to the reduced config | the modified orphan survives with a `preserved modified orphan` warning; a second switch with `--force` removes it |
| `cleanup-baseline-adoption` | pre-create a file alice will overwrite, then switch to an empty config | the file is flagged `A` in the baseline lock, preserved as an orphan, and removed by `--force` |
| `cleanup-dry-run` | switch with `--dry-run` | `would remove …` is printed; tree, lock, and ignore file are byte-identical afterwards |
| `cleanup-opt-outs` | `--no-clean`, `cleanup.enable = false`, `cleanup.record = false` | the first two keep orphans while updating the lock; the last writes no lock at all |
| `cleanup-unmanaged-and-gitignore` | add unmanaged files and a user `.gitignore` line, then switch | unmanaged content survives; the root `.gitignore` is byte-identical, removed assets drop their `.alice/.gitignore` lines |
| `cleanup-symlinks` | add a user link in `.local/bin/`, then switch | the orphaned package link is removed, the user link stays |
| `cleanup-lock-self-ignore` | provision once | `.alice/workspace.lock` exists, is versioned, and both it and `.alice/.gitignore` are listed in the ignore file |
| `cleanup-lock-determinism` | provision the same config twice and via both APIs (`mkWorkspaceConfig .provision` and `mkWorkspace`) | the three target trees, lock included, are byte-identical (`diff -r`) |
| `ignore-file-provisions` | provision into a real git repository | no root `.gitignore` is created, `core.excludesFile` points at `.alice/.gitignore`, and every line is honored by `git check-ignore` from the root and a subdirectory |
| `ignore-file-migration` | recreate a legacy deployment (alice lines in the root `.gitignore`), then switch | exactly the recorded lines leave the root file, user lines survive, the dedicated file and configuration take over, a second run is a no-op |
| `ignore-file-non-repo` | provision outside any git repository | the ignore file is maintained, an informational note replaces repository configuration |
| `ignore-file-symlinks` | provision with a package, then switch to a config without it | the `.local/bin/` link is ignored while deployed and its line disappears with the link |
| `ignore-file-determinism` | provision twice; `--dry-run` on fresh and legacy targets | ignore files are byte-identical; dry-run reports the rewrite and configuration without performing either |
| `alice-clean-cli` | `alice clean --dry-run --force` against a mocked `nix` | the provisioning script is invoked with `--clean-only --dry-run --force <target>` |

---

## GC-root checks

Every run that modifies a target registers an indirect GC root at
`<target>/.alice/gcroot` pointing at the provisioning script's own store
output, so a garbage collection run cannot delete the deployed workspace's
store dependencies (package links, `source` content, MCP command
executables — the script's closure covers them all).

The success path is exercised hermetically: `flake.nix` defines a mock
`nix-store` (`mockNixStore`, a `writeShellScriptBin`) that implements the
`--add-root <path> -r <out>` shape by creating or re-pointing the symlink
and records its argv to `$NIX_STORE_MOCK_LOG`.  The engine discovers it
through the ambient `PATH` that the provisioning scripts'
`writeShellApplication` wrappers preserve.  Inside the build sandbox no real
`nix-store` is reachable — neither on `PATH` nor through the fallback
locations the engine probes — which is what the skip check relies on.

| Check | Scenario | Passes when |
|---|---|---|
| `gcroot-registers` | provision with the mock on `PATH` | the run reports `registered .alice/gcroot`, the symlink points at the invoked script's own output, the mock saw the exact `--add-root`/`-r` arguments, the lock has no `gcroot` entry, and `.alice/.gitignore` carries the line |
| `gcroot-graceful-skip` | provision with no `nix-store` reachable | the run succeeds, prints the informational note, creates no root, and omits the ignore line |
| `gcroot-dry-run` | `--dry-run` with the mock on `PATH` | `would register .alice/gcroot` is printed, the mock is never invoked, and no `.alice/` appears |
| `gcroot-repoint` | switch `cleanup-full` → `cleanup-reduced` with the mock | the symlink target changes to the new script output, the mock sees one call per run, repeated runs keep it stable |

---

## Docker tests

Tests covering Docker image build and runtime (Tests 2–9) have moved to
[`alice-image/TESTING.md`](https://github.ibm.com/alice-workspaces/alice-image/blob/main/TESTING.md).

---

## Test summary

| # | Test | Docker | SSH | What it validates |
|---|---|---|---|---|
| 1 | Nix flake check | ❌ | ❌ | Nix code is valid |
