## MODIFIED Requirements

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
