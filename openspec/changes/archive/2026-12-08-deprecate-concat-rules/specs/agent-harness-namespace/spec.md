## MODIFIED Requirements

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
