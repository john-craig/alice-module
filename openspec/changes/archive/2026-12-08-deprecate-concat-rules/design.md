# Design: deprecate-concat-rules

## Context

The harness layout table (`modules/workspaces.nix`, `harnesses` at ~line 242)
gives every harness a `rulesMode`:

- `directory` — bob (`.bob/rules/`), claude (`.claude/rules/`), opencode
  (`.opencode/rule/` + `instructions` references): each rules entry deploys
  as its own file.
- `concat` — codex and piagent (`AGENTS.md`), hermes (`.hermes.md`): rule
  fragments from every selected concat harness sharing a target are joined
  into one file, each fragment preceded by an
  `<!-- alice-workspace: workspace.<harness>.rules."<key>" -->` marker, in
  sorted harness order (codex before piagent).

The concat pipeline lives in `assembleFiles` (`concatHarnessNames`,
`concatTargets`, `concatClaims`, `fragmentText`/`chomp`, `concatEntries`)
plus the `agentConcatCheck` throw that rejects agent-rules fan-out to concat
harnesses. The provisioning script (`buildProvisionDrv` →
`writeShellApplication`) already defines `warn()` (stderr, `alice:` prefix)
used for runtime notices.

Engine asset kinds today are `rules`, `skills`, and `mcpServers`. Modes and
commands have no engine fan-out — downstream wrappers (e.g. nixpkgs-alice's
propel modules) write them via `workspace.file` — so nothing else needs the
capability check yet.

## Goals / Non-Goals

Goals:

- Remove the concat rules mode and all of its machinery.
- Per-asset-kind capability declaration in the harness record.
- Skip-and-warn: rules for unsupported harnesses (direct or agent-fanned)
  are skipped with a clear provisioning warning; every other asset
  provisions normally.
- `AGENTS.md` / `.hermes.md` become user-owned; alice-recorded copies from
  prior deployments are reconciled away.
- Checks and documentation updated; directory-mode output byte-identical.

Non-goals:

- Removing the `rules` options of unsupported harness namespaces (kept
  accepted for compatibility; a follow-up change can remove them once
  consumers migrate).
- Changing non-native validation or `workspace.print` (both operate on
  declared configuration).
- Introducing modes/commands engine fan-out (the capability flag is shaped
  for it, but nothing declares those kinds yet).
- Touching the opencode `instructions` mechanism or any renderer.

## Decisions

### D1: capability flag instead of a third rulesMode value

The harness record gains `supports.rules` (bool) — the seed of a
`supports` attribute set keyed by asset kind — instead of adding
`rulesMode = "unsupported"`. Rationale: the request explicitly extends the
principle to modes, commands, etc.; an attrset generalizes without
overloading `rulesMode` semantics. `rulesMode`/`rulesTarget` remain only on
supported records (`"directory"`); unsupported records carry neither, and
every `h.rulesMode` read becomes a `h.supports.rules` read. Alternatives
rejected: a `"unsupported"` enum value (invites string-typing every future
kind into one field), or inferring support from `rulesTarget == null`
(implicit, error-prone).

### D2: provision-time warning via the script's `warn()`

Warnings are rendered into the provisioning script right after the `warn()`
definition, so they print on every invocation — normal provision,
`--dry-run`, and `--clean-only` — next to the output that shows the skip
happening. Alternatives rejected: eval-time `lib.warn` (trace visibility
depends on the Nix version and `--print-traces`-style settings, and the
message appears at build time, far from the provisioning output), and an
eval-time throw (breaks the requirement that other assets provision
normally, and would hard-fail existing workspace configs).

Warning shape (one line per harness × source):

```
alice: workspace 'my-ws': Codex does not support rules; skipping 2 rule(s) from workspace.codex.rules (a.md, b.md)
alice: workspace 'my-ws': Codex does not support rules; skipping 1 agent rule(s) fanned out via workspace.harnesses (x.md)
```

### D3: direct declarations stay accepted (deprecation), not eval errors

`workspace.codex.rules` remains a declared, typed option so existing
workspace files keep evaluating; entries are skipped with the warning.
Hard-erroring would break every current consumer for a behavior the user
asked to deprecate gracefully. The option description states the behavior;
removal can be a follow-up change. This mirrors the user requirement: warn,
provision the rest.

### D4: non-native validation and print unchanged

`mkNonNativeChecks` still validates every declared rules entry (a
`source`-based codex rule still fails non-native evaluation even though it
would be skipped) — declarations are validated uniformly, without
capability special-casing. `workspace-print` still serializes declared
rules for unsupported harnesses: it dumps configuration, and the
provisioning warning is the authoritative skip signal.

### D5: migration path for AGENTS.md content

Codex, Pi, and Hermes read `AGENTS.md`/`.hermes.md` natively; users who
want standing instructions there declare the file once —
`workspace.file."AGENTS.md".text = "…"` — which is deterministic,
single-sourced, reviewed like code, and participates in the existing
duplicate-target detection. This is strictly more reproducible than
fragment concatenation.

## Risks / Mitigations

- **Users depending on generated AGENTS.md/.hermes.md** — the warning names
  the harness and every skipped entry; README documents the
  `workspace.file` migration; previously deployed files are alice-recorded
  in `workspace.lock`, so reconciliation removes them on the next switch
  (covered by a check).
- **Scenario-header constraints in MODIFIED deltas** (clinotes l9: MODIFIED
  requirements must keep existing scenario headers) — confirmed in
  practice: dropping the "workspace file collides with concatenated rules"
  scenario from the duplicate-target requirement failed strict validation,
  so that requirement is REMOVED and its surviving semantics re-ADDED under
  the new name "duplicate provisioning targets fail evaluation" (house
  precedent: the 2026-10-21 installer-step-prompts change).
- **Output regressions for directory-mode harnesses** — no renderer or
  target changes; the byte-identity checks for bob/claude/opencode stay
  green.

## Migration Plan

- Engine change lands with reworked checks; the repo's own workspace
  declares no concat rules, so `alice switch` in the repository root should
  regenerate identical derived state (new store paths, same content) —
  verified as a task.
- The mirror and downstream nixpkgs-alice consume the change via the normal
  sync cadence; no nixpkgs-alice wrapper writes engine rules for
  codex/piagent/hermes today (their propel commands/modes writes are
  `workspace.file`-based and unaffected).
