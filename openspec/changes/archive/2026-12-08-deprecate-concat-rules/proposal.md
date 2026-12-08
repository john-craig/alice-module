## Why

Every harness in the engine's layout table must currently take a position on
rules, and three harnesses have no native rules concept: Codex and Pi read a
single standing-instructions file (`AGENTS.md`), Hermes reads `.hermes.md`.
Instead of declining, the engine's "concat" mode fabricates support by
concatenating rule fragments from every selected concat-mode harness into
that shared file — each fragment behind an `<!-- alice-workspace: … -->`
marker, emitted in sorted harness order.

That fallback is unreproducible by construction: the content of `AGENTS.md`
depends on which harnesses happen to be selected (adding `piagent` to
`harnesses = [ "codex" ]` rewrites the file), fragments from unrelated
namespaces interleave in one artifact, and the shared target is a file the
user owns by convention — `AGENTS.md` is the standard instructions file every
harness reads. The mode is also a dead end for harness-neutral declarations:
`workspace.agent.rules` fan-out already throws when a target harness is
concat-mode (`agentConcatCheck`), so the agent namespace cannot reach these
harnesses at all.

Rules should only be created for harnesses that explicitly support them
(`bob`, `claude`, `opencode` — per-rule files in a native directory). When a
selected harness does not support an asset kind, the user should see a
warning and the remaining assets should provision normally.

## What Changes

- The harness layout record gains a per-asset-kind capability declaration
  (`supports.rules`); `codex`, `piagent`, and `hermes` set it to `false` and
  lose their `rulesMode`/`rulesTarget` entries; `bob`, `claude`, and
  `opencode` keep directory-mode rules unchanged.
- The concat rules machinery is deleted: `concatHarnessNames`,
  `concatTargets`, `concatClaims`, `fragmentText`/`chomp`, `concatEntries`,
  and the `agentConcatCheck` throw. Alice no longer writes `AGENTS.md` or
  `.hermes.md`.
- Rules declared for an unsupported harness — directly
  (`workspace.codex.rules`) or via agent fan-out (`workspace.harnesses`
  including `codex` with `workspace.agent.rules`) — are accepted for
  compatibility, skipped at provisioning time, and reported: the provisioning
  script prints a warning naming the harness, the asset kind, the declaring
  option, and the skipped entries. Everything else (skills, MCP servers,
  packages, files) provisions normally.
- The `rules` option description for unsupported harnesses is rewritten to
  state the skip-and-warn behavior (deprecation: options stay accepted; a
  follow-up change may remove them).
- Checks are reworked: concat assertions become skip-and-warn assertions
  (including `AGENTS.md`/`.hermes.md` absent, warning on stderr, orphan
  reconciliation of previously deployed concat files), and the
  agent-rules-to-concat-harness rejection check becomes an acceptance check.
- README and the engine's header comment table drop the concatenated-rules
  documentation and describe the capability model plus the migration path
  (declare `AGENTS.md` as a single `workspace.file` entry — deterministic and
  single-sourced — for harnesses that read it natively).

## Impact

- Specs: `multi-harness-options` loses the "concatenated single-file rules"
  requirement, gains an "unsupported asset kinds are skipped with a warning"
  requirement, and its duplicate-target requirement is re-specified (as
  "duplicate provisioning targets fail evaluation") without the
  concatenated-rules collision case; `agent-harness-namespace` extends the
  agent fan-out and harness-module-structure requirements with the
  capability declaration and skip behavior.
- Users with `codex`/`piagent`/`hermes` rules: provisioning now warns and
  skips instead of writing `AGENTS.md`/`.hermes.md`; those files become
  user-owned, and previously deployed alice-recorded copies are removed as
  orphans by reconciliation on the next switch.
- Directory-mode harnesses (`bob`, `claude`, `opencode`) are byte-identical
  in output; `workspace.print` still dumps declared options (including
  skipped rules) since it reflects configuration, not deployment.
- The mechanism is shaped per asset kind so future kinds (modes, commands,
  …) that gain engine fan-out inherit the same declare-support-or-warn rule;
  today `rules`, `skills`, and `mcpServers` are the only engine asset kinds,
  and `skills`/`mcpServers` are supported by every harness in the table.
