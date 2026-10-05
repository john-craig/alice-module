## ADDED Requirements

### Requirement: extraModules entries may be sourced from a flake workspaceModules output
When `extraModules` is assembled inside a `workspace.nix` using values obtained from `builtins.getFlake`, the resulting list of module paths or inline module functions SHALL be accepted by `mkWorkspaceConfig` exactly as if the paths had been local. The workspace evaluation SHALL succeed and the upstream module's option namespace SHALL be fully available.

#### Scenario: upstream workspaceModules entry passed as extraModule evaluates successfully
- **WHEN** an `extraModules` list contains a module path sourced from `(builtins.getFlake <flake-ref>).workspaceModules.<key>`
- **THEN** `mkWorkspaceConfig` SHALL complete without error and `wsCfg.config` SHALL reflect any options contributed by that module
