# credentialed-mcp-server Specification

## Purpose
Lets workspace authors wrap a stdio MCP server declaration in a
credential-fetching launcher, so secrets (e.g. from 1Password) are resolved
from a helper command at server start time and exported into the MCP
process environment, instead of being baked as static strings into the
rendered per-harness configuration files.

## Requirements

### Requirement: mkCredentialedMcpServer returns a standard MCP server entry

`mkCredentialedMcpServer` SHALL accept an attrset with `mcpServer` (an MCP
server entry declaring a stdio `command`, plus optional `args`, `env`, and
`alwaysAllow`) and `credentialHelper`, and SHALL return a value acceptable
wherever an MCP server entry is accepted — every per-harness
`workspace.<harness>.mcpServers` option and `workspace.agent.mcpServers`.
The returned entry SHALL preserve the declared `args`, `env`, and
`alwaysAllow` unchanged and SHALL replace `command` with the credential
launcher, so all existing engine validation (url/command exclusivity,
alwaysAllow support, fan-out, native-mode command checks) applies to the
returned entry exactly as to a hand-written one.

#### Scenario: returned entry renders in the target harness's native format

- **WHEN** a workspace sets `workspace.agent.mcpServers."patent-mcp-server" = mkCredentialedMcpServer { … }` with `workspace.harnesses = [ "bob" ];`
- **THEN** the server SHALL be rendered into `.bob/mcp.json` in Bob's native format, with the launcher as `command`, and the declared `args` and `env` preserved

#### Scenario: declared arguments reach the server process

- **WHEN** a credentialed server declares `args = [ "--verbose" ];` and is launched through the returned entry
- **THEN** the server process SHALL receive `--verbose` as its first argument

#### Scenario: declared static environment passes through

- **WHEN** a credentialed server declares `env = { LOG_LEVEL = "info"; };`
- **THEN** the rendered configuration SHALL contain `LOG_LEVEL = "info"` and the running server process SHALL see it

#### Scenario: bob-only options are preserved

- **WHEN** a credentialed server declared under `workspace.agent.mcpServers` sets `alwaysAllow` and `workspace.harnesses = [ "bob" ];`
- **THEN** evaluation SHALL succeed and `alwaysAllow` SHALL be rendered into `.bob/mcp.json`

### Requirement: credentials are resolved at server start time

At server start time the launcher SHALL invoke the helper command once per
declared credential, with the credential's `identifier` as the final
argument, capture the helper's stdout with trailing newlines stripped,
export it as the environment variable named by the credential's `name`, and
then `exec` the declared command so the launcher process is replaced by the
server process. If a helper invocation fails, the launcher SHALL exit
non-zero with a stderr message naming the failed credential's name and
identifier, and SHALL NOT print the credential value.

#### Scenario: credential value is present in the server process environment

- **WHEN** a credential `{ name = "USPTO_API_KEY"; identifier = "op://Patents/USPTO/credential"; }` is declared and the server is launched
- **THEN** the server process environment SHALL contain `USPTO_API_KEY` set to the helper's output for that identifier

#### Scenario: trailing newlines are stripped from helper output

- **WHEN** the helper command prints the credential value followed by a trailing newline
- **THEN** the exported environment variable SHALL NOT contain the trailing newline

#### Scenario: helper failure aborts the launch with a named error

- **WHEN** the helper command exits non-zero for a credential
- **THEN** the launcher SHALL exit non-zero, print a message to stderr naming the credential's `name` and `identifier`, and SHALL NOT print any credential value

### Requirement: credential values never appear at rest

Credential values SHALL NOT be present in any Nix store path, rendered
configuration file, or provisioned workspace tree produced by evaluating or
provisioning a workspace that uses `mkCredentialedMcpServer`. Only
credential names and identifiers (references the helper resolves at start
time) may appear.

#### Scenario: provisioned tree contains references but not values

- **WHEN** a workspace using a credentialed server is provisioned with a mocked helper that emits a known sentinel value
- **THEN** no file in the provisioned target tree and no rendered configuration SHALL contain the sentinel value, while the launcher SHALL contain the declared identifiers

