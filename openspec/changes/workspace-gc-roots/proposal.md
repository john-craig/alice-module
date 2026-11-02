## Why

`alice switch` and `alice clean` build the workspace provisioning derivation
with `nix build --no-link --print-out-paths`, so nothing anchors the
workspace's store dependencies once the build finishes.  Everything alice
deploys that references the Nix store — `.local/bin` package links, MCP
server commands like `/nix/store/.../bin/tool` in generated configs, and
`source`-based file content — is immediately eligible for garbage
collection.  A later `nix collect-garbage` (or any NixOS rebuild that
triggers GC) silently breaks deployed workspaces: symlinks dangle and MCP
servers fail to start, with no hint that alice was the cause.

## What Changes

- The provisioning engine registers an indirect garbage-collector root at
  `<target>/.alice/gcroot` pointing at the provisioning script's own store
  output.  That output's transitive closure covers every store dependency
  alice deploys: the `runtimeInputs` on the script's PATH, `.local/bin`
  link targets, MCP command paths interpolated into generated configs
  (when written with normal string interpolation), and `source` file
  content.
- Registration runs early in every run that modifies the target
  (provisioning and `--clean-only`), before any asset is written.  Each run
  re-points the root at the current output, so dependencies a
  configuration change dropped become collectible again.
- The root is self-cleaning: it lives inside the target, and when the user
  deletes the target directory the collector ignores the now-dangling
  registration — no central state, no pruning command.
- `--dry-run` reports the would-be registration and changes nothing.
- Registration is best-effort and never fails provisioning: when
  `nix-store` cannot be found (e.g. sandboxed check environments) the run
  prints a note; when registration fails (no daemon, restricted store)
  it prints a warning naming the failure.
- The root is derived state rewritten on every run — like
  `.alice/.gitignore` — not a lock entry, and it is listed in
  `.alice/.gitignore` whenever it exists.
- No new options and no CLI changes.

## Capabilities

### New Capabilities

- `workspace-gc-roots`: garbage-collector root registration for deployed
  workspaces — what is rooted, when registration runs, message and
  degradation behavior, self-cleaning semantics, and ignore-file
  integration.

### Modified Capabilities

- None.  The change is self-contained: it builds on the engine's
  self-lines mechanism introduced by `workspace-ignore-file` (already
  committed) by adding one more conditional self line, which that
  capability's requirements permit.

## Impact

- **Engine** (`modules/workspaces.nix`): new early-phase registration step
  in the provisioning script; one new conditional self line in the ignore
  file.
- **Checks** (`flake.nix`): a mock `nix-store` helper plus new checks
  (`gcroot-registers`, `gcroot-graceful-skip`, `gcroot-dry-run`,
  `gcroot-repoint`).
- **Docs**: README gains a garbage-collection-safety subsection, a
  `.alice/gcroot` layout entry, and a switch-internals mention;
  `docs/TESTING.md` gains the new check rows.
- **Users**: deployed workspaces survive garbage collection; a new
  ignored symlink `<target>/.alice/gcroot` appears on the next switch.
- **Caveat documented, not fixed**: store paths whose Nix string context
  was dropped (e.g. via `builtins.toString` on a path) are invisible to
  the closure and remain unrooted; users must reference MCP binaries with
  normal interpolation.
