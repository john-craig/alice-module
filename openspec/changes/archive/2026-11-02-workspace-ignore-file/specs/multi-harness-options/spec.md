## MODIFIED Requirements

### Requirement: directory-mode rules provisioning
For harnesses whose rules convention is a directory (`claude` → `.claude/rules/`, `opencode` → `.opencode/rule/`), each rules entry SHALL be provisioned at `<rulesDir>/<attribute name>` in the target directory, with `text` entries written as files and `source` entries (file or directory) copied, identical in behavior to `workspace.bob.rules` under `.bob/rules/`.

#### Scenario: claude rule file provisioned
- **WHEN** a workspace sets `workspace.claude.rules."coding.md" = "# Coding rules\n"` and is provisioned
- **THEN** the target directory SHALL contain `.claude/rules/coding.md` with that content

#### Scenario: opencode rule with nested path provisioned
- **WHEN** a workspace sets `workspace.opencode.rules."team/notes.md" = { text = "…"; }` and is provisioned
- **THEN** the target directory SHALL contain `.opencode/rule/team/notes.md`

#### Scenario: rules participate in the workspace .gitignore
- **WHEN** a harness rules entry is provisioned and does not set `dontIgnore = true`
- **THEN** the provisioned path SHALL appear as a line in alice's dedicated ignore file (`.alice/.gitignore`), and SHALL NOT when `dontIgnore = true`

### Requirement: concatenated single-file rules
For harnesses whose instructions convention is a single file (`codex` and `piagent` → root `AGENTS.md`; `hermes` → root `.hermes.md`), rules entries SHALL be fragments concatenated into that one generated file:

- Fragments from all harness namespaces targeting the same file SHALL be concatenated in sorted harness namespace order, then sorted attribute name order within each namespace.
- Each fragment SHALL be preceded by a marker line of the form `<!-- alice-workspace: workspace.<harness>.rules."<key>" -->` and fragments SHALL be separated by a blank line.
- A fragment's content SHALL come from its `text`, or from reading its `source` at evaluation time; a `source` that is not a file SHALL fail evaluation.
- The generated file SHALL be listed in alice's dedicated ignore file (`.alice/.gitignore`) only when every contributing fragment has `dontIgnore = false`; if any fragment sets `dontIgnore = true`, the file SHALL NOT be ignored.

#### Scenario: codex fragments concatenate into AGENTS.md
- **WHEN** a workspace sets `workspace.codex.rules."b.md" = "B"` and `workspace.codex.rules."a.md" = "A"` and is provisioned
- **THEN** the root `AGENTS.md` SHALL contain the fragment for `"a.md"` before the fragment for `"b.md"`, each preceded by its `<!-- alice-workspace: … -->` marker

#### Scenario: codex and piagent fragments share AGENTS.md deterministically
- **WHEN** a workspace sets both `workspace.codex.rules` and `workspace.piagent.rules` entries and is provisioned
- **THEN** the root `AGENTS.md` SHALL contain all codex fragments before all piagent fragments

#### Scenario: hermes rules concatenate into .hermes.md
- **WHEN** a workspace sets `workspace.hermes.rules."main.md" = "…"` and is provisioned
- **THEN** the target directory SHALL contain a root `.hermes.md` holding that fragment with its marker

#### Scenario: any fragment opts out of gitignore
- **WHEN** `AGENTS.md` is generated from fragments and at least one fragment sets `dontIgnore = true`
- **THEN** `AGENTS.md` SHALL NOT appear as a line in alice's dedicated ignore file (`.alice/.gitignore`)
