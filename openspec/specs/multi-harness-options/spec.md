# Multi-Harness Options Specification

## Purpose

Defines the per-harness workspace option namespaces (`workspace.claude.*`, `workspace.opencode.*`, `workspace.codex.*`, `workspace.piagent.*`, `workspace.hermes.*`) that provision rules, skills, and MCP server configuration for multiple agent harnesses from a single workspace definition, including each harness's native file layout, configuration rendering rules, and validation behavior.

## Requirements

### Requirement: per-harness option namespaces
The workspace module SHALL expose, for each of the harnesses `claude`, `opencode`, `codex`, `piagent`, and `hermes`, the options `workspace.<harness>.rules`, `workspace.<harness>.skills`, and `workspace.<harness>.mcpServers`. `rules` and `skills` SHALL be of type `attrsOf` file entry (the same submodule and string-coercion behavior as `workspace.bob.rules` / `workspace.bob.skills`); `mcpServers` SHALL be of type `attrsOf` MCP server submodule (the same submodule as `workspace.bob.mcpServers`). All six harness namespaces (including `bob`) SHALL accept the same entry shapes.

#### Scenario: options default to empty
- **WHEN** a workspace module sets none of the harness options
- **THEN** evaluation SHALL succeed with every `workspace.<harness>.rules`, `.skills`, and `.mcpServers` defaulting to `{}`

#### Scenario: entries are accepted with the same shapes as bob
- **WHEN** a workspace sets `workspace.claude.rules."r.md" = "# R\n"` and `workspace.hermes.mcpServers."s" = { command = "npx"; args = [ "-y" "x" ]; }`
- **THEN** evaluation SHALL succeed, accepting the plain-string file entry coercion and the MCP server submodule exactly as `workspace.bob.*` does

### Requirement: directory-mode rules provisioning
For harnesses whose rules convention is a directory (`claude` → `.claude/rules/`, `opencode` → `.opencode/rule/`), each rules entry SHALL be provisioned at `<rulesDir>/<attribute name>` in the target directory, with `text` entries written as files and `source` entries (file or directory) copied, identical in behavior to `workspace.bob.rules` under `.bob/rules/`. For OpenCode, every provisioned rule entry — whether declared under `workspace.opencode.rules` or fanned out from `workspace.agent.rules` — SHALL additionally be referenced by its target path in the `instructions` array of the generated `.opencode/opencode.json`, in sorted order, so that OpenCode loads it as an instruction file; `AGENTS.md` SHALL NOT be created or modified by the harness options.

#### Scenario: claude rule file provisioned
- **WHEN** a workspace sets `workspace.claude.rules."coding.md" = "# Coding rules\n"` and is provisioned
- **THEN** the target directory SHALL contain `.claude/rules/coding.md` with that content

#### Scenario: opencode rule with nested path provisioned
- **WHEN** a workspace sets `workspace.opencode.rules."team/notes.md" = { text = "…"; }` and is provisioned
- **THEN** the target directory SHALL contain `.opencode/rule/team/notes.md`

#### Scenario: rules participate in the workspace .gitignore
- **WHEN** a harness rules entry is provisioned and does not set `dontIgnore = true`
- **THEN** the provisioned path SHALL appear as a line in alice's dedicated ignore file (`.alice/.gitignore`), and SHALL NOT when `dontIgnore = true`

#### Scenario: opencode rule referenced from instructions
- **WHEN** a workspace sets `workspace.opencode.rules."team.md" = "…"` and is provisioned
- **THEN** the generated `.opencode/opencode.json` SHALL contain `.opencode/rule/team.md` in its `instructions` array

#### Scenario: agent-fanned opencode rule referenced from instructions
- **WHEN** a workspace sets `workspace.agent.rules."agent-rule.md" = "…"` with `workspace.harnesses = [ "opencode" ];` and is provisioned
- **THEN** the generated `.opencode/opencode.json` SHALL contain `.opencode/rule/agent-rule.md` in its `instructions` array

#### Scenario: AGENTS.md is left to the user
- **WHEN** OpenCode rules are provisioned
- **THEN** alice SHALL NOT create or modify an `AGENTS.md` in the target directory

