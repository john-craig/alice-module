# Design — opencode-harness-support

## Context

The `agent-harness-namespace` change (archived 2026-11-05) landed the generic
machinery this change rides on: `modules/harnesses/` as the harness-module
home, the `workspace.harnesses` enum derived from `attrNames harnessModules`,
agent-namespace fan-out, `alice switch --harness`, the `packages.bob` npm
packaging pattern, and the `bob-registration` check shape. Only `bob` is in
`harnessModules` today; `opencode` is one of five inline harness definitions
in `modules/workspaces.nix` (rules `.opencode/rule/`, skills
`.opencode/skills/`, `opencode.json`, renderer `opencode`).

What the machinery never verified is whether OpenCode actually *reads* what
alice renders for it. Probes against the real CLI show it does not:

### Empirical findings (probes under `/tmp/opencode/oc-probe/` and a sandboxed `nix-build` probe)

- **Config discovery.** OpenCode reads `./opencode.json`, `./opencode.jsonc`,
  and `.opencode/opencode.json`, walking up from the cwd; global config at
  `~/.config/opencode/opencode.json[c]`. Configs deep-merge; unknown
  top-level keys are dropped by `debug config`. Verified against the real
  CLI: a config at `.opencode/opencode.json` is read by `mcp list`,
  `debug config`, and `debug skill`, and it deep-merges with a user-authored
  root `opencode.json` (both files' servers appear) — so alice's generated
  config can live under `.opencode/` while the root file stays the user's
  own.
- **MCP key.** MCP servers live under the top-level `mcp` key — confirmed by
  the live schema at <https://opencode.ai/config.json> (has `mcp` and
  `instructions`, no `mcpServers`), by `opencode mcp add` round-trips, and by
  `mcp list` behavior. Alice's current `{ mcpServers = … }` document is
  silently ignored: `mcp list` reports "No MCP servers configured". The
  per-server shapes alice renders are already exactly right —
  `mcp add` writes byte-identical stdio (`type = "local"`, argv `command`,
  `environment`, omitted when empty) and remote (`type = "remote"`, `url`,
  `headers`) entries.
- **Rules.** There is no `.opencode/rule/` convention in any OpenCode
  version (string probes of both the 1.19.5 and v2.1.1 binaries; the
  docs at opencode.ai/docs/rules). Rules are `AGENTS.md` (auto-discovered,
  user/team-owned) plus the `instructions` array in `opencode.json`
  (relative paths and globs, combined with AGENTS.md). Alice's rules
  deployment is currently a silent no-op.
- **Skills.** `.opencode/skills/<name>/SKILL.md` is correct —
  `opencode debug skill` lists project skills found there as JSON
  (`name`, `description`, `location`, `content`).
- **Inspection surface (1.19.5, all offline, no auth).**
  `opencode mcp list` reads the project config and prints every server with
  a connection status — offline, servers are listed with `failed` status and
  the command still exits 0 (DNS failure and spawn failure both degrade to
  `failed`, not to an error). `opencode debug skill` prints the skill list
  as JSON. `opencode debug config` prints the resolved merged config as
  JSON, but **redacts header values** (`"Authorization": "***"`) — asserts
  must target names, commands, and URLs, not header values. `opencode mcp
  add <name> [--env K=V] [--header K=V] -- <cmd> <args…>` writes the
  **global** `~/.config/opencode/opencode.jsonc` (no project-directory
  flag). OpenCode writes state under `~/.local/state/opencode/locks/`, so
  every invocation needs a writable scratch HOME (like Bob).
- **Version landscape.** npm `opencode-ai` `latest` is **1.19.5** (MIT).
  OpenCode v2 (anomalyco/opencode; nixpkgs carries 2.2.5 built from source)
  is not published to npm, and its CLI differs: it is service-dependent
  (`mcp list`/`debug config` spawn or connect to a managed background
  service) and has no `debug skill`. The 1.19.5 CLI is self-contained and
  in-process — which is what a network-less sandbox check needs. The config
  contract (`mcp`, `instructions`, skills layout) is shared: the live v2-era
  schema matches what 1.19.5's own tooling writes and reads, and this
  repository's own `.alice/workspace.nix` already hand-writes an `mcp`-keyed
  `.opencode/opencode.json` via `workspace.file`.
- **Packaging hazard.** The npm platform binary (`opencode-linux-x64` 1.19.5)
  is a Bun-compiled ELF linking only glibc (libc, pthread, dl, m). stdenv's
  fixup mutations — autoPatchelfHook's interpreter rewrite, `strip -S -p`,
  and RPATH shrinking — **each silently corrupt the embedded payload**:
  the binary degrades to a bogus `1.4.4` fallback launcher that fails every
  subcommand with `error: Script not found`. The unmodified file works from
  any location. A sandboxed probe
  (`nix-build` of a `runCommand` running `--version`, `mcp list`,
  `debug skill`, `debug config`, and an `mcp add` round-trip, all offline
  with a scratch HOME) passes with the unmodified-binary approach below.

