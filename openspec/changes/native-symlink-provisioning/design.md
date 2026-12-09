## Context

Today the provisioning script (`modules/workspaces.nix`, embedded via
`buildProvisionDrv`) deploys text-based assets by copying them out of
the store (`install -D --mode=0644`), registers one indirect GC root at
`<target>/.alice/gcroot` via `nix-store --add-root`, and maintains
`.alice/workspace.lock` + `.alice/.gitignore` + git `core.excludesFile`
to drive state-based cleanup and git hygiene. `source`-based entries
and `.local/bin/` package links are already symlinks. File content
already transits the store for every entry (`toStorePath`), so the copy
step is the only thing standing between the current model and a pure
symlink model. See proposal.md for motivation.

## Goals / Non-Goals

**Goals:**

- One uniform deployment representation in native mode: symlinks into
  the Nix store.
- Delete the lock, ignore-file, and git-configuration machinery and all
  state bookkeeping that exists to support it.
- One global, self-describing GC-root profile outside any target.

**Non-Goals:**

- Changing non-native deployment (copies stay; the store is not assumed
  present there).
- Changing how the desired asset set is computed (Nix evaluation is
  untouched).
- Any new user-facing subcommand for root or relic management; pruning
  and relic removal ride existing runs.

## Decisions

### D1 — Symlink kind is decided at Nix evaluation time

`fileWrites` already emits `{ target, src, kind }` per entry and the
script already branches on `kind` (`ln -sfn` vs `install -D`). The
engine knows `workspace.native` (module value or CLI override) when it
builds the entry list, so native mode simply emits `kind = "symlink"`
for every file entry and the script needs no new flag. For a
store-source entry the link target is `src` itself; the existing
`ln -sfn "$(readlink "$src")"` form only fits entries whose `src` is
itself a link, so the write branch becomes `ln -sfn "$src"` for
file-declared assets.

*Alternative considered:* pass a `NATIVE=0/1` flag into the script and
branch at write time. Rejected — the entry list is already the
evaluation-time product of the native setting; a second channel
duplicates state and can drift.

### D2 — Global GC-root profile is a directory of self-describing roots

Location: `${XDG_STATE_HOME:-$HOME/.local/state}/alice/gcroots/<key>/`
where `<key>` is `<sha256(realpath(target) + wsName) truncated>-
<sanitized wsName>`. Each directory contains:

- `gcroot` — the indirect root, created with the same
  `nix-store --add-root <dir>/gcroot -r <out>` call used today.
- `target` — a one-line file holding the target directory's resolved
  path.

Re-running against the same target re-points `gcroot` (idempotent by
key). Profile maintenance on every run that registers roots iterates
the profile, reads each `target` file, and removes entries whose target
directory no longer exists, plus entries recorded for a target that a
different workspace now owns (a target is owned by exactly one workspace
at a time, so the previous workspace's entry is superseded). The key is
deterministic, so moving a target and re-running simply creates the new
entry and prunes the old one.

*Alternative considered:* `nix profile --profile ~/.local/state/alice/profile
install <out>`. Rejected — profile entries built from bare store paths
get unstable auto-generated names, generations accumulate, matching
entries for re-pointing and pruning is fragile, and it hard-depends on
the `nix-command` experimental interface. `nix-store --add-root` is
already a proven code path in this script.

*Alternative considered:* one root per workspace as flat symlink names.
Rejected — a bare name cannot encode which target it belongs to, so
stale-entry pruning would need a sidecar anyway; making the sidecar a
directory keeps each entry atomic.

### D3 — Scan-based cleanup with an ownership rule, not a lock

Cleanup walks the target and collects alice-owned symlinks (target text
resolves under the store dir — resolved at runtime via
`nix-store --print-store-dir`, falling back to `/nix/store`), excluding
`.git/`, `.alice/`, and top-level `result` / `result-*` links. Orphans
are the scanned set minus the desired set; only those are removed.
Directory pruning works bottom-up over directories emptied by alice's
own removals, never removing the target root or `.alice/`. Adoption,
fingerprint comparison, and `--force`-overrides-safety all disappear
because ownership is decided per-artifact at scan time; `--force`
remains only to replace foreign artifacts at *desired* paths during
provisioning.

The `result*`/`.git`/`.alice` exclusions exist because a user's own
`nix build` output link is a store-resolving symlink alice must never
claim. Deleting any symlink is recoverable (store data is never
touched), so the residual risk — a user's hand-made store symlink
elsewhere in the tree being removed as an orphan — is accepted and
documented.

### D4 — Generated harness config files follow the same rule

MCP config files (`mcp.json`, `opencode.json`, `.mcp.json`, …) and
concatenated rules files become symlinks in native mode like everything
else. A user who needs to hand-edit a generated file deletes the
symlink and writes a real file; the replacement rules then treat it as a
foreign artifact and preserve it (with `--force` required to take the
path back). Credentials belong in environment variables or launch
wrappers, not in generated files — the patent-mcp-server module already
routes API keys that way.

### D5 — Relics removed opportunistically, not behind a migration flag

Every run removes `.alice/workspace.lock`, `.alice/.gitignore`,
`.alice/gcroot`, and staging leftovers matching
`.alice/workspace.lock.*` / `.alice/gitignore.*` when present, reporting
each removal. This is naturally idempotent ("at most once per relic"
falls out of "whenever present"), needs no version marker, and leaves
`.alice/workspace.nix`, `extra-modules.nix`, and `host-binaries`
untouched.

### D6 — Obsolete options degrade loudly, not fatally

`workspace.cleanup.record` and `workspace.file.<name>.dontIgnore` keep
their option definitions (so old workspace files still evaluate) but
become no-ops whose descriptions say so; `record = false` additionally
warns at run time. `--force` stays in the `alice clean` interface for
compatibility.

## Risks / Trade-offs

- [Git versions symlinks by target text] → committing a provisioned
  tree commits `/nix/store/...` paths that are meaningless on other
  machines. Mitigation: document that users who don't want to commit
  alice's output should add the paths to their own `.gitignore`; alice
  deliberately no longer decides this for them.
- [Tools that rewrite generated config files in place now write into a
  read-only store path through the symlink] → the edit fails loudly
  instead of silently diverging. Mitigation: D4's delete-and-replace
  escape hatch; env-var credential routing.
- [Scan may claim a user's hand-made store symlink outside the excluded
  names] → it is removed as an orphan. Mitigation: bounded and
  recoverable (recreate the link); exclusions cover the common
  conventions; the safety property that matters — alice never deletes
  non-symlink content — holds absolutely.
- [Non-native targets get no cleanup] → orphans accumulate. Mitigation:
  explicit warning on every affected run; non-native is the minority
  mode (containers/images).
- [Global profile under `$HOME` breaks multi-user or root-owned
  targets] → registration is best-effort and degrades exactly as today
  (note + continue); the store closure itself is unaffected.

## Migration Plan

1. Ship as a single version cutover; no compatibility window.
2. First run against an old target: relics removed (D5); previously
   copied files are *not* store-resolving symlinks, so the replacement
   rules preserve them with a warning. Users switching an old target
   run `alice switch --force` once (or delete the old copied assets) to
   take the paths over as symlinks.
3. Rollback: an older alice against a symlinked target simply sees no
   lock (treats it as a first run, records a baseline, rewrites assets
   as copies) — no breakage.