### Requirement: skills provisioning
For every harness, each `workspace.<harness>.skills` entry SHALL be provisioned at the harness's skills directory prefixed by the attribute name: `claude` → `.claude/skills/`, `opencode` → `.opencode/skills/`, `codex` → `.codex/skills/`, `piagent` → `.pi/skills/`, `hermes` → `.hermes/skills/`. Directory `source` entries SHALL be copied recursively so that a skill directory containing `SKILL.md` provisions correctly.

#### Scenario: skill directory copied for claude
- **WHEN** a workspace sets `workspace.claude.skills."my-skill".source` to a directory containing `SKILL.md` and is provisioned
- **THEN** the target directory SHALL contain `.claude/skills/my-skill/SKILL.md`

#### Scenario: inline skill text written for piagent
- **WHEN** a workspace sets `workspace.piagent.skills."helper.md" = "…"` and is provisioned
- **THEN** the target directory SHALL contain `.pi/skills/helper.md` with that content

### Requirement: MCP server configuration rendering
Each harness's `mcpServers` SHALL be rendered into that harness's native MCP configuration file, written only when there is something to render (see the OpenCode exception below). A server entry with `url` set SHALL be rendered in the harness's HTTP form; an entry with `command` set SHALL be rendered in its stdio form. The renderings SHALL be:

| Harness | File | stdio entry | HTTP entry |
|---|---|---|---|
| claude | `.mcp.json` | JSON object with `command`, `args`, `env` | JSON object with `type = "http"`, `url`, `headers` |
| opencode | `.opencode/opencode.json` | JSON object with `type = "local"`, `command` as an argv array (`[ command ] ++ args`), `environment` | JSON object with `type = "remote"`, `url`, `headers` |
| codex | `.codex/config.toml` | TOML table `[mcp_servers.<name>]` with `command`, `args`, `env` | not supported (see validation requirement) |
| piagent | `.pi/mcp.json` | JSON object with `command`, `args`, `env` | JSON object with `url`, `headers` |
| hermes | `.hermes/mcp-servers.yaml` | YAML mapping under `mcp_servers` with `command`, `args`, `env` | YAML mapping under `mcp_servers` with `url`, `headers` |

The JSON files for claude and piagent SHALL be documents keyed at `mcpServers`. OpenCode's `.opencode/opencode.json` SHALL be a document keyed at `mcp` — the key real OpenCode reads — additionally carrying a `$schema` key and, when rules are declared, the `instructions` array (see the directory-mode rules requirement); it SHALL be written when MCP servers or rules are declared for OpenCode, and SHALL be the only OpenCode config file created by the harness options (a user-authored root `opencode.json` is never created, modified, or claimed by alice). Fields that are empty or null SHALL be omitted from the rendered entry. The rendering of `workspace.bob.mcpServers` into `.bob/mcp.json` SHALL remain unchanged.

#### Scenario: claude stdio server rendered to .mcp.json
- **WHEN** a workspace sets `workspace.claude.mcpServers."fs" = { command = "npx"; args = [ "-y" "server-fs" ]; }` and is provisioned
- **THEN** the root `.mcp.json` SHALL contain an `mcpServers.fs` entry with `command = "npx"` and the given args

#### Scenario: opencode stdio server rendered with command array
- **WHEN** a workspace sets `workspace.opencode.mcpServers."fs" = { command = "npx"; args = [ "-y" "server-fs" ]; }` and is provisioned
- **THEN** `.opencode/opencode.json` SHALL contain an `mcp.fs` entry with `type = "local"` and `command = [ "npx" "-y" "server-fs" ]`

#### Scenario: opencode document carries $schema and the mcp key
- **WHEN** a workspace sets `workspace.opencode.mcpServers` and is provisioned
- **THEN** `.opencode/opencode.json` SHALL be a JSON document whose top-level keys are exactly `$schema` and `mcp` (plus `instructions` when rules are declared), with no `mcpServers` key, and no root `opencode.json` SHALL be created

#### Scenario: opencode config written for rules without servers
- **WHEN** a workspace sets `workspace.opencode.rules` (or agent rules fanned out to OpenCode) and no OpenCode MCP servers, and is provisioned
- **THEN** `.opencode/opencode.json` SHALL exist with an `instructions` array and no `mcp` key

#### Scenario: codex stdio server rendered as TOML table
- **WHEN** a workspace sets `workspace.codex.mcpServers."fs" = { command = "npx"; args = [ "-y" "server-fs" ]; }` and is provisioned
- **THEN** `.codex/config.toml` SHALL contain an `[mcp_servers.fs]` table with the command and args

