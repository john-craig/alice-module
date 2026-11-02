# Workspace Cleanup Specification

## Purpose

Defines how alice records the state of the deployed workspace in a single lock and removes assets that a later configuration no longer declares, while never touching assets alice did not create and preserving assets the user has since modified.

## Requirements

### Requirement: Single deployed-workspace lock
Provisioning SHALL record every asset it writes into a single lock file at `<target>/.alice/workspace.lock`. The lock SHALL begin with a version header and a `workspace` record naming the workspace configuration that produced it, followed by one entry per asset containing the target-relative path, the asset kind (file, directory, or symlink), a content fingerprint (SHA-256 for files, link target for symlinks), the adoption flag, and any ignore lines alice owns in its dedicated ignore file. The lock SHALL contain only target-relative paths and deterministic data — no absolute target path, timestamps, or host-specific values — SHALL be emitted in deterministic order, and SHALL be replaced atomically after a successful run. The lock SHALL be self-ignoring: alice SHALL list `.alice/workspace.lock` in its dedicated ignore file (see the `workspace-ignore-file` capability) like its other provisioned paths.

#### Scenario: lock records provisioned assets
- **WHEN** a workspace declaring rule files, skills, MCP servers, and packages is provisioned into a target
- **THEN** `.alice/workspace.lock` SHALL exist, name the producing workspace, and list each written file and each `.local/bin` symlink with its kind and fingerprint

#### Scenario: lock is location-independent and deterministic
- **WHEN** the same workspace configuration is provisioned into two different target directories
- **THEN** the two lock files SHALL be byte-identical

#### Scenario: lock self-ignores
- **WHEN** a workspace is provisioned with recording enabled
- **THEN** `.alice/.gitignore` SHALL contain the exact line `.alice/workspace.lock`

### Requirement: Orphan detection from configuration
When a lock exists, provisioning SHALL compute the desired asset set from the newly evaluated configuration and SHALL treat every lock entry whose relative path is absent from that set as an orphan. Assets present in both sets SHALL be rewritten as today, unconditionally.

#### Scenario: removed skill is an orphan
- **WHEN** a previous run provisioned `.bob/skills/old.md` and the new configuration no longer declares that skill
- **THEN** `.bob/skills/old.md` SHALL be an orphan

#### Scenario: partially reduced MCP registration keeps the file
- **WHEN** a previous run provisioned two Bob MCP servers into `.bob/mcp.json` and the new configuration declares one
- **THEN** `.bob/mcp.json` SHALL be rewritten and SHALL NOT be treated as an orphan

#### Scenario: emptied MCP registration is an orphan
- **WHEN** the new configuration declares no servers for a harness whose MCP file was provisioned previously
- **THEN** that harness's MCP configuration file SHALL be an orphan

### Requirement: Switching configurations cleans the previous set
Because the lock describes the deployed workspace rather than a named configuration, provisioning a different workspace configuration into the same target SHALL treat assets from the previous configuration that the new one does not declare as orphans and SHALL clean them under the normal safety rules. The summary SHALL report when the target was last deployed with a different workspace configuration.

#### Scenario: switching from workspace A to B
- **WHEN** a target is provisioned first with configuration A and then with configuration B, and B does not declare an asset A created
- **THEN** that asset SHALL be removed and the lock SHALL name B as the producing workspace

#### Scenario: switching reports the previous configuration
- **WHEN** the lock names a workspace different from the one being provisioned
- **THEN** the run SHALL report that the target was last deployed with a different workspace configuration

### Requirement: Only alice-created assets are removed
Cleanup SHALL remove only paths recorded in the lock. Files, directories, and symlinks not recorded in the lock SHALL never be deleted or modified, regardless of their location. A lock entry whose destination existed before alice first wrote it SHALL be recorded as adopted, and adopted entries SHALL NOT be removed without `--force`.

#### Scenario: unmanaged file is preserved
- **WHEN** `.bob/rules/hand-written.md` exists but is not recorded in the lock
- **THEN** cleanup SHALL leave it untouched

#### Scenario: adopted destination is preserved
- **WHEN** a file existed before the first switch overwrote it and the file later becomes an orphan
- **THEN** cleanup SHALL preserve the file and warn, unless `--force` is given

### Requirement: User modifications are preserved
Before removing an orphan, alice SHALL compare the current content fingerprint with the fingerprint recorded in the lock. On a mismatch alice SHALL preserve the asset, print a warning naming it, and continue. With `--force` alice SHALL remove the asset despite the mismatch.

#### Scenario: modified orphan preserved with warning
- **WHEN** an orphan's current content differs from its recorded fingerprint and `--force` is not given
- **THEN** the asset SHALL be preserved, a warning SHALL name it, and provisioning SHALL exit successfully

#### Scenario: force removes a modified orphan
- **WHEN** the same modified orphan is cleaned with `--force`
- **THEN** the asset SHALL be removed and the lock updated

