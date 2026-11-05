## MODIFIED Requirements

### Requirement: print output includes harness namespaces
The Nix expression written by `workspace-<name>-print` SHALL contain a section for each harness namespace — `bob`, `claude`, `opencode`, `codex`, `piagent`, and `hermes` — each with the same shape: `rules` and `skills` as serialised file entries and `mcpServers` as rendered server entries. The `bob` section's content SHALL remain unchanged from the pre-change format. Sections for harnesses with no configured options SHALL be present and empty. The expression SHALL additionally contain an `agent` section with the same shape (`rules`, `skills`, `mcpServers`) reflecting `workspace.agent.*`, and a `harnesses` section listing the effective `workspace.harnesses` value.

#### Scenario: print includes all harness sections
- **WHEN** a workspace declares entries under `workspace.claude.rules`, `workspace.codex.mcpServers`, and `workspace.hermes.skills`, and `workspace-<name>-print` is run
- **THEN** the written Nix expression SHALL contain `claude`, `codex`, and `hermes` sections reflecting those entries, alongside the existing `file`, `bob`, and `packages` fields

#### Scenario: unset harness options print as empty sections
- **WHEN** a workspace declares no harness options and `workspace-<name>-print` is run
- **THEN** the written Nix expression SHALL contain empty `claude`, `opencode`, `codex`, `piagent`, and `hermes` sections, and the `bob` section SHALL match the pre-change output for the same workspace

#### Scenario: print includes agent and harnesses sections
- **WHEN** a workspace declares `workspace.agent.skills` entries and `workspace.harnesses = [ "bob" ];`, and `workspace-<name>-print` is run
- **THEN** the written Nix expression SHALL contain an `agent` section reflecting those entries and a `harnesses` section listing `bob`
