## MODIFIED Requirements

### Requirement: Orphan detection from configuration

Provisioning SHALL compute the desired asset set from the newly
evaluated configuration, and SHALL discover the deployed set by scanning
the target for alice-owned symlinks (symlinks whose targets resolve
under the Nix store root — see the `symlink-provisioning` capability).
Every deployed asset absent from the desired set SHALL be treated as an
orphan.  Assets present in both sets SHALL be re-pointed
unconditionally, subject to the replacement rules of the
`symlink-provisioning` capability.  No lock file or other recorded
state SHALL be read or written.

#### Scenario: removed skill is an orphan

- **WHEN** a previous run provisioned `.bob/skills/old.md` and the new
  configuration no longer declares that skill
- **THEN** `.bob/skills/old.md` is an orphan

#### Scenario: partially reduced MCP registration keeps the file

- **WHEN** a previous run provisioned two Bob MCP servers into
  `.bob/mcp.json` and the new configuration declares one
- **THEN** `.bob/mcp.json` SHALL be re-pointed and SHALL NOT be treated
  as an orphan

#### Scenario: emptied MCP registration is an orphan

- **WHEN** the new configuration declares no servers for a harness whose
  MCP file was provisioned previously
- **THEN** that harness's MCP configuration file SHALL be an orphan

### Requirement: Switching configurations cleans the previous set

Because the deployed set is discovered by scanning the target rather
than recorded, provisioning a different workspace configuration into
the same target SHALL treat deployed assets that the new configuration
does not declare as orphans and SHALL clean them under the normal safety
rules.  The summary SHALL report the number of assets removed from the
previous deployment.

#### Scenario: switching from workspace A to B

- **WHEN** a target is provisioned first with configuration A and then
  with configuration B, and B does not declare an asset A created
- **THEN** that asset SHALL be removed

#### Scenario: switching reports the previous configuration

- **WHEN** a switch removes one or more assets discovered from a
  previous deployment
- **THEN** the run SHALL report that assets from the previous deployment
  were removed

### Requirement: Only alice-created assets are removed

Cleanup SHALL remove only alice-owned symlinks — symlinks whose targets
resolve under the Nix store root — that are absent from the desired set.
Regular files, directories, and symlinks pointing elsewhere SHALL never
be deleted or modified by cleanup, regardless of their location and
regardless of `--force`.  The concept of adopted destinations is
retired: alice never replaces or removes an artifact it does not
recognize as its own.

#### Scenario: unmanaged file is preserved

- **WHEN** `.bob/rules/hand-written.md` exists and is not a
  store-resolving symlink
- **THEN** cleanup SHALL leave it untouched

#### Scenario: adopted destination is preserved

- **WHEN** a user replaces a previously provisioned symlink with a
  regular file and that path later becomes an orphan
- **THEN** cleanup SHALL preserve the file, because it is no longer
  alice-owned, and no `--force` is required to keep it

### Requirement: User modifications are preserved

Before removing an orphan, alice SHALL verify the artifact is still a
symlink whose target resolves under the Nix store root — the scan only
ever collects such symlinks, so this holds by construction.  An orphan
path whose artifact the user replaced (a file, directory, or foreign
symlink) is not alice-owned, cannot be attributed to alice without
recorded state, and SHALL be preserved silently.  `--force` SHALL NOT
cause removal of non-alice-owned artifacts; its only effect on cleanup
is the replacement of non-owned artifacts at desired paths during
provisioning (see the `symlink-provisioning` capability).

#### Scenario: modified orphan preserved with warning

- **WHEN** an orphan path holds a regular file the user wrote over
  alice's symlink
- **THEN** the file SHALL be preserved and provisioning SHALL exit
  successfully

#### Scenario: force removes a modified orphan

- **WHEN** `--force` is given and an orphan path holds a user artifact
- **THEN** the artifact SHALL still be preserved, because cleanup never
  removes artifacts alice does not own

### Requirement: Dry-run preview

`alice switch --dry-run` and `alice clean --dry-run` SHALL report every
planned symlink write, re-point, deletion, and directory prune, and
SHALL make no filesystem changes.

#### Scenario: dry-run makes no changes

- **WHEN** provisioning runs with `--dry-run`
- **THEN** no asset or directory SHALL be created, overwritten, or
  deleted

#### Scenario: dry-run reports planned deletions

- **WHEN** an orphan exists and provisioning runs with `--dry-run`
- **THEN** the output SHALL name the orphan as a planned deletion

### Requirement: Cleanup and recording opt-outs

`workspace.cleanup.enable = false` SHALL skip orphan deletion while
still provisioning included assets; `--no-clean` SHALL do the same per
run, and `--clean` SHALL override a module-level opt-out.  Explicit
command-line flags SHALL override the module defaults.  There is no
recording opt-out because nothing is recorded.

#### Scenario: no-clean leaves orphans but updates state

- **WHEN** a switch with an orphan runs with `--no-clean`
- **THEN** the orphan SHALL remain and the desired assets SHALL be
  provisioned

#### Scenario: module enable opt-out disables cleanup