#### Scenario: piagent and hermes servers rendered
- **WHEN** a workspace sets one stdio server each under `workspace.piagent.mcpServers` and `workspace.hermes.mcpServers` and is provisioned
- **THEN** `.pi/mcp.json` SHALL contain the server under `mcpServers`, and `.hermes/mcp-servers.yaml` SHALL contain the server under `mcp_servers`

#### Scenario: MCP config file omitted when option is empty
- **WHEN** a workspace sets no `workspace.<harness>.mcpServers` entries for a harness
- **THEN** that harness's MCP configuration file SHALL NOT be created by the harness options, except that OpenCode's `.opencode/opencode.json` SHALL still be created when rules are declared (per the directory-mode rules requirement)

### Requirement: Hermes MCP fragment merge notice
The `.hermes/mcp-servers.yaml` file generated from `workspace.hermes.mcpServers` SHALL begin with comment lines stating that Hermes does not discover project-level MCP configuration automatically and that the fragment must be merged into the user-level `~/.hermes/config.yaml` under `mcp_servers`.

#### Scenario: fragment carries merge instructions
- **WHEN** `workspace.hermes.mcpServers` is non-empty and provisioned
- **THEN** `.hermes/mcp-servers.yaml` SHALL contain the merge notice comment and a valid `mcp_servers` mapping

### Requirement: MCP entry validation
For the `claude`, `opencode`, `codex`, `piagent`, and `hermes` namespaces, MCP server entries SHALL be validated at evaluation time:

- An entry with both `url` and `command` set SHALL fail evaluation with an error naming the entry.
- An entry with neither `url` nor `command` set SHALL fail evaluation with an error naming the entry.
- An entry with a non-empty `alwaysAllow` SHALL fail evaluation with an error stating that `alwaysAllow` is only supported by `workspace.bob.mcpServers`.
- An HTTP (`url`) entry under `workspace.codex.mcpServers` SHALL fail evaluation with an error stating that the Codex TOML configuration supports stdio servers only.

#### Scenario: both url and command rejected
- **WHEN** `workspace.claude.mcpServers."x"` sets both `url` and `command`
- **THEN** Nix evaluation SHALL fail with an error naming `workspace.claude.mcpServers."x"`

#### Scenario: alwaysAllow rejected outside bob
- **WHEN** `workspace.opencode.mcpServers."x"` sets `alwaysAllow = [ "search" ]`
- **THEN** Nix evaluation SHALL fail with an error identifying `alwaysAllow` as bob-only

#### Scenario: HTTP server rejected for codex
- **WHEN** `workspace.codex.mcpServers."x"` sets `url = "https://mcp.example.com/"`
- **THEN** Nix evaluation SHALL fail with an error stating that Codex supports stdio MCP servers only

### Requirement: bob namespace compatibility
This change SHALL NOT alter the option names, types, defaults, or rendered output of `workspace.bob.rules`, `workspace.bob.skills`, or `workspace.bob.mcpServers`. A workspace that uses only `workspace.file`, `workspace.bob.*`, and `workspace.packages` SHALL provision an identical file tree to the pre-change engine.

#### Scenario: bob-only workspace output is unchanged
- **WHEN** the existing `sample-workspace` and `extended-workspace` examples are built and provisioned after this change
- **THEN** their output trees SHALL match the pre-change output trees, and the existing `sample-workspace-output` and `extended-workspace-output` checks SHALL pass unmodified

### Requirement: multi-harness validation checks
`flake.nix` SHALL contain checks validating the harness option behavior: `multi-harness-provisions-files` (a workspace exercising all five new namespaces provisions every expected target with expected content, including AGENTS.md marker ordering and all MCP config formats), `codex-http-mcp-rejected`, `harness-always-allow-rejected`, and `duplicate-target-rejected` (each asserting that the corresponding invalid configuration fails evaluation).

#### Scenario: provisioning check passes
- **WHEN** `nix flake check` runs
- **THEN** `multi-harness-provisions-files` SHALL pass, asserting files under `.claude/`, `.opencode/`, `.codex/`, `.pi/`, `.hermes/`, root `AGENTS.md`, root `.hermes.md`, `.mcp.json`, `.opencode/opencode.json`, and the Hermes YAML fragment

