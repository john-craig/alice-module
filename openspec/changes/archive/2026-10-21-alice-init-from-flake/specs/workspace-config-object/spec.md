## ADDED Requirements

### Requirement: wsCfg.extraModules exposes the effective extra modules
The workspace configuration object SHALL expose an `extraModules` attribute containing the effective list of extra modules used for its evaluation (the concatenation of inline modules from the workspace closure and call-time modules passed to `mkWorkspaceConfig`). The list SHALL be empty when no extra modules are in effect. Re-exporting `wsCfg.configBlock // { extraModules = wsCfg.extraModules; }` from a workspace module file SHALL evaluate to a workspace identical to the source.

#### Scenario: no extra modules yields an empty list
- **WHEN** `mkWorkspaceConfig "my-ws" ./workspace.nix {}` is called on a module that declares no `extraModules`
- **THEN** the returned `wsCfg.extraModules` SHALL be `[]`

#### Scenario: inline and call-time modules are combined
- **WHEN** a workspace closure declares `extraModules = [ ./inline.nix ]` and `mkWorkspaceConfig` is called with `{ extraModules = [ ./external.nix ]; }`
- **THEN** `wsCfg.extraModules` SHALL contain both `./inline.nix` and `./external.nix`

#### Scenario: faithful re-export via configBlock and extraModules
- **WHEN** a workspace module file sets `workspaces."re-exported" = wsCfg.configBlock // { extraModules = wsCfg.extraModules; }`
- **THEN** evaluating `"re-exported"` SHALL produce the same evaluated configuration as the source workspace, including options contributed by extra modules
