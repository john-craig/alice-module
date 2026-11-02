## MODIFIED Requirements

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

### Requirement: Dry-run preview
`alice switch --dry-run` and `alice clean --dry-run` SHALL report every planned file write, symlink, deletion, directory prune, ignore-file rewrite, and repository ignore-configuration change, and SHALL make no filesystem or repository-configuration changes, including the lock.

#### Scenario: dry-run makes no changes
- **WHEN** provisioning runs with `--dry-run`
- **THEN** no asset, directory, ignore file, repository ignore configuration, or lock SHALL be created, overwritten, or deleted

#### Scenario: dry-run reports planned deletions
- **WHEN** an orphan exists and provisioning runs with `--dry-run`
- **THEN** the output SHALL name the orphan as a planned deletion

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
