# Workspace Print Specification

## Purpose
Defines the `workspace-<name>-print` derivation produced by `wsCfg.print pkgs`, which bakes the evaluated workspace configuration as a Nix expression into the store and provides a script for writing it to a file at runtime.
## Requirements
### Requirement: workspace-<name>-print derivation is produced by wsCfg.print
`wsCfg.print pkgs` SHALL return a `writeShellApplication` derivation named `workspace-<name>-print`. The derivation SHALL be built at Nix evaluation time — the evaluated configuration is serialised as a Nix expression and baked into the store during `nix build`, so the runtime script requires no Nix evaluation.

#### Scenario: print derivation name
- **WHEN** `wsCfg.print pkgs` is called for workspace `"my-ws"`
- **THEN** the derivation `name` attribute SHALL be `"workspace-my-ws-print"`

### Requirement: workspace-<name>-print script writes config as a Nix expression
The `workspace-<name>-print` script SHALL accept exactly one argument (an output file path) and write the evaluated workspace configuration as a Nix expression to that path.

#### Scenario: successful print
- **WHEN** `workspace-my-ws-print /tmp/config.nix` is run
- **THEN** `/tmp/config.nix` SHALL be created containing a Nix expression with the evaluated config

#### Scenario: config includes file, bob, and packages fields
- **WHEN** the workspace declares `workspace.file`, `workspace.bob.rules`, `workspace.bob.skills`, `workspace.bob.mcpServers`, and `workspace.packages`
- **THEN** the written Nix expression SHALL contain representations of all five fields

#### Scenario: store paths in packages are serialised as strings
- **WHEN** `workspace.packages` contains derivations
- **THEN** the Nix expression SHALL represent each package as its store path string via `builtins.toString (lib.getBin pkg)`

#### Scenario: source paths are serialised as strings or null
- **WHEN** a file entry has `source = /nix/store/…`
- **THEN** the Nix expression SHALL represent the source as a string path; when `source = null` it SHALL be represented as `null`

### Requirement: workspace-<name>-print requires exactly one argument
The script SHALL exit non-zero and print a usage message when called with zero arguments or more than one argument.

#### Scenario: zero arguments
- **WHEN** `workspace-my-ws-print` is run with no arguments
- **THEN** it SHALL exit with a non-zero status and print a usage message to stderr

### Requirement: workspace-<name>-print is accessible via legacy mkWorkspace .print
The `writeShellApplication` returned by `engine.mkWorkspace` SHALL have a `.print` attribute that is the `workspace-<name>-print` derivation bound to the same `pkgs`.

#### Scenario: .print on mkWorkspace result
- **WHEN** `drv = engine.mkWorkspace "my-ws" ./ws.nix` and `drv.print` is evaluated
- **THEN** `drv.print` SHALL be the `workspace-my-ws-print` derivation

### Requirement: workspace-<name>-print packages are exposed as a per-system flake output
Each built-in example workspace SHALL expose both `workspace-<name>` (provision) and `workspace-<name>-print` (print) under `packages.<system>`.

#### Scenario: workspace-sample-workspace-print in packages
- **WHEN** the flake is evaluated for a given system
- **THEN** `packages.<system>.workspace-sample-workspace-print` SHALL be a buildable derivation

### Requirement: print output includes harness namespaces
The Nix expression written by `workspace-<name>-print` SHALL contain a section for each harness namespace — `bob`, `claude`, `opencode`, `codex`, `piagent`, and `hermes` — each with the same shape: `rules` and `skills` as serialised file entries and `mcpServers` as rendered server entries. The `bob` section's content SHALL remain unchanged from the pre-change format. Sections for harnesses with no configured options SHALL be present and empty. The expression SHALL additionally contain an `agent` section with the same shape (`rules`, `skills`, `mcpServers`) reflecting `workspace.agent.*`, and a `harnesses` section listing the effective `workspace.harnesses` value.

#### Scenario: print includes all harness sections
- **WHEN** a workspace declares entries under `workspace.claude.rules`, `workspace.codex.mcpServers`, and `workspace.hermes.skills`, and `workspace-<name>-print` is run
- **THEN** the written Nix expression SHALL contain `claude`, `codex`, and `hermes` sections reflecting those entries, alongside the existing `file`, `bob`, and `packages` fields

#### Scenario: unset harness options print as empty sections
- **WHEN** a workspace declares no harness options and `workspace-<name>-print` is run
- **THEN** the written Nix expression SHALL contain empty `claude`, `opencode`, `codex`, `piagent`, and `hermes` sections, and the `bob` section SHALL match the pre-change output for the same workspace

#### Scenario: print includes agent and harnesses sections
- **WHEN** a workspace declares `workspace.agent.skills` entries and `workspace.harnesses = [ "bob" ];`, and `workspace-<name>-print` is run
- **THEN** the written Nix expression SHALL contain an `agent` section reflecting those entries and a `harnesses` section listing `bob`