## Goals / Non-Goals

**Goals**

- OpenCode becomes a first-class `workspace.harnesses` / `--harness` target
  through harness-module extraction, with no new engine mechanics.
- `.opencode/opencode.json` as rendered by alice is a document real OpenCode
  reads: `mcp` key, `$schema`, `instructions` referencing deployed rules —
  always placed inside the alice-managed `.opencode/` tree, never at the
  target root.
- A real-CLI registration check proves it, offline, in the sandbox.

**Non-Goals**

- No changes to bob/claude/codex/piagent/hermes rendering (byte-identical),
  to the agent fan-out machinery, to print output, or to non-native
  validation.
- No `AGENTS.md` generation or ownership (user/team-owned convention; also
  a concat-mode surface the agent namespace explicitly does not support).
- No OpenCode v2 packaging (not on npm; service-dependent CLI), no building
  from source (nixpkgs already does that for consumers who want it).
- No new user-facing options: `instructions` is derived, not declarable.

## Decisions

### D1 — Pin npm `opencode-linux-x64` 1.19.5

Same pattern as `packages.bob`: an integrity-pinned registry tarball. The
main `opencode-ai` package is only a stub plus a postinstall that copies the
platform binary; the platform package is the artifact, so we fetch it
directly and skip the wrapper entirely. Alternatives considered: GitHub
release assets for v2 (equally fetchable, but the v2 CLI's background-service
dependency makes sandbox checks fragile, and v2 is not what npm installs);
nixpkgs' `opencode` (source build with bun — heavy, and unpinned from this
flake's perspective). The engine targets the config contract shared by v1
and v2 (live schema), so pinning the v1 CLI for verification does not
diverge from what v2 users run.

### D2 — `.opencode/opencode.json` document shape and placement

The generated config always lives at `.opencode/opencode.json` — one of
OpenCode's verified project-config locations — not at the target root:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "instructions": [ ".opencode/rule/agent-rule.md", ".opencode/rule/namespaced-rule.md" ],
  "mcp": { "…": "rendered per-server entries, unchanged shapes" }
}
```

- Placement rationale: everything alice generates for OpenCode stays inside
  the `.opencode/` tree it already manages (alongside `rule/` and `skills/`);
  a user-authored root `opencode.json` remains entirely the user's (verified
  to deep-merge, so both coexist); and the harness options never create or
  claim a root-level file.
- `$schema` always present (matches OpenCode's own `mcp add` output; helps
  editors).
- `instructions` = sorted target paths of the OpenCode-effective rules
  (own `workspace.opencode.rules` ∪ agent-fanned); present iff non-empty.
- `mcp` present iff effective servers non-empty; per-server rendering
  unchanged.
- Written iff `instructions` or `mcp` would be present; compact
  `builtins.toJSON` like the other JSON harnesses.
- Only schema-valid top-level keys are written (unknown keys are dropped or
  rejected by OpenCode).

### D3 — Rules stay directory-deployed at `.opencode/rule/`, wired via `instructions`

Alternatives considered: concatenating into `AGENTS.md` (rejected — it is
the user/team-owned convention the docs say to commit; owning it would
clobber team content, and concat-mode harnesses cannot take agent-fanned
rules per the existing `agentConcat` guard); teaching alice to write
`AGENTS.md` fragments with markers like the codex/hermes concat mode (same
objection). Keeping the per-rule file entries preserves the whole lifecycle
for free (lock, ignore, cleanup, GC roots, `utils.repo` bare paths) and the
`instructions` references make them loadable. `.opencode/rule/` remains
alice's namespaced deployment choice — OpenCode imposes no constraint on
where instruction files live.

### D4 — Per-harness config-document builder in the harness module

`renderMcpConfig` currently special-cases codex (TOML) and hermes (YAML)
and writes `{ mcpServers = rendered; }` for every other harness. The
`modules/harnesses/opencode.nix` module exports an optional
`renderConfigDoc` taking the effective servers and effective rules and
returning the file text (or null when nothing should be written); the
engine uses it when present and otherwise keeps today's default writer, so
bob/claude/pi output stays byte-identical. The opencode `mcpTarget` moves
from `opencode.json` to `.opencode/opencode.json`; its claim in
`assembleFiles` widens to fire when rules exist as well, and its origin
names both possible sources. Note the claim now guards a path this
repository itself uses via `workspace.file` (`.alice/workspace.nix`
provisions `.opencode/opencode.json` by hand) — the duplicate-target
detection is exactly what makes that coexistence safe to reason about:
opencode harness options and a hand-written `workspace.file` entry for the
same path fail evaluation naming both origins instead of silently
clobbering. Validation (`validateMcpServer`, url XOR command, no
`alwaysAllow`) is unchanged.

### D5 — Package: unmodified ELF + glibc-loader wrapper

```
install -Dm755 bin/opencode "$out/libexec/opencode/opencode"   # untouched
makeWrapper "${glibc}/lib64/ld-linux-x86-64.so.2" "$out/bin/opencode" \
  --add-flags "--library-path ${glibc}/lib" \
  --add-flags "$out/libexec/opencode/opencode"