### Requirement: generic helper contract with runtime availability

`credentialHelper.helperCommand` SHALL accept either a whitespace-separated
string or a list of strings, split into words with the credential's
identifier appended as the final argument (e.g. `helperCommand = "op read"`
with identifier `op://Vault/Item/field` invokes `op read
op://Vault/Item/field`). The helper SHALL be resolvable through the
launcher's own `runtimeInputs` — defaulting to the 1Password CLI package,
overridable by the caller — so it does not depend on the harness's launch
environment providing the helper on `PATH`.

#### Scenario: multi-word helper command is split into words

- **WHEN** `helperCommand = "op read"` and a credential declares `identifier = "op://Vault/Item/field"`
- **THEN** the launcher SHALL invoke the helper as the two words `op read` followed by the identifier as a separate final argument

#### Scenario: helper package is overridable for hermetic checks

- **WHEN** a caller overrides the default helper package with a mock package providing a stand-in helper binary
- **THEN** the launcher SHALL resolve the helper from the mock, and the same code path SHALL be exercisable with no network access and no 1Password credentials

### Requirement: evaluation-time validation of the declaration

`mkCredentialedMcpServer` SHALL fail Nix evaluation, with an error naming
the offending field, when: `mcpServer` sets `url` (only stdio servers can
be credentialed); `mcpServer` sets no `command`; `helperCommand` is missing
or empty; the `credentials` list is empty; a credential has an empty
`name` or `identifier`; a credential `name` collides with a key already
present in `mcpServer.env`; or two credentials share the same `name`.

#### Scenario: HTTP server is rejected

- **WHEN** `mcpServer` sets `url` instead of `command`
- **THEN** Nix evaluation SHALL fail with an error stating that only stdio (command) servers can be credentialed

#### Scenario: credential name colliding with static env is rejected

- **WHEN** `mcpServer.env` sets `USPTO_API_KEY` and a credential is also named `USPTO_API_KEY`
- **THEN** Nix evaluation SHALL fail with an error naming `USPTO_API_KEY` and both declaring options

#### Scenario: duplicate credential names are rejected

- **WHEN** two credentials in one `credentialHelper` declare the same `name`
- **THEN** Nix evaluation SHALL fail with an error naming the duplicated name

#### Scenario: empty helper command is rejected

- **WHEN** `credentialHelper.helperCommand` is missing or the empty string
- **THEN** Nix evaluation SHALL fail with an error naming `helperCommand`

### Requirement: library exposure through flake output and module arguments

The function SHALL be exposed as the flake output
`lib.mkCredentialedMcpServer`, curried over `pkgs` (`alice.lib.mkCredentialedMcpServer pkgs { … }`),
and as `aliceLib.mkCredentialedMcpServer` available to workspace config
blocks and extra modules through the engine's `_module.args` (see the
extra-modules capability).

#### Scenario: downstream flake calls the pkgs-curried function

- **WHEN** a downstream flake evaluates `alice.lib.mkCredentialedMcpServer pkgs { mcpServer = …; credentialHelper = …; }`
- **THEN** the result SHALL be an MCP server entry assignable to any `mcpServers` option

#### Scenario: workspace module uses aliceLib directly

- **WHEN** a workspace config block or extra module with signature `{ pkgs, lib, config, … }` sets `workspace.agent.mcpServers."srv" = aliceLib.mkCredentialedMcpServer { … };`
- **THEN** evaluation SHALL succeed without the module wiring any additional imports for the function

### Requirement: credentialed servers require native mode

The launcher is a Nix store path, so a credentialed server SHALL be
rejected by the existing non-native store-path command check when
`workspace.native = false`, with that check's existing error message; no
separate validation SHALL be introduced.

#### Scenario: non-native workspace with a credentialed server fails

- **WHEN** a workspace sets `workspace.native = false` and declares a credentialed server under any `mcpServers` option
- **THEN** Nix evaluation SHALL fail with the existing error stating that the command is a Nix store path and is not permitted when `workspace.native = false`
