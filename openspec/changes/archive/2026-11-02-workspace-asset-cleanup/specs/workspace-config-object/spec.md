## ADDED Requirements

### Requirement: Provisioning records and reconciles deployed-workspace state
`wsCfg.provision pkgs` returned by `mkWorkspaceConfig`, and the derivation returned by the legacy `mkWorkspace`, SHALL record the single deployed-workspace lock defined by the `workspace-cleanup` capability at `<target>/.alice/workspace.lock` when run against a target directory. When a lock already exists, the derivation SHALL remove assets recorded there that the evaluated configuration no longer declares, subject to the safety rules of that capability. When no lock exists, the derivation SHALL provision as before, record a baseline lock, and perform no cleanup. When `workspace.cleanup.record = false` is in effect, the derivation SHALL write no lock.

#### Scenario: provision derivation records a lock
- **WHEN** a `wsCfg.provision pkgs` derivation is run against a target directory with no prior lock
- **THEN** `.alice/workspace.lock` SHALL be created and cleanup SHALL NOT remove any file

#### Scenario: provision derivation removes orphans on a later run
- **WHEN** a `wsCfg.provision pkgs` derivation for a reduced configuration is run against a target that has a lock from an earlier, larger configuration
- **THEN** assets recorded in the lock but absent from the reduced configuration SHALL be removed under the safety rules

#### Scenario: identical configurations still produce identical trees
- **WHEN** the same workspace is provisioned by `mkWorkspaceConfig … .provision pkgs` and by `mkWorkspace pkgs` into separate target directories
- **THEN** the two resulting file trees, including `.alice/workspace.lock`, SHALL be identical