```

with `dontStrip = true; dontPatchELF = true;` so no fixup hook rewrites the
binary. Invoking the loader directly bypasses the embedded `/lib64`
interpreter path without modifying the file. The platform tarball ships no
license file; `meta.license` is MIT per `opencode-ai`'s package metadata
(the LICENSE text can be fetched from the main `opencode-ai` tarball and
installed as documentation). No `unfree` marking needed, unlike bob.

### D6 — Registration check surface (`opencode-registration`)

Mirrors `bob-registration` (fixture `wsOpenCodeRegistration`, `mkEngine`,
`runCommand` with the workspace plus `self.packages.${system}.opencode` and
`python3`; scratch HOME; script never assigns `$out` until the end):

- **Fixture** — one skill via `workspace.opencode.skills` as a bare
  `utils.repo` path (reusing `checks/fixtures/skill-repo`), one via
  `workspace.agent.skills` + `workspace.harnesses = [ "opencode" ];`, one
  rule per syntax, a stdio server per syntax, and one remote server. The
  stdio fixture commands use `/bin/sh -c "exit 1"` — present in the sandbox,
  fails the MCP handshake instantly and deterministically (the server is
  still listed; `mcp list` exits 0).
- **`mcp list`** — assert every server name appears (status may be
  `failed`; that is expected offline and still proves registration).
- **`debug skill`** — parse the JSON; assert both skills appear with
  `location` under the provisioned `.opencode/skills/`.
- **`debug config`** — parse the JSON; assert `instructions` contains both
  rule paths and `mcp` holds both stdio entries with exact command arrays
  and `environment`, plus the remote `url`. Do not assert header values
  (redacted).
- **`mcp add` round-trip** — in the scratch HOME, `mcp add` a stdio server
  with `--env`; structurally compare the written
  `~/.config/opencode/opencode.jsonc` server entry against alice's rendered
  entry (OpenCode's own writer as ground truth, like Bob's round-trip).
- **File placement** — assert the generated config sits at
  `.opencode/opencode.json` and no root `opencode.json` exists.
- Rule file contents asserted by grep, as in the Bob check.

### D7 — Enum and CLI widen mechanically

Extracting `modules/harnesses/opencode.nix` into `harnessModules` widens the
`workspace.harnesses` enum automatically (`attrNames harnessModules` →
`[ "bob" "opencode" ]`); the lazy option-type check now lists both values.
`cmd_switch`'s `supported_harnesses=(bob)` becomes `(bob opencode)` and the
usage text updates. Nothing else in the CLI changes — the override plumbing
(`harnessesOverride`) is generic.

## Risks / Trade-offs

- [The `.opencode/opencode.json` shape and placement change breaks consumers of the old file] → The
  old file was ignored by real OpenCode (silent no-op), so no working
  integration can regress; the multi-harness check's assertions are updated
  in the same change to pin the new shape.
- [Pinned 1.19.5 drifts from v2 behavior] → The contract alice renders is
  pinned to the live schema, which v2 serves; the check's inspection surface
  is version-specific and documented in `docs/TESTING.md`, so a future
  version bump knows exactly what to re-verify.
- [`mcp list` exit semantics could change in future versions] → The check
  asserts names and exit code as observed today; the pinned inspection
  surface in TESTING.md records this contract for future bumps.
- [Bun-binary corruption is silent (wrong version string, `Script not
  found`)] → The package's version output is exercised by the registration
  check itself; a corrupted binary fails loudly there, and D5 documents the
  hazard for future maintainers.
- [`debug config` includes environment-derived fields (`username`)] →
  Assertions target only alice-written keys; observed to work in the
  network-less sandbox probe.

## Migration Plan

No migration action for alice users: workspaces that never used
`workspace.opencode.*` see no difference; workspaces that did get a working
`.opencode/opencode.json` for the first time (the old root `opencode.json`
was ignored by real OpenCode). A user-authored root `opencode.json`
continues to work and deep-merges with alice's file. Rollback is a revert —
the change is confined to the opencode harness path plus the CLI harness
list.

## Open Questions

- None — the inspection surface, document shape, and packaging approach are
  all empirically pinned (sandbox probe passing end to end).
