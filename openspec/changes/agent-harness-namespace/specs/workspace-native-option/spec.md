## MODIFIED Requirements

### Requirement: non-native mode blocks source file entries
When `workspace.native = false`, the engine SHALL reject any `workspace.file` entry, any `workspace.<harness>.rules` or `workspace.<harness>.skills` entry for every harness namespace (`bob`, `claude`, `opencode`, `codex`, `piagent`, `hermes`), and any `workspace.agent.rules` or `workspace.agent.skills` entry, whose `source` attribute is non-null, at Nix evaluation time.

#### Scenario: file entry with source set and native = false
- **WHEN** `workspace.native = false` and any file/rules/skills entry has `source` set to a non-null path
- **THEN** Nix evaluation SHALL fail with an assertion error identifying the offending key and option path

#### Scenario: file entry with text only and native = false
- **WHEN** `workspace.native = false` and all file/rules/skills entries use `text` only
- **THEN** evaluation SHALL succeed without error

#### Scenario: harness skill entry with source set and native = false
- **WHEN** `workspace.native = false` and a `workspace.claude.skills."my-skill"` entry has `source` set to a non-null path
- **THEN** Nix evaluation SHALL fail with an assertion error identifying `workspace.claude.skills."my-skill"` as incompatible with non-native mode

#### Scenario: agent skill entry with source set and native = false
- **WHEN** `workspace.native = false` and a `workspace.agent.skills."my-skill"` entry has `source` set to a non-null path (including a bare-path entry)
- **THEN** Nix evaluation SHALL fail with an assertion error identifying `workspace.agent.skills."my-skill"` as incompatible with non-native mode

### Requirement: non-native mode blocks Nix-store MCP commands
When `workspace.native = false`, the engine SHALL reject, at Nix evaluation time, any MCP server declared under any harness namespace's `mcpServers` option (`workspace.bob.mcpServers`, `workspace.claude.mcpServers`, `workspace.opencode.mcpServers`, `workspace.codex.mcpServers`, `workspace.piagent.mcpServers`, `workspace.hermes.mcpServers`) or under `workspace.agent.mcpServers`, whose `command` string begins with `/nix/store/`.

#### Scenario: stdio MCP server with store-path command and native = false
- **WHEN** `workspace.native = false` and an MCP server has `command` starting with `/nix/store/`
- **THEN** Nix evaluation SHALL fail with an assertion error identifying the offending server name

#### Scenario: HTTP MCP server with native = false
- **WHEN** `workspace.native = false` and an MCP server has `url` or `type` set (HTTP-based, no `command`)
- **THEN** evaluation SHALL succeed without error

#### Scenario: stdio MCP server with non-store command and native = false
- **WHEN** `workspace.native = false` and an MCP server has `command` that does not start with `/nix/store/`
- **THEN** evaluation SHALL succeed (the command is treated as a potential host binary and verified at provision time)

#### Scenario: harness MCP server with store-path command and native = false
- **WHEN** `workspace.native = false` and a server under `workspace.codex.mcpServers` has `command` starting with `/nix/store/`
- **THEN** Nix evaluation SHALL fail with an assertion error identifying the offending server name and option path

#### Scenario: agent MCP server with store-path command and native = false
- **WHEN** `workspace.native = false` and a server under `workspace.agent.mcpServers` has `command` starting with `/nix/store/`
- **THEN** Nix evaluation SHALL fail with an assertion error identifying the offending server name and option path