#### Scenario: rejection checks pass
- **WHEN** `nix flake check` runs
- **THEN** `codex-http-mcp-rejected`, `harness-always-allow-rejected`, and `duplicate-target-rejected` SHALL pass

### Requirement: examples and starter template demonstrate harness options
The `sample-workspace` example SHALL include at least one rules entry, one skills entry, and one MCP server entry across the new harness namespaces, and the `alice init` starter template SHALL document the new namespaces as commented-out examples.

#### Scenario: sample workspace exercises harness options
- **WHEN** the `sample-workspace` example is provisioned
- **THEN** its output SHALL include files provisioned by at least one non-bob harness namespace

#### Scenario: alice init template mentions harness namespaces
- **WHEN** `alice init` is run
- **THEN** the generated `.alice/workspace.nix` SHALL contain commented-out example lines referencing at least one non-bob harness option namespace

### Requirement: unsupported asset kinds are skipped with a warning
Each harness record in the engine's layout table SHALL declare, per asset kind, whether the harness natively supports that kind (`supports.rules`). `bob`, `claude`, and `opencode` SHALL declare rules support and provision rules unchanged; `codex`, `piagent`, and `hermes` SHALL declare no rules support. A workspace declaring rules for a harness without rules support — under that harness's own `workspace.<harness>.rules` option or fanned out from `workspace.agent.rules` via `workspace.harnesses` — SHALL evaluate successfully, SHALL NOT have those rules provisioned, SHALL NOT have the former concatenated target files (`AGENTS.md`, `.hermes.md`) written, and the provisioning script SHALL print a warning naming the harness, the asset kind, the declaring option, and the skipped entries. Every other declared asset for that harness (skills, MCP servers, packages, files) SHALL be provisioned normally.

#### Scenario: codex rules are skipped with a warning
- **WHEN** a workspace sets `workspace.codex.rules."a.md" = "A";` alongside `workspace.codex.skills` and `workspace.codex.mcpServers` entries, and is provisioned
- **THEN** no `AGENTS.md` SHALL be written, a warning naming Codex, the rules option, and `a.md` SHALL be printed, and the skills and MCP server entries SHALL be provisioned normally

#### Scenario: hermes rules are skipped with a warning
- **WHEN** a workspace sets `workspace.hermes.rules."main.md" = "…";` and is provisioned
- **THEN** no `.hermes.md` SHALL be written and a warning naming Hermes and the skipped entry SHALL be printed

#### Scenario: agent rules skip unsupported harnesses
- **WHEN** a workspace sets `workspace.agent.rules."r.md" = "…";` and `workspace.harnesses = [ "bob" "codex" ];` and is provisioned
- **THEN** the rule SHALL deploy at `.bob/rules/r.md`, a warning naming Codex and the agent-rules fan-out SHALL be printed, and evaluation SHALL succeed

#### Scenario: the warning appears in dry-run output
- **WHEN** a workspace with skipped rules is provisioned with `--dry-run`
- **THEN** the skip warning SHALL be printed and nothing SHALL be written

#### Scenario: previously deployed concatenated files are reconciled away
- **WHEN** a target directory contains an alice-recorded `AGENTS.md` from a prior concatenated deployment and the workspace is switched with this version
- **THEN** reconciliation SHALL remove the recorded file as an orphan

#### Scenario: rules declarations for unsupported harnesses still evaluate
- **WHEN** a workspace sets `workspace.codex.rules."a.md" = "A";` and evaluates
- **THEN** evaluation SHALL succeed (the option remains accepted for compatibility)

### Requirement: duplicate provisioning targets fail evaluation
When two or more declared sources — `workspace.file` entries, any harness rules or skills entries, or generated MCP configuration files — resolve to the same target path, evaluation SHALL fail with an error naming the target path and the conflicting option paths.

#### Scenario: workspace file collides with harness rules
- **WHEN** a workspace sets both `workspace.file.".bob/rules/x.md"` and `workspace.bob.rules."x.md" = "…"`
- **THEN** Nix evaluation SHALL fail with an error naming `.bob/rules/x.md` and both conflicting option paths

#### Scenario: distinct targets do not conflict
- **WHEN** a workspace sets harness options whose targets are all distinct (for example claude rules and codex skills alongside a codex MCP server)
- **THEN** evaluation SHALL succeed
