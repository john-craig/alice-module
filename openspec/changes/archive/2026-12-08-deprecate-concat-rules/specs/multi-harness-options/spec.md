## REMOVED Requirements

### Requirement: duplicate provisioning target detection
**Reason**: The requirement's source enumeration included concatenated rule files and its positive collision scenario exercised the concat mode this change removes; openspec MODIFIED blocks cannot drop scenarios, so the surviving behavior is re-specified under a new name below.
**Migration**: Detection semantics are unchanged under "duplicate provisioning targets fail evaluation" — same targets, same error shape, same option-path reporting. Only the concatenated-rules collision case is gone: a `workspace.file` entry at `AGENTS.md` no longer conflicts with codex rules, which are now skipped with a warning.

### Requirement: concatenated single-file rules
**Reason**: The concat fallback fabricated rules support for harnesses that have no native rules concept by interleaving fragments from every selected concat-mode harness into one shared file (`AGENTS.md` for codex and piagent, `.hermes.md` for hermes). The produced file depended on which harnesses were selected, mixed fragments from unrelated namespaces behind marker comments, and collided with the user-owned standing-instructions file — unreproducible by construction, and already unreachable for harness-neutral declarations (agent fan-out threw for concat targets).
**Migration**: `codex`, `piagent`, and `hermes` no longer support rules; their `workspace.<harness>.rules` options remain accepted but are skipped at provisioning time with a warning (see "unsupported asset kinds are skipped with a warning"). `AGENTS.md` and `.hermes.md` become user-owned files — declare the content as a single `workspace.file` entry for harnesses that read them natively. Previously deployed alice-recorded copies are removed as orphans by reconciliation on the next switch.

## ADDED Requirements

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

## ADDED Requirements

### Requirement: duplicate provisioning targets fail evaluation
When two or more declared sources — `workspace.file` entries, any harness rules or skills entries, or generated MCP configuration files — resolve to the same target path, evaluation SHALL fail with an error naming the target path and the conflicting option paths.

#### Scenario: workspace file collides with harness rules
- **WHEN** a workspace sets both `workspace.file.".bob/rules/x.md"` and `workspace.bob.rules."x.md" = "…"`
- **THEN** Nix evaluation SHALL fail with an error naming `.bob/rules/x.md` and both conflicting option paths

#### Scenario: distinct targets do not conflict
- **WHEN** a workspace sets harness options whose targets are all distinct (for example claude rules and codex skills alongside a codex MCP server)
- **THEN** evaluation SHALL succeed
