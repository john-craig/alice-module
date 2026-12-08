# Agent Harness Namespace Specification

## Purpose
Let workspace authors declare agent assets once, harness-neutrally, and fan
them out to the harnesses they actually use: a `workspace.agent.*` namespace
deployed to every harness listed in `workspace.harnesses`, a bare-path file
entry form that makes `utils.repo` results directly assignable, a
`modules/harnesses/` home for extracted harness definitions (Bob, OpenCode,
Claude Code), an `alice switch --harness` override, and real-CLI registration
checks that validate alice's rendering against `@ibm/bob`, `opencode-ai`,
and `@anthropic-ai/claude-code` packaged from npm.

## Requirements

### Requirement: bare-path file entries

Every option that accepts a file entry — `workspace.file`, each harness
namespace's `rules` and `skills`, and `workspace.agent.rules` and
`workspace.agent.skills` — SHALL accept a bare Nix path value, treated
exactly as an entry whose `source` is that path.

#### Scenario: bare directory path deploys a skill tree

- **WHEN** a workspace sets `workspace.bob.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";` where `my-repo` is an externally fetched repository source whose `skills/my-skill` directory contains `SKILL.md` and nested files
- **THEN** provisioning SHALL deploy the entire `skills/my-skill` tree under `.bob/skills/my-generic-skill/` with byte-identical contents, including nested files

#### Scenario: bare file path deploys a single file

- **WHEN** a workspace sets a file entry to a bare path that is a regular file
- **THEN** provisioning SHALL copy that file verbatim to the entry's target, identical to the same entry written with an explicit `source` attribute

#### Scenario: bare path under workspace.file

