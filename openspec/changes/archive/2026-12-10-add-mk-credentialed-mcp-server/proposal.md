## Why

MCP servers frequently need secrets (API keys, tokens) in their process
environment — e.g. a patent-mcp-server needing `USPTO_API_KEY`. Today the
only mechanism is the server entry's `env` option, whose values are static
strings baked into the rendered per-harness config files (`.mcp.json`,
`.bob/mcp.json`, `.opencode/opencode.json`, …) that live in the target
workspace directory, where they are easily committed or shared. There is no
declarative way to hand an MCP server credentials that are resolved from a
secret manager (1Password) at server start time and never materialized in
any rendered file.

## What Changes

- New library function `mkCredentialedMcpServer` (`lib/mkCredentialedMcpServer.nix`)
  that wraps a stdio MCP server declaration:
  - takes `mcpServer` (a standard MCP server entry: `command`, `args`, `env`,
    `alwaysAllow`) and `credentialHelper` (`helperCommand` plus a
    `credentials` list of `{ name, identifier }` pairs);
  - builds a `writeShellApplication` launcher that, at server start time,
    invokes the helper command once per credential (`helperCommand … <identifier>`),
    exports each result as the credential's environment variable, and
    `exec`s the original command with the declared `args` passed through;
  - returns a standard MCP server entry whose `command` is the launcher, so
    it can be assigned anywhere an MCP server entry is accepted — every
    per-harness `mcpServers` option and `workspace.agent.mcpServers`.
- The helper contract is generic with 1Password as the primary target:
  `helperCommand = "op read"` with `identifier = "op://Vault/Item/field"`
  resolves the secret via the 1Password CLI at start time. The helper runs
  from the launcher's `runtimeInputs` (default `pkgs._1password-cli`,
  overridable) so it does not depend on the harness's launch environment.
- Exposed as a flake output `lib.mkCredentialedMcpServer` (pkgs-curried,
  like `lib.mkWorkspace`).
- The engine injects an `aliceLib` attrset into `_module.args` alongside
  `pkgs`, so workspace modules and extra modules can call
  `aliceLib.mkCredentialedMcpServer { … }` directly.
- Evaluation-time validation inside the function: rejects HTTP (`url`)
  servers, credential names colliding with `mcpServer.env` keys, empty
  credential names/identifiers, and an empty helper command.
- Secret-safety: credential *values* never appear in any store path,
  rendered config file, or provisioned tree — only references (identifiers)
  do. The rendered entry keeps static, non-secret `env`/`args` visible.
- New flake checks exercising the function end-to-end with a mocked helper
  (no network, no 1Password), and documentation updates.

## Capabilities

### New Capabilities

- `credentialed-mcp-server`: a library function that wraps a stdio MCP
  server entry with a start-time credential launcher — helper contract,
  wrapper behavior, returned entry shape, evaluation-time validation, and
  the secret-safety guarantee.

### Modified Capabilities

- `extra-modules`: the `mkWorkspaceConfig accepts an extraModules list`
  requirement changes — modules evaluated by the engine now receive an
  `aliceLib` attrset via `_module.args` in addition to `pkgs`, exposing the
  repo's pkgs-bound library functions (starting with
  `mkCredentialedMcpServer`) to workspace config blocks and extra modules.

## Impact

- `lib/mkCredentialedMcpServer.nix` — new library function file.
- `modules/workspaces.nix` — `_module.args` gains `aliceLib`; no option
  declarations or rendering change.
- `flake.nix` — new `lib.mkCredentialedMcpServer` output; new checks
  following the mocked-helper pattern used by the
  `fetchFromGithubEnterprise` checks.
- `README.md` and `docs/` — document the new function, the helper contract,
  and the secret-safety properties.
- Non-native workspaces: the launcher is a Nix store path, so credentialed
  servers require `workspace.native = true` (the default); the existing
  non-native store-path command check rejects them otherwise with its
  existing message.
- No breaking changes — existing evaluations and provisioned outputs are
  untouched (existing checks must stay green).
