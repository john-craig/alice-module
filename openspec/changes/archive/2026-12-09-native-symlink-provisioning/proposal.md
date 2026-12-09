## Why

Alice's deployment model fights the tools it provisions for. Files are
copied byte-by-byte out of the Nix store into the target, so alice must
maintain a lock file (`.alice/workspace.lock`), a dedicated ignore file
(`.alice/.gitignore`), git `core.excludesFile` configuration, adoption
tracking, and fingerprint comparison just to make cleanup safe and git
status clean. If native-mode assets were deployed as symlinks into the
Nix store instead, the deployed set would be self-describing (a symlink
whose target resolves under the store root is alice's), cleanup could be
derived by scanning instead of bookkeeping, and users could decide for
themselves what to commit. At the same time, the per-target GC root
(`<target>/.alice/gcroot`) scatters roots across every provisioned
directory; a single global profile keeps all of alice's roots in one
place and out of the targets entirely.

## What Changes

- **BREAKING** Native-mode file assets (`workspace.file`, harness
  rules/skills, concatenated rule files, generated harness MCP config
  files) are deployed as symlinks into the Nix store instead of copied
  files. `.local/bin/` package links and `source`-based entries are
  already symlinks and are unchanged.
- **BREAKING** Non-native mode (`workspace.native = false`) keeps
  copy-based deployment (the store cannot be assumed present) but loses
  state-based cleanup: with the lock gone, alice cannot safely identify
  non-native real files it wrote, so orphans in non-native targets must
  be removed manually.
- **BREAKING** The per-target GC root `<target>/.alice/gcroot` is
  replaced by one global alice-owned Nix profile holding the roots of
  every deployed workspace, keyed deterministically per target +
  workspace.
- **BREAKING** The lock file `.alice/workspace.lock`, the ignore file
  `.alice/.gitignore`, root-`.gitignore` legacy migration, and git
  `core.excludesFile` configuration are all removed. Alice no longer
  touches git configuration or ignore state in any way.
- Cleanup becomes scan-based: alice identifies its own prior assets as
  symlinks resolving into the Nix store, and removes those absent from
  the desired set (with the same preserve-on-modification safety, now
  detected by link-target comparison).
- The `workspace.file` `dontIgnore` option becomes a no-op and is
  deprecated.
- `workspace.cleanup.record` is removed (nothing is recorded);
  `workspace.cleanup.enable` and the `--clean`/`--no-clean` flags keep
  their meaning against scan-based cleanup.

## Capabilities

### New Capabilities
- `symlink-provisioning`: How native-mode assets are deployed as
  symlinks into the Nix store, and how alice recognizes its own deployed
  symlinks.

### Modified Capabilities
- `workspace-gc-roots`: The root moves from `<target>/.alice/gcroot` to
  one global alice-owned profile; per-target root lifecycle requirements
  are replaced by global-profile lifecycle requirements.
- `workspace-cleanup`: The lock file and its recording semantics are
  removed; orphan detection and safety rules are redefined around
  scanning for store-resolved symlinks; non-native targets are exempt
  from state-based cleanup.
- `workspace-ignore-file`: All requirements removed — the capability is
  deleted along with the ignore file, git configuration, and legacy
  migration it defined.

## Impact

- `modules/workspaces.nix`: provisioning script (file-write loop becomes
  symlink creation in native mode), GC-root registration, lock
  read/write, ignore-file rewrite, git configuration, migration logic —
  the largest share of the change.
- `packages/alice/default.nix`: `alice clean` output, lock-related
  messages, and usage/help text.
- `flake.nix`: existing checks asserting lock/gitignore/gcroot behavior
  must be rewritten for symlink deployment; new checks for scan-based
  cleanup and the global profile.
- `README.md` and `docs/`: provisioning model documentation.
- Users: targets provisioned by older alice versions keep stale
  `.alice/workspace.lock`, `.alice/.gitignore`, and `.alice/gcroot`
  files; a one-time cleanup removes alice-owned relics on the first run
  of the new version.
