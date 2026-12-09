# symlink-provisioning Specification

## Purpose

Defines how alice deploys native-mode assets as symlinks into the Nix
store, and the ownership rule that lets alice recognize its own deployed
symlinks later without any recorded state.

## Requirements

### Requirement: Native-mode assets are store symlinks

When `workspace.native` is `true`, every file-declared asset alice
deploys SHALL be a symlink whose target resolves under the Nix store
root: `workspace.file` entries, harness rules and skills, concatenated
rule files (`AGENTS.md`, `.hermes.md`), and each harness's generated MCP
configuration file. `.local/bin/` package links and `source`-based
entries are already symlinks and SHALL remain so. Deployed symlink
targets SHALL be deterministic store paths — no timestamps or
host-specific values.

#### Scenario: file entry is a symlink

- **WHEN** a native workspace declares `workspace.file."README.md".text`
- **THEN** `<target>/README.md` is a symlink
- **AND** its target resolves under the Nix store root
- **AND** following it yields the declared text

#### Scenario: generated MCP config is a symlink

- **WHEN** a native workspace declares MCP servers for a harness
- **THEN** the harness's generated MCP configuration file in the target
  is a symlink resolving under the Nix store root

#### Scenario: identical configuration yields identical targets

- **WHEN** the same workspace configuration is provisioned twice
- **THEN** each deployed symlink's target is byte-identical between runs

### Requirement: Non-native assets remain copies

When `workspace.native` is `false`, file-declared assets SHALL be
deployed as copied files (content written into the target), because the
Nix store cannot be assumed present on the target host. Store-path
sources remain rejected in non-native mode exactly as before.

#### Scenario: non-native file entry is a real file

- **WHEN** a non-native workspace declares `workspace.file."notes.txt".text`
- **THEN** `<target>/notes.txt` is a regular file containing the declared
  text, not a symlink

### Requirement: Deployment replaces only alice-owned symlinks

When provisioning a desired asset path that already exists in the
target, alice SHALL replace it unconditionally when it is a symlink
resolving under the Nix store root (alice's own prior deployment).
When the path is occupied by any other artifact — a regular file, a
directory, or a symlink whose target does not resolve under the store
root — alice SHALL preserve it, print a warning naming the path, and
skip the asset, unless `--force` is given, in which case alice SHALL
replace it.

#### Scenario: own symlink is re-pointed

- **WHEN** a desired path already holds a store-resolving symlink from a
  previous run
- **THEN** the symlink is replaced with the new target

#### Scenario: user file at a desired path is preserved

- **WHEN** a desired path holds a regular file the user created and
  `--force` is not given
- **THEN** the file is preserved, a warning names the path, and the run
  completes successfully

#### Scenario: force replaces a user artifact

- **WHEN** the same run passes `--force`
- **THEN** the user artifact at the desired path is replaced by alice's
  symlink

### Requirement: Alice-owned asset recognition

Alice SHALL treat a symlink in the target as its own deployed asset if
and only if its target resolves under the Nix store root, with these
exclusions: symlinks anywhere under `.git/` or `.alice/`, and top-level
symlinks named `result` or beginning with `result-` (Nix build-output
conventions), SHALL NOT be considered alice-owned.  No other artifact —
regular file, directory, or symlink pointing elsewhere — SHALL be
considered alice-owned.  This rule is the sole basis for scan-based
cleanup and requires no recorded state.

#### Scenario: store symlink recognized

- **WHEN** a symlink in the target resolves under the Nix store root
- **THEN** alice considers it a candidate deployed asset

#### Scenario: foreign symlink not recognized

- **WHEN** a symlink in the target points to another path in the target
  or to a location outside the Nix store
- **THEN** alice does not consider it a deployed asset

#### Scenario: dangling store symlink recognized

- **WHEN** a symlink's target text is under the Nix store root but the
  store path no longer exists (already collected)
- **THEN** alice still considers it a deployed asset

#### Scenario: Nix build-output link not recognized

- **WHEN** the target's top level contains a symlink named `result` or
  `result-2` pointing into the Nix store
- **THEN** alice does not consider it a deployed asset and never removes
  it
