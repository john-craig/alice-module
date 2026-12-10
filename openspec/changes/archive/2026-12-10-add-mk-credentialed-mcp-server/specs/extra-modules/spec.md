## MODIFIED Requirements

### Requirement: mkWorkspaceConfig accepts an extraModules list
`mkWorkspaceConfig name moduleFile { extraModules }` SHALL accept an `extraModules` list of NixOS-style module paths or inline module functions. Each entry SHALL be passed to `lib.evalModules` alongside `workspaceOptions` and the workspace config block. The `pkgs` attrset SHALL be made available to extra modules via `_module.args`. An `aliceLib` attrset exposing the repository's pkgs-bound library functions (initially `mkCredentialedMcpServer`) SHALL likewise be made available to extra modules and workspace config blocks via `_module.args`.

#### Scenario: extraModules entries can declare options under a custom namespace
- **WHEN** an extra module declares `options.workspace.myTool.enable` as a `lib.types.bool`
- **THEN** the workspace config block MAY set `workspace.myTool.enable = true` without an evaluation error

#### Scenario: extraModules entries receive pkgs via _module.args
- **WHEN** an extra module signature is `{ pkgs, lib, config, ... }:`
- **THEN** `pkgs` SHALL be the same attrset supplied to the engine import, available for referencing packages

#### Scenario: modules receive aliceLib via _module.args
- **WHEN** a workspace config block or extra module signature is `{ pkgs, lib, config, ... }` and references `aliceLib.mkCredentialedMcpServer`
- **THEN** `aliceLib` SHALL be provided by the engine without the module importing or wiring anything itself, and the referenced function SHALL be the same one exposed as the flake's `lib.mkCredentialedMcpServer` applied to that `pkgs`

#### Scenario: extra module config is contributed via lib.mkIf
- **WHEN** an extra module sets `workspace.bob.rules."extra.md" = lib.mkIf config.workspace.myTool.enable "…"`
- **THEN** the rule SHALL appear in `wsCfg.config.bob.rules` only when `workspace.myTool.enable = true`

#### Scenario: extraModules = [] produces no change
- **WHEN** `mkWorkspaceConfig` is called with `{ extraModules = []; }`
- **THEN** evaluation SHALL produce the same result as calling without the `extraModules` key