- **WHEN** a workspace sets `workspace.cleanup.enable = false` and is
  provisioned
- **THEN** orphans SHALL remain and desired assets SHALL be provisioned

#### Scenario: record opt-out writes no lock

- **WHEN** a workspace sets `workspace.cleanup.record = false` and is
  provisioned
- **THEN** the setting SHALL be ignored with a deprecation warning and
  the run SHALL proceed identically to the default behavior

### Requirement: Empty directory pruning

After removing orphaned symlinks, alice SHALL remove directories that
are empty as a result of its own removals, working bottom-up.  A
directory containing any remaining entry SHALL be left in place, and
alice SHALL never remove the target directory itself or `.alice/`.

#### Scenario: emptied skill directory is removed

- **WHEN** the last file under `.claude/skills/old-skill/` is removed as
  an orphan and the directory is empty
- **THEN** the empty directory SHALL be removed

#### Scenario: directory with unmanaged content is kept

- **WHEN** the emptied directory still contains a file alice did not
  remove
- **THEN** the directory SHALL be kept

### Requirement: Asset-class scope and shared-file handling

Cleanup SHALL cover every file-declared asset: `workspace.file` entries,
directory-mode rules, skills from file and directory sources,
concatenated rules files (`AGENTS.md`, `.hermes.md`), each harness's
generated MCP configuration file, and symlinks under `.local/bin/`.
Alice SHALL NOT create, modify, or delete any ignore file or git
configuration in the target.

#### Scenario: removed file entry is deleted

- **WHEN** a `workspace.file` entry is no longer declared
- **THEN** the provisioned symlink SHALL be removed as an orphan

#### Scenario: removed package symlink is deleted

- **WHEN** `workspace.packages` no longer includes a package
- **THEN** the symlinks it contributed under `.local/bin/` SHALL be
  removed

#### Scenario: gitignore lines are pruned selectively

- **WHEN** a legacy deployment's root `.gitignore` contains lines alice
  previously appended or migrated and provisioning runs
- **THEN** alice SHALL NOT touch the root `.gitignore`; relic ignore
  files are handled only by the legacy-state removal requirement below

### Requirement: alice clean subcommand

`alice clean` SHALL evaluate the workspace configuration and remove
orphans under the same safety rules without provisioning included
assets.  It SHALL accept `--file`, `--target`, `--name`, `--system`,
`--dry-run`, and `--force` (`--force` accepted for interface
compatibility; it does not alter cleanup safety).  `alice --help` and
`alice clean --help` SHALL document the subcommand and its flags.

#### Scenario: clean removes orphans without rewriting included assets

- **WHEN** `alice clean` runs against a target with an orphan and an
  unchanged included asset
- **THEN** the orphan SHALL be removed and the included asset's target
  and mtime SHALL be unchanged

#### Scenario: clean previews with dry-run

- **WHEN** `alice clean --dry-run` runs
- **THEN** the planned removals SHALL be reported and nothing SHALL
  change

## ADDED Requirements

### Requirement: Non-native targets are exempt from state-based cleanup

When provisioning a target whose assets are deployed as copies
(`workspace.native = false`), alice SHALL NOT attempt scan-based
cleanup, because copied files are not recognizable as alice-owned.  A
configuration change that orphans previously copied assets SHALL leave
them in place with a warning telling the user to remove them manually.

#### Scenario: non-native orphan is preserved with a warning

- **WHEN** a non-native target provisioned with asset A is provisioned
  again without A
- **THEN** asset A remains in the target
- **AND** the run warns that non-native orphans are not cleaned
  automatically

### Requirement: Legacy state removal

On the first run against a target provisioned by an older alice
version, alice SHALL remove the state relics it no longer maintains —
`.alice/workspace.lock`, `.alice/.gitignore`, `.alice/gcroot`, and the
`.alice/gitignore.XXXXXX` staging pattern — when present.  Removal
SHALL happen at most once per relic, SHALL be reported, and SHALL NOT
touch any other file under `.alice/` (including `workspace.nix`,
`extra-modules.nix`, and `host-binaries`).  A `--dry-run` run SHALL
report the removals without performing them.

#### Scenario: relics removed on first run

- **WHEN** a target contains `.alice/workspace.lock` and
  `.alice/.gitignore` from a previous alice version and provisioning
  runs
- **THEN** both relics are removed and the removals are reported

#### Scenario: user files under .alice are preserved

- **WHEN** a target contains `.alice/workspace.nix` and
  `.alice/notes.txt` and provisioning runs
- **THEN** both files remain untouched

## REMOVED Requirements

### Requirement: Single deployed-workspace lock
**Reason**: Deployed assets are now symlinks whose store-resolving
targets identify them as alice-owned, so deployed state is discovered by
scanning the target and no lock file is needed.
**Migration**: Delete `.alice/workspace.lock` — the new version removes
it automatically on the first run against a previously provisioned
target.

### Requirement: First-run migration baseline
**Reason**: With scan-based cleanup, the first run already sees the
deployed set; there is no baseline to record and no next-run grace
period.
**Migration**: None — cleanup begins immediately, and only
alice-owned symlinks are ever eligible for removal.
