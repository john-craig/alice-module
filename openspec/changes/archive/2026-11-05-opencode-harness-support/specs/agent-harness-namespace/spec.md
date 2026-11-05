## MODIFIED Requirements

### Requirement: workspace.harnesses option
The workspace module SHALL expose a `workspace.harnesses` option holding a list of harness names, defaulting to `[]`. Each name SHALL identify a supported harness; the accepted values SHALL be the harnesses with extracted harness modules — currently `bob` and `opencode` — and any other name SHALL fail Nix evaluation with an error listing the supported values.

#### Scenario: bob is accepted
- **WHEN** a workspace sets `workspace.harnesses = [ "bob" ];`
- **THEN** evaluation SHALL succeed and agent assets SHALL target Bob

#### Scenario: opencode is accepted
- **WHEN** a workspace sets `workspace.harnesses = [ "opencode" ];`
- **THEN** evaluation SHALL succeed and agent assets SHALL target OpenCode

#### Scenario: unsupported harness name fails evaluation
- **WHEN** a workspace sets `workspace.harnesses = [ "claude" ];`
- **THEN** Nix evaluation SHALL fail with an error listing `bob` and `opencode` as the supported values

### Requirement: harness module structure
Bob's harness definition SHALL live in `modules/harnesses/bob.nix` and OpenCode's in `modules/harnesses/opencode.nix`, and the engine SHALL compose its harness table from such harness modules alongside the remaining inline definitions. An extraction SHALL NOT by itself change any observable provisioning behavior; where a change to a harness's rendered output is intended, it SHALL be specified separately (the OpenCode config contract changes are specified in the multi-harness-options capability).

#### Scenario: existing bob workspaces provision identically
- **WHEN** a workspace declaring only `workspace.bob.*` options is provisioned before and after Bob's extraction into `modules/harnesses/bob.nix`
- **THEN** the deployed files SHALL be byte-identical

#### Scenario: the opencode extraction leaves bob output byte-identical
- **WHEN** a workspace declaring `workspace.bob.*` options is provisioned before and after OpenCode's extraction into `modules/harnesses/opencode.nix`
- **THEN** the deployed files SHALL be byte-identical

#### Scenario: opencode rules and skills deploy to the same paths
- **WHEN** a workspace declares `workspace.opencode.rules` or `workspace.opencode.skills` and is provisioned
- **THEN** the entries SHALL deploy under `.opencode/rule/` and `.opencode/skills/` exactly as before the extraction (only the generated OpenCode config document changes — moving to `.opencode/opencode.json` with a new shape, per the multi-harness-options capability)

#### Scenario: other harness namespaces are unchanged
- **WHEN** a workspace declares options under the `claude`, `codex`, `piagent`, or `hermes` namespaces
- **THEN** their provisioning SHALL be identical to before the extraction

### Requirement: alice switch --harness flag
`alice switch` SHALL accept a repeatable `--harness <name>` flag. The provided names SHALL form the effective `workspace.harnesses` value for that invocation, overriding the module declaration; repeated occurrences SHALL not duplicate a harness in the effective list. Unsupported names SHALL fail before provisioning begins. `--dry-run` SHALL report the effective harness list.

#### Scenario: --harness overrides the module value
- **WHEN** `alice switch --harness bob` is invoked on a workspace whose module declares agent assets but no `workspace.harnesses`
- **THEN** the agent assets SHALL be provisioned to Bob as if the module declared `workspace.harnesses = [ "bob" ];`

#### Scenario: --harness opencode provisions agent assets to OpenCode
- **WHEN** `alice switch --harness opencode` is invoked on a workspace whose module declares agent assets but no `workspace.harnesses`
- **THEN** the agent assets SHALL be provisioned to OpenCode, with fanned rules deployed under `.opencode/rule/` and referenced from the generated `.opencode/opencode.json`

#### Scenario: repeated flags do not duplicate targets
- **WHEN** `alice switch --harness bob --harness bob` is invoked
- **THEN** the effective harness list SHALL contain `bob` exactly once and provisioning SHALL succeed without duplicate-target errors

#### Scenario: unsupported name fails before provisioning
- **WHEN** `alice switch --harness claude` is invoked
- **THEN** alice SHALL print an error listing the supported values (`bob` and `opencode`) and exit with a non-zero status before any target file is written

#### Scenario: dry-run reports the effective harness list
- **WHEN** `alice switch --harness bob --dry-run` is invoked on a workspace declaring agent assets
- **THEN** the dry-run output SHALL report `bob` as the effective harness list

#### Scenario: no flag defers to the module declaration
- **WHEN** `alice switch` is invoked without any `--harness` flag
- **THEN** the `workspace.harnesses` value declared in the module SHALL be used

## ADDED Requirements

### Requirement: OpenCode CLI package
The flake SHALL expose `packages.<system>.opencode` building the OpenCode CLI from its npm distribution (the `opencode-linux-x64` platform binary of the `opencode-ai` package), installing the prebuilt binary unmodified so it remains runnable offline.

#### Scenario: opencode package builds and reports its version
- **WHEN** `nix build .#opencode` succeeds and the resulting `bin/opencode --version` is executed
- **THEN** the command SHALL succeed and print the packaged OpenCode version

### Requirement: OpenCode registration check
A flake check SHALL provision a workspace with OpenCode skills — including at least one directory-sourced skill assigned via a bare path — rules, and MCP servers, declared through both the `workspace.opencode.*` namespace and the agent namespace fanned out via `workspace.harnesses`, then run the packaged OpenCode CLI's non-authenticating inspection commands in the provisioned target and assert that every provisioned skill, rule, and MCP server is reported as registered. The check SHALL NOT require OpenCode credentials or network access.

#### Scenario: provisioned assets are registered with opencode
- **WHEN** the check runs the packaged `opencode` CLI's inspection commands in the provisioned target
- **THEN** every provisioned skill, rule, and MCP server SHALL appear in the reported registration state

#### Scenario: check runs without authentication or network
- **WHEN** the check executes in the build sandbox
- **THEN** it SHALL succeed with no OpenCode credentials set in the environment and no network access
