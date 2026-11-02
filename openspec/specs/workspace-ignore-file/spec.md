# workspace-ignore-file Specification

## Purpose
Defines the dedicated, alice-owned ignore file at `.alice/.gitignore` that lists every asset alice creates so the target's root `.gitignore` stays entirely user-owned, and how git is pointed at it.

## Requirements

### Requirement: Dedicated alice-owned ignore file
Alice SHALL maintain a single dedicated ignore file at `<target>/.alice/.gitignore` and SHALL NOT create, modify, or delete the target's root `.gitignore` (except for the legacy migration defined below). The file SHALL contain exactly one line per alice-created asset still present in the target that does not opt out via `dontIgnore`: provisioned file assets, symlinks alice creates under `.local/bin/`, the lock file `.alice/workspace.lock` when lock recording is enabled, and the ignore file's own path. Lines SHALL be target-relative paths with root-`.gitignore` pattern semantics, emitted sorted and deduplicated, and the file SHALL be replaced atomically. Alice SHALL fully own the file: every provisioning or clean run SHALL rewrite it from the current asset set, overwriting hand edits, and a removed asset's line SHALL disappear on the next run.

#### Scenario: provisioning writes the ignore file
- **WHEN** a workspace declaring rule files, skills, MCP servers, and packages is provisioned into a target
- **THEN** `.alice/.gitignore` SHALL exist with one line per provisioned file asset, one line per `.local/bin` symlink, and a line for `.alice/.gitignore` itself

#### Scenario: the root .gitignore is never touched
- **WHEN** a workspace is provisioned into a target with no root `.gitignore`, and another workspace into a target whose root `.gitignore` holds user-authored lines
- **THEN** the first target's root `.gitignore` SHALL remain absent and the second target's root `.gitignore` SHALL be byte-identical to before

#### Scenario: ignore file is deterministic
- **WHEN** the same workspace configuration is provisioned into two different target directories
- **THEN** the two `.alice/.gitignore` files SHALL be byte-identical

#### Scenario: removed asset's line disappears
- **WHEN** an asset is no longer declared and the next run removes it
- **THEN** its line SHALL no longer appear in `.alice/.gitignore`

#### Scenario: package symlinks are ignored
- **WHEN** a workspace declares `workspace.packages` and is provisioned into a git repository
- **THEN** `git check-ignore` SHALL report each `.local/bin/<name>` symlink alice created as ignored

#### Scenario: dontIgnore still opts out
- **WHEN** a file entry sets `dontIgnore = true` and is provisioned
- **THEN** its path SHALL NOT appear in `.alice/.gitignore`

### Requirement: Repository activation via core.excludesFile
Because a `.gitignore` inside `.alice/` only affects paths under `.alice/`, alice SHALL activate the dedicated ignore file by configuring git on every run that provisions or cleans a target inside a git repository: the repository's `core.excludesFile` SHALL be set to the ignore file — the relative value `.alice/.gitignore` when the target is the working-tree top level, and the absolute path of the ignore file otherwise. Alice SHALL warn when replacing an existing different value. When the target is not inside a git repository, alice SHALL skip the configuration with an informational note while still maintaining the ignore file. `--dry-run` SHALL report the configuration change without applying it.

#### Scenario: provisioned assets are ignored repository-wide
- **WHEN** a workspace is provisioned into the top level of a git repository
- **THEN** the repository's `core.excludesFile` SHALL be `.alice/.gitignore` and `git check-ignore` run from the repository root SHALL report every alice-created asset as ignored

#### Scenario: patterns apply from subdirectories
- **WHEN** `git check-ignore` is run from a nested directory of a repository whose `core.excludesFile` is the relative `.alice/.gitignore`
- **THEN** alice-created assets outside that directory SHALL still be reported as ignored

#### Scenario: existing value is replaced with a warning
- **WHEN** the repository's `core.excludesFile` already holds a different value and provisioning runs
- **THEN** alice SHALL warn naming the previous value before setting it to the ignore file

#### Scenario: non-repository target skips configuration
- **WHEN** a workspace is provisioned into a directory that is not inside a git repository
- **THEN** the run SHALL succeed with an informational note, `.alice/.gitignore` SHALL be maintained, and no repository configuration SHALL be attempted

#### Scenario: dry-run reports the configuration change
- **WHEN** provisioning runs with `--dry-run` against a git repository
- **THEN** the output SHALL report that `core.excludesFile` would be set and the repository configuration SHALL be unchanged

### Requirement: Migration from legacy root-.gitignore lines
On the first run against a target whose lock records ignore lines appended to the root `.gitignore` (a legacy deployment), alice SHALL remove from the root `.gitignore` exactly the recorded lines plus the `.alice/workspace.lock` line alice previously appended, SHALL leave every other line and the file itself untouched — including when the file becomes empty — and SHALL thereafter maintain ignores exclusively in the dedicated ignore file. A target with no lock SHALL never have its root `.gitignore` touched. Migration SHALL be idempotent.

#### Scenario: legacy lines move to the dedicated file
- **WHEN** a target holds a lock whose `gitignore` entries name lines present in the root `.gitignore` and provisioning runs
- **THEN** those lines and the `.alice/workspace.lock` line SHALL be removed from the root `.gitignore`, the same assets SHALL be listed in `.alice/.gitignore`, and the repository configuration SHALL be activated

#### Scenario: user lines and the file survive migration
- **WHEN** migration prunes alice's recorded lines from a root `.gitignore` that also holds user-authored lines
- **THEN** the user-authored lines SHALL remain and the root `.gitignore` file SHALL NOT be deleted

#### Scenario: migration is idempotent
- **WHEN** provisioning runs a second time after migration
- **THEN** the root `.gitignore` SHALL be byte-identical to its post-migration state

#### Scenario: fresh target's root .gitignore is untouched
- **WHEN** a workspace is provisioned into a target with no lock
- **THEN** no line SHALL ever be added to the root `.gitignore`
