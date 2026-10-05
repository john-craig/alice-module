# Extramodules From Flake Specification

## Purpose
Defines the contract for distributing and consuming alice workspace modules via Nix flakes: an upstream flake exposes a `workspaceModules` output and a downstream `workspace.nix` pulls entries from it using `builtins.getFlake`, passing them as `extraModules` during workspace evaluation.


## Requirements

### Requirement: Upstream flake may publish workspaceModules
A flake that provides reusable workspace modules SHALL expose a `workspaceModules` attribute set whose values are paths to importable NixOS-style module files. Each key SHALL be a descriptive name for the module it exports.

#### Scenario: workspaceModules output is an attrset of paths
- **WHEN** a flake exposes `workspaceModules = { sample = ./modules/sample.nix; }`
- **THEN** each value SHALL be a path that can be imported as a NixOS-style module by a workspace engine

### Requirement: workspace.nix may source extraModules from builtins.getFlake
A `workspace.nix` file passed to `mkWorkspaceConfig` (or `mkWorkspace`) SHALL be permitted to call `builtins.getFlake` to obtain a reference to another flake and use a module from that flake's `workspaceModules` output as an `extraModules` entry.

#### Scenario: downstream workspace resolves upstream module via builtins.getFlake
- **WHEN** a `workspace.nix` calls `builtins.getFlake "path:/path/to/upstream"` and passes `upstream.workspaceModules.sample` as an entry in `extraModules`
- **THEN** the workspace SHALL evaluate without error and the upstream module's option declarations SHALL be available in the evaluated configuration

#### Scenario: evaluation succeeds end-to-end
- **WHEN** `mkWorkspaceConfig` is called with such a `workspace.nix`
- **THEN** the resulting `wsCfg` SHALL have a `.config` attribute containing the evaluated workspace options, including any contributed by the upstream module

### Requirement: examples demonstrate upstream-flake / downstream-workspace pattern
The repository SHALL include an `examples/upstream-flake` directory containing a minimal flake with a `workspaceModules` output, and an `examples/downstream-workspace` directory containing a `workspace.nix` that fetches the upstream flake via `builtins.getFlake` and uses one of its modules as an `extraModule`.

#### Scenario: upstream-flake exposes workspaceModules
- **WHEN** `examples/upstream-flake/flake.nix` is evaluated
- **THEN** it SHALL expose a `workspaceModules` attrset with at least one module path entry

#### Scenario: downstream-workspace workspace.nix references upstream module
- **WHEN** `examples/downstream-workspace/workspace.nix` is imported
- **THEN** it SHALL obtain one or more modules from `(builtins.getFlake <upstream-path>).workspaceModules` and pass them as `extraModules`

### Requirement: downstream workspace evaluation is validated by a check
The flake's `checks` output SHALL include a check named `downstream-workspace-evaluates` (per system) that verifies the downstream workspace evaluates successfully using `mkWorkspaceConfig`.

#### Scenario: check passes when downstream workspace evaluates
- **WHEN** the `downstream-workspace-evaluates` check is built
- **THEN** it SHALL succeed, confirming that `mkWorkspaceConfig` completes without error for the downstream workspace configuration