- **WHEN** a workspace sets `workspace.file."config.yaml" = ./config.yaml;`
- **THEN** the deployed `.local/config.yaml` (at the entry's target) SHALL be byte-identical to declaring the entry with an explicit `source` attribute

### Requirement: workspace.agent namespace

The workspace module SHALL expose `workspace.agent.rules`,
`workspace.agent.skills`, and `workspace.agent.mcpServers` accepting the same
entry shapes as the per-harness namespaces. Each declared asset SHALL be
deployed to every harness listed in `workspace.harnesses` that natively
supports the asset's kind, in that harness's native format and location,
exactly as if it had been declared under that harness's own namespace.
Harnesses that do not support the asset's kind SHALL be skipped with a
provisioning warning (see the unsupported-asset-kind requirement in the
multi-harness-options capability) while the remaining harnesses provision
normally.

#### Scenario: agent skills fan out to the selected harness

- **WHEN** a workspace sets `workspace.agent.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";` and `workspace.harnesses = [ "bob" ];`
- **THEN** provisioning SHALL produce the same `.bob/skills/my-generic-skill/` tree as the equivalent `workspace.bob.skills` declaration

#### Scenario: agent rules fan out to the target's rules location

- **WHEN** a workspace sets `workspace.agent.rules."my-rule.md" = "Be helpful.\n";` and `workspace.harnesses = [ "bob" ];`
- **THEN** the rule SHALL be deployed at `.bob/rules/my-rule.md`

#### Scenario: agent MCP servers render in the target's native format

- **WHEN** a workspace declares a stdio server under `workspace.agent.mcpServers` with `workspace.harnesses = [ "bob" ];`
- **THEN** the server SHALL be rendered into `.bob/mcp.json` in Bob's native format, identical to the equivalent `workspace.bob.mcpServers` declaration

#### Scenario: agent assets without target harnesses fail evaluation

- **WHEN** any `workspace.agent.rules`, `workspace.agent.skills`, or `workspace.agent.mcpServers` option is non-empty and `workspace.harnesses` is empty
- **THEN** Nix evaluation SHALL fail with an error naming both `workspace.agent` and `workspace.harnesses`

#### Scenario: empty agent namespace is accepted regardless of harnesses

- **WHEN** a workspace sets no `workspace.agent.*` options
- **THEN** evaluation SHALL succeed for any valid `workspace.harnesses` value, including the default empty list

#### Scenario: agent rules skip harnesses without rules support

- **WHEN** a workspace sets `workspace.agent.rules."r.md" = "…";` and `workspace.agent.skills."s" = "…";` with `workspace.harnesses = [ "codex" ];` and is provisioned
- **THEN** evaluation SHALL succeed, the skill SHALL deploy to `.codex/skills/`, the rule SHALL NOT be provisioned, and a warning naming Codex and the skipped agent rule SHALL be printed

### Requirement: workspace.harnesses option

The workspace module SHALL expose a `workspace.harnesses` option holding a
list of harness names, defaulting to `[]`. Each name SHALL identify a
supported harness; the accepted values SHALL be the harnesses with
extracted harness modules — currently `bob`, `claude`, and `opencode` — and
any other name SHALL fail Nix evaluation with an error listing the supported
values.

#### Scenario: bob is accepted

- **WHEN** a workspace sets `workspace.harnesses = [ "bob" ];`
- **THEN** evaluation SHALL succeed and agent assets SHALL target Bob

#### Scenario: opencode is accepted

- **WHEN** a workspace sets `workspace.harnesses = [ "opencode" ];`
- **THEN** evaluation SHALL succeed and agent assets SHALL target OpenCode

#### Scenario: claude is accepted

- **WHEN** a workspace sets `workspace.harnesses = [ "claude" ];`
- **THEN** evaluation SHALL succeed and agent assets SHALL target Claude Code

#### Scenario: unsupported harness name fails evaluation

- **WHEN** a workspace sets `workspace.harnesses = [ "codex" ];`
- **THEN** Nix evaluation SHALL fail with an error listing `bob`, `claude`, and `opencode` as the supported values

### Requirement: fan-out conflict handling

Agent-namespace assets SHALL be subject to the same duplicate-target and
per-harness validation rules as per-harness assets. Agent and per-harness
MCP servers targeting the same harness SHALL merge into a single
configuration file; colliding server names SHALL fail evaluation.

#### Scenario: agent and namespace MCP servers merge into one configuration

- **WHEN** a workspace declares distinct servers under `workspace.agent.mcpServers` and `workspace.bob.mcpServers` with `workspace.harnesses = [ "bob" ];`
- **THEN** `.bob/mcp.json` SHALL contain both servers in a single JSON object

#### Scenario: colliding MCP server names fail evaluation

- **WHEN** the same server name is declared under both `workspace.agent.mcpServers` and `workspace.bob.mcpServers`
- **THEN** Nix evaluation SHALL fail with an error identifying the colliding name and both option paths

#### Scenario: colliding file targets fail evaluation

- **WHEN** an agent entry and a per-harness entry claim the same target path (for example `workspace.agent.skills."my-skill"` and `workspace.bob.skills."my-skill"`)
- **THEN** Nix evaluation SHALL fail with the duplicate-target error listing both originating options

#### Scenario: bob-only MCP options are permitted under the agent namespace

- **WHEN** a workspace sets `alwaysAllow` on a server under `workspace.agent.mcpServers` with `workspace.harnesses = [ "bob" ];`
- **THEN** evaluation SHALL succeed and the setting SHALL be rendered into `.bob/mcp.json`

### Requirement: agent assets participate in the workspace lifecycle

Assets deployed through the agent namespace SHALL be tracked like any other
alice-created asset: recorded in the lock, covered by the ignore file,
removed by subsequent provisioning runs when no longer declared, and covered
by garbage-collector root registration.

#### Scenario: agent skill removed when no longer declared

- **WHEN** a target provisioned with an agent skill is provisioned again with that skill removed from `workspace.agent.skills`
- **THEN** the skill's files SHALL be removed from the target directory

### Requirement: harness module structure

Bob's harness definition SHALL live in `modules/harnesses/bob.nix`,
OpenCode's in `modules/harnesses/opencode.nix`, and Claude Code's in
`modules/harnesses/claude.nix`, and the engine SHALL compose its harness
table from such harness modules alongside the remaining inline definitions.
Each harness record — extracted or inline — SHALL declare, per asset kind,
whether the harness natively supports that kind (`supports.rules`), and the
engine SHALL consult that declaration for option documentation, provisioning,
and agent fan-out. An extraction SHALL NOT by itself change any observable
provisioning behavior; where a change to a harness's rendered output is
intended, it SHALL be specified separately (the OpenCode config contract
changes are specified in the multi-harness-options capability).

#### Scenario: existing bob workspaces provision identically

- **WHEN** a workspace declaring only `workspace.bob.*` options is provisioned before and after Bob's extraction into `modules/harnesses/bob.nix`
- **THEN** the deployed files SHALL be byte-identical

#### Scenario: the opencode extraction leaves bob output byte-identical

- **WHEN** a workspace declaring `workspace.bob.*` options is provisioned before and after OpenCode's extraction into `modules/harnesses/opencode.nix`
- **THEN** the deployed files SHALL be byte-identical

#### Scenario: opencode rules and skills deploy to the same paths

- **WHEN** a workspace declares `workspace.opencode.rules` or `workspace.opencode.skills` and is provisioned
- **THEN** the entries SHALL deploy under `.opencode/rule/` and `.opencode/skills/` exactly as before the extraction (only the generated OpenCode config document changes — moving to `.opencode/opencode.json` with a new shape, per the multi-harness-options capability)

#### Scenario: the claude extraction leaves provisioned output byte-identical

- **WHEN** a workspace declaring `workspace.claude.*` options is provisioned before and after Claude Code's extraction into `modules/harnesses/claude.nix`
- **THEN** the entire deployed tree SHALL be byte-identical — this extraction changes no rendered output, so no multi-harness-options change accompanies it

#### Scenario: other harness namespaces are unchanged

- **WHEN** a workspace declares options under the `codex`, `piagent`, or `hermes` namespaces
- **THEN** their skills and MCP server provisioning SHALL be identical to before the capability change, and their rules SHALL be skipped with a warning per the multi-harness-options capability

#### Scenario: harness records declare per-kind rules support

- **WHEN** a harness record sets `supports.rules = false` and a workspace declares rules under that harness's namespace or selects it in `workspace.harnesses` with `workspace.agent.rules`
- **THEN** the harness's `rules` option SHALL remain declared, the entries SHALL NOT be provisioned, and a provisioning warning SHALL name the harness and the skipped entries; harnesses with `supports.rules = true` SHALL provision rules unchanged

### Requirement: alice switch --harness flag

`alice switch` SHALL accept a repeatable `--harness <name>` flag. The
provided names SHALL form the effective `workspace.harnesses` value for that
invocation, overriding the module declaration; repeated occurrences SHALL
not duplicate a harness in the effective list. Unsupported names SHALL fail
before provisioning begins. `--dry-run` SHALL report the effective harness
list.

#### Scenario: --harness overrides the module value

- **WHEN** `alice switch --harness bob` is invoked on a workspace whose module declares agent assets but no `workspace.harnesses`
- **THEN** the agent assets SHALL be provisioned to Bob as if the module declared `workspace.harnesses = [ "bob" ];`

#### Scenario: --harness opencode provisions agent assets to OpenCode

- **WHEN** `alice switch --harness opencode` is invoked on a workspace whose module declares agent assets but no `workspace.harnesses`
- **THEN** the agent assets SHALL be provisioned to OpenCode, with fanned rules deployed under `.opencode/rule/` and referenced from the generated `.opencode/opencode.json`

#### Scenario: --harness claude provisions agent assets to Claude Code

- **WHEN** `alice switch --harness claude` is invoked on a workspace whose module declares agent assets but no `workspace.harnesses`
- **THEN** the agent assets SHALL be provisioned to Claude Code, with fanned rules deployed under `.claude/rules/` and MCP servers merged into the root `.mcp.json`

#### Scenario: repeated flags do not duplicate targets

- **WHEN** `alice switch --harness bob --harness bob` is invoked
- **THEN** the effective harness list SHALL contain `bob` exactly once and provisioning SHALL succeed without duplicate-target errors

#### Scenario: unsupported name fails before provisioning

- **WHEN** `alice switch --harness codex` is invoked
- **THEN** alice SHALL print an error listing the supported values (`bob`, `opencode`, and `claude`) and exit with a non-zero status before any target file is written

#### Scenario: dry-run reports the effective harness list

- **WHEN** `alice switch --harness bob --dry-run` is invoked on a workspace declaring agent assets
- **THEN** the dry-run output SHALL report `bob` as the effective harness list

#### Scenario: no flag defers to the module declaration

- **WHEN** `alice switch` is invoked without any `--harness` flag
- **THEN** the `workspace.harnesses` value declared in the module SHALL be used

### Requirement: Bob CLI package

The flake SHALL expose `packages.<system>.bob` building the IBM Bob Shell
CLI (`@ibm/bob`) from its npm distribution tarball, runnable offline with
Node.js ≥ 22.

#### Scenario: bob package builds and reports its version

- **WHEN** `nix build .#bob` succeeds and the resulting `bin/bob --version` is executed
- **THEN** the command SHALL succeed and print the packaged Bob Shell version

### Requirement: Bob registration check

A flake check SHALL provision a workspace with Bob skills — including at
least one directory-sourced skill assigned via a bare path — rules, and MCP
servers, then run the packaged Bob CLI's non-authenticating inspection
commands in the provisioned target and assert that every provisioned skill,
rule, and MCP server is reported as registered. The check SHALL NOT require
Bob authentication credentials or network access.

#### Scenario: provisioned assets are registered with bob

- **WHEN** the check runs the packaged `bob` CLI's inspection commands in the provisioned target
- **THEN** every provisioned skill, rule, and MCP server SHALL appear in the reported registration state

#### Scenario: check runs without authentication or network

- **WHEN** the check executes in the build sandbox
- **THEN** it SHALL succeed with no Bob credentials set in the environment and no network access

### Requirement: OpenCode CLI package

The flake SHALL expose `packages.<system>.opencode` building the OpenCode
CLI from its npm distribution (the `opencode-linux-x64` platform binary of
the `opencode-ai` package), installing the prebuilt binary unmodified so it
remains runnable offline.

#### Scenario: opencode package builds and reports its version

- **WHEN** `nix build .#opencode` succeeds and the resulting `bin/opencode --version` is executed
- **THEN** the command SHALL succeed and print the packaged OpenCode version

### Requirement: OpenCode registration check

A flake check SHALL provision a workspace with OpenCode skills — including
at least one directory-sourced skill assigned via a bare path — rules, and
MCP servers, declared through both the `workspace.opencode.*` namespace and
the agent namespace fanned out via `workspace.harnesses`, then run the
packaged OpenCode CLI's non-authenticating inspection commands in the
provisioned target and assert that every provisioned skill, rule, and MCP
server is reported as registered. The check SHALL NOT require OpenCode
credentials or network access.

#### Scenario: provisioned assets are registered with opencode

- **WHEN** the check runs the packaged `opencode` CLI's inspection commands in the provisioned target
- **THEN** every provisioned skill, rule, and MCP server SHALL appear in the reported registration state

#### Scenario: check runs without authentication or network

- **WHEN** the check executes in the build sandbox
- **THEN** it SHALL succeed with no OpenCode credentials set in the environment and no network access

### Requirement: Claude Code CLI package

The flake SHALL expose `packages.<system>.claude` building the Claude Code
CLI from its npm distribution (the `claude-code-linux-x64` platform binary
of the `@anthropic-ai/claude-code` package), installing the prebuilt binary
unmodified so it remains runnable offline.

#### Scenario: claude package builds and reports its version

- **WHEN** `nix build .#claude` succeeds and the resulting `bin/claude --version` is executed
- **THEN** the command SHALL succeed and print the packaged Claude Code version

### Requirement: Claude Code registration check

A flake check SHALL provision a workspace with Claude Code skills —
including at least one directory-sourced skill assigned via a bare path —
rules, and MCP servers, declared through both the `workspace.claude.*`
namespace and the agent namespace fanned out via `workspace.harnesses`, then
run the packaged Claude Code CLI's non-authenticating inspection commands in
the provisioned target and assert that every provisioned MCP server is
reported as registered with alice's rendered configuration, and that every
provisioned skill and rule sits at Claude Code's canonical loader paths (the
CLI offers no non-authenticating skills or rules listing). The check SHALL
NOT require Claude Code credentials or network access.

#### Scenario: provisioned MCP servers are registered with claude

- **WHEN** the check runs the packaged `claude` CLI's inspection commands in the provisioned target
- **THEN** every provisioned MCP server SHALL appear in the reported registration state with the command, arguments, environment, and URL alice rendered

#### Scenario: skills and rules sit at the canonical loader paths

- **WHEN** the check inspects the provisioned target after provisioning
- **THEN** every provisioned skill and rule SHALL be present under `.claude/skills/` and `.claude/rules/` with the declared content, at the paths Claude Code's documented loaders read

#### Scenario: check runs without authentication or network

- **WHEN** the check executes in the build sandbox
- **THEN** it SHALL succeed with no Claude Code credentials set in the environment and no network access