### Requirement: Dry-run preview
`alice switch --dry-run` and `alice clean --dry-run` SHALL report every planned file write, symlink, deletion, directory prune, ignore-file rewrite, and repository ignore-configuration change, and SHALL make no filesystem or repository-configuration changes, including the lock.

#### Scenario: dry-run makes no changes
- **WHEN** provisioning runs with `--dry-run`
- **THEN** no asset, directory, ignore file, repository ignore configuration, or lock SHALL be created, overwritten, or deleted

#### Scenario: dry-run reports planned deletions
- **WHEN** an orphan exists and provisioning runs with `--dry-run`
- **THEN** the output SHALL name the orphan as a planned deletion

### Requirement: Cleanup and recording opt-outs
`workspace.cleanup.enable = false` SHALL skip orphan deletion while still provisioning included assets and updating the lock; `--no-clean` SHALL do the same per run, and `--clean` SHALL override a module-level opt-out. `workspace.cleanup.record = false` SHALL prevent the lock from being written at all, SHALL skip state-based cleanup, and SHALL remove any existing lock. Explicit command-line flags SHALL override the module defaults.

#### Scenario: no-clean leaves orphans but updates state
- **WHEN** a switch with an orphan runs with `--no-clean`
- **THEN** the orphan SHALL remain and the lock SHALL reflect the new configuration

#### Scenario: module enable opt-out disables cleanup
- **WHEN** a workspace sets `workspace.cleanup.enable = false` and is provisioned
- **THEN** orphans SHALL remain and the lock SHALL still be updated

#### Scenario: record opt-out writes no lock
- **WHEN** a workspace sets `workspace.cleanup.record = false` and is provisioned
- **THEN** no `.alice/workspace.lock` SHALL be written, no orphan SHALL be removed, and any existing lock SHALL be removed

### Requirement: Empty directory pruning
After removing orphaned files, alice SHALL remove directories it created that it emptied, only when they are empty and were recorded as created by alice. A directory containing any unmanaged entry SHALL be left in place.

#### Scenario: emptied skill directory is removed
- **WHEN** the last file under `.claude/skills/old-skill/` is removed as an orphan and the directory is empty
- **THEN** the empty directory SHALL be removed

#### Scenario: directory with unmanaged content is kept
- **WHEN** the emptied directory still contains a file not recorded in the lock
- **THEN** the directory SHALL be kept

### Requirement: Asset-class scope and shared-file handling
Cleanup SHALL cover every file-declared asset: `workspace.file` entries, directory-mode rules, skills from file and directory sources, concatenated rules files (`AGENTS.md`, `.hermes.md`), each harness's generated MCP configuration file, and symlinks under `.local/bin/`. Alice SHALL NOT write the target's root `.gitignore`; its ignore lines live in the dedicated ignore file of the `workspace-ignore-file` capability, which is rewritten — not line-pruned — as the asset set changes. The only interaction with the root `.gitignore` SHALL be the legacy migration defined by that capability, which removes exactly the lines alice recorded and leaves every other line and the file itself untouched.

#### Scenario: removed file entry is deleted
- **WHEN** a `workspace.file` entry is no longer declared
- **THEN** the provisioned file SHALL be removed as an orphan

#### Scenario: removed package symlink is deleted
- **WHEN** `workspace.packages` no longer includes a package
- **THEN** the symlinks it contributed under `.local/bin/` SHALL be removed

#### Scenario: gitignore lines are pruned selectively
- **WHEN** a legacy deployment's lock records lines in the root `.gitignore` and provisioning runs
- **THEN** those exact lines plus the recorded `.alice/workspace.lock` line SHALL be removed from the root `.gitignore`, user-authored lines SHALL remain, and the root `.gitignore` SHALL NOT be deleted

### Requirement: alice clean subcommand
`alice clean` SHALL evaluate the workspace configuration and remove orphans under the same safety rules without provisioning included assets. It SHALL accept `--file`, `--target`, `--name`, `--system`, `--dry-run`, and `--force`. `alice --help` and `alice clean --help` SHALL document the subcommand and its flags.

#### Scenario: clean removes orphans without rewriting included assets
- **WHEN** `alice clean` runs against a target with an orphan and an unchanged included asset
- **THEN** the orphan SHALL be removed and the included asset's content and mtime SHALL be unchanged

#### Scenario: clean previews with dry-run
- **WHEN** `alice clean --dry-run` runs
- **THEN** the planned removals SHALL be reported and nothing SHALL change

### Requirement: First-run migration baseline
When no lock exists, alice SHALL provision as before, SHALL perform no cleanup, SHALL write a baseline lock, SHALL mark destinations that already existed as adopted, and SHALL report that cleanup begins on the next run.

#### Scenario: first switch deletes nothing
- **WHEN** provisioning runs against a target with pre-existing files and no lock
- **THEN** no file SHALL be deleted and a baseline lock SHALL be created

#### Scenario: second switch cleans baseline-created orphans
- **WHEN** the configuration is reduced and provisioning runs after a baseline was recorded
- **THEN** assets the baseline recorded as alice-created and no longer declared SHALL be removed
