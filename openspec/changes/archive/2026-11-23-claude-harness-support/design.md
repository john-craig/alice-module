# Design — claude-harness-support

## Context

The `agent-harness-namespace` change (archived 2026-11-05) landed the generic
machinery — `modules/harnesses/` as the harness-module home, the
`workspace.harnesses` enum derived from `attrNames harnessModules`,
agent-namespace fan-out, `alice switch --harness`, the npm packaging pattern,
and the registration-check shape — and `opencode-harness-support` (archived
2026-11-05) exercised the full extraction-to-check arc for a harness whose
rendering turned out to be wrong. Claude Code is one of four harnesses still
defined inline in `modules/workspaces.nix` (rules `.claude/rules/`, skills
`.claude/skills/`, root `.mcp.json`, renderer `claude`) and cannot be a
`workspace.harnesses` / `--harness` target at all.

Unlike OpenCode at the time of its extraction, Claude's rendering is already
native-correct. This change is therefore the pure-extraction variant of the
arc: widen the enum and CLI, package the real CLI, pin a registration check
against it — and change zero rendered bytes.

### Empirical findings (probes under `/tmp/opencode/claude-probe/` and a sandboxed `nix-build` probe)

- **Rules are native.** Claude Code loads every `.md` under `.claude/rules/`
  recursively at session start (documented at
  code.claude.com/docs/en/memory, same priority as `.claude/CLAUDE.md`);
  frontmatter is optional and `paths:`-scoped rules load on demand. No
  wiring mechanism is needed — unlike OpenCode's `instructions` array.
  Claude Code also reads `AGENTS.md` itself when no `CLAUDE.md` exists; both
  files stay user-owned and alice never touches either.
- **Skills are native.** `.claude/skills/<name>/SKILL.md` is Claude Code's
  project-skill layout (the Agent Skills standard); the command name
  defaults to the directory name, with frontmatter `name`/`description`
  optional. The shared `checks/fixtures/skill-repo` fixture (frontmatter
  `name: my-skill` matching its directory) is compatible, and a frontmatter-
  less skill deploys fine under its directory name.
- **MCP is native.** Claude Code reads a root `.mcp.json` keyed `mcpServers`;
  stdio entries are `command`/`args`/`env` ("an entry with no type is a
  stdio server"), remote entries `type = "http"` with `url` and `headers` —
  exactly alice's current claude renderer output. Verified by feeding an
  alice-shaped `.mcp.json` to the real CLI: `mcp list` and `mcp get` report
  every server with the exact rendered fields.
- **npm distribution.** `@anthropic-ai/claude-code` 2.1.318 is an
  `install.cjs` stub (~190 KB, engines node ≥ 22); the platform package
  `@anthropic-ai/claude-code-linux-x64` carries a single 323 MB
  Bun-compiled glibc ELF (NEEDED: librt, libc, libpthread, libdl, libm —
  all glibc) plus `LICENSE.md` — the same shape as `opencode-linux-x64`,
  so the l19 recipe applies. License: "© Anthropic PBC. All rights
  reserved." → **unfree** (bob precedent; the flake's nixpkgs imports
  already set `allowUnfree = true`).
- **Inspection surface (offline, no credentials, scratch HOME).**
  `claude --version` → `2.1.318 (Claude Code)`. `claude mcp list` exits 0
  and lists every `.mcp.json` server as `⏸ Pending approval` — in an
  untrusted folder, project servers are a configuration decision printed
  *without any connection attempt*, so the listing is deterministic
  offline. `claude mcp get <name>` prints the exact command/args/env
  (stdio) or URL and header names and values (http). `claude mcp add
  --scope project` writes `.mcp.json` in the project root — Claude Code's
  own writer as ground truth: its stdio entry carries an explicit
  `"type": "stdio"` (alice's typeless form is the documented stdio
  default; compare with the marker dropped) and its http entry matches
  alice's exactly. `mcp add`'s console output redacts header values
  (`[REDACTED]`), though the written file carries them. No
  non-authenticating skills or rules listing exists (verified against the
  command list; `/skills` is interactive-only) — the bob precedent
  applies: assert at canonical loader paths. `claude doctor` runs non-TTY
  and offline but its output is environment-dependent (install method,
  update channel, managed-settings fetch) — rejected for the check.
- **State and scratch HOME.** The CLI writes `~/.claude.json` and
  `~/.claude/backups/` during these commands, so the check needs a scratch
  HOME like bob's and opencode's. `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`
  (which also disables auto-updates) and `DISABLE_TELEMETRY=1` keep it
  quiet; `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, and
  `CLAUDE_CODE_OAUTH_TOKEN` are unset.
- **Sandbox probe passed.** `nix-build` of
  `/tmp/opencode/claude-probe/probe.nix` — the future package recipe
  (unmodified ELF + glibc-loader wrapper, `dontStrip`/`dontPatchELF`) plus
  the entire future check surface — passed in the network-less build
  sandbox: version output, `mcp list`, `mcp get` (stdio and http),
  filesystem skill/rule assertions, the `mcp add --scope project`
  round-trip with a python3 structural compare (stdio modulo the explicit
  type marker, http exact), and a byte-identity `cmp` of the installed ELF
  against the tarball's.

## Goals / Non-Goals

### Goals

- Claude Code becomes a first-class harness: `modules/harnesses/claude.nix`,
  `workspace.harnesses` accepts `claude`, `alice switch --harness claude`
  works.
- `packages.<system>.claude` builds the real CLI, and a
  `claude-registration` check pins alice's rendering against it — offline,
  no credentials.
- Rendered output for claude workspaces is byte-identical before and after
  the change.

### Non-Goals

- No rendering or contract changes of any kind (no `multi-harness-options`
  delta — claude's row there is already correct).
- No `CLAUDE.md` or `AGENTS.md` generation or management (user-owned;
  Claude Code reads `AGENTS.md` itself when no `CLAUDE.md` exists).
- No Claude Code `settings.json`, commands, agents, hooks, or output-styles
  provisioning.
- No aarch64 packaging (mirroring opencode's x86_64-linux-only gate; an
  aarch64 platform package exists upstream if ever needed).
- No version tracking or auto-updates of the pinned npm version.

## Decisions

### D1 — Pin `@anthropic-ai/claude-code-linux-x64` 2.1.318

Same pattern as opencode: `fetchurl` the platform tarball directly (150 MB),
ignoring the stub main package and its `install.cjs` postinstall. 2.1.318 is
the current npm latest; the `.claude/rules/`, `.claude/skills/`, and
`.mcp.json` contracts it reads are the documented current ones. The tarball
hash is pinned by the registry's SRI integrity.

### D2 — No config contract change

All three asset classes already land where real Claude Code reads them:
rules at `.claude/rules/` (loaded natively every session — no `instructions`
wiring), skills at `.claude/skills/<name>/SKILL.md` (native Agent Skills
layout), MCP in a root `.mcp.json` keyed `mcpServers` with typeless stdio
entries and `type = "http"` remote entries. The probe verified the real CLI
reads alice's exact shapes (`mcp list`/`mcp get` on an alice-shaped
`.mcp.json`). Consequently the extraction is byte-identical and no
`multi-harness-options` requirements change — the open question the
OpenCode arc answered with "wire rules via `instructions`" is answered here
with "wire nothing."

### D3 — Package recipe: unmodified ELF + glibc loader wrapper, unfree, x86_64-linux only

`install -Dm755 claude "$out/libexec/claude/claude"` plus a `makeWrapper`
invocation of the nixpkgs glibc loader with `--library-path ${glibc}/lib`,
with `dontStrip` and `dontPatchELF` (l19: stdenv's ELF fixups silently
corrupt Bun payloads). `LICENSE.md` ships in the same platform tarball
(unlike opencode, no second fetch is needed). `meta.license =
lib.licenses.unfree` ("© Anthropic PBC. All rights reserved."), platforms
and `mainProgram` set, exposed via `optionalAttrs (system == "x86_64-linux")`
exactly like `packages.opencode`.

### D4 — Registration check surface

- **Fixture** — `wsClaudeRegistration` mirroring `wsOpenCodeRegistration`:
  one directory-sourced skill via a bare `utils.repo` path (the shared
  skill-repo fixture), one agent-fanned inline-text skill (frontmatter-less —
  exercising claude's directory-name default), one rule per declaration
  syntax, one stdio server per syntax (`/bin/sh -c "exit 1"` — instant,
  deterministic), and one remote server; agent and namespaced servers merge
  into the single root `.mcp.json`.
- **Assertions** — `claude --version` prints the pinned version; `claude
  mcp list` exits 0 with every server name and command line (assert names
  and commands, never the `⏸` glyph or status prose); `claude mcp get`
  reports the exact command/args/env and URL (header names only — stable
  across redaction behavior); `claude mcp add --scope project` round-trip
  in a scratch directory with a python3 structural compare (stdio with the
  explicit `"type": "stdio"` marker dropped, http exact); skills and rules
  at the canonical loader paths with fixture content.
- **Environment** — scratch `HOME` (`mktemp -d`; the CLI writes
  `~/.claude.json` and `~/.claude/backups/`), credentials unset,
  `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` and `DISABLE_TELEMETRY=1`,
  `cd` into the target (Claude Code reads `./.mcp.json` from the cwd), and
  no assignment to `$out` until the end (l6).
- **Rejected** — `claude doctor`: it works non-TTY and offline, but its
  output varies with the environment (install method, update channel,
  managed settings) and would make the check brittle.

### D5 — Enum and CLI widen mechanically

`attrNames harnessModules` yields `bob`, `claude`, `opencode`; the lazy enum
error lists all three automatically (l15). `packages/alice`'s
`supported_harnesses` gains `claude` with usage text and examples updated.
The spec scenarios for unsupported names move from `claude` to `codex` (a
still-inline namespace, demonstrating that per-harness namespaces exist
independently of the harnesses list).

## Risks / Trade-offs

- **Version drift.** npm latest moves quickly; 2.1.318 is pinned by hash.
  A future bump re-runs the probe recipe; `docs/TESTING.md` records the
  pinned surface and how to re-verify it.
- **Status-glyph brittleness.** The `⏸` glyph and "(run `claude` to
  approve)" prose could change between versions; the check asserts server
  names and command lines only.
- **150 MB fetch.** The platform tarball is much larger than opencode's
  (~40 MB); it is one fixed-output derivation shared across evaluations,
  an acceptable cost for a hermetic offline check.
- **Silent Bun corruption** (l19). Any stdenv fixup mutation of the ELF
  degrades it silently; the recipe keeps `dontStrip`/`dontPatchELF` and the
  check exercises `--version` and `mcp list`, so corruption fails loudly.
- **Unfree license.** `packages.claude` requires `allowUnfree` (bob
  precedent — the flake's own imports set it, so `nix flake check` is
  unaffected); downstream consumers must allow unfree to use the package.

## Migration Plan

None. Claude workspaces render byte-identically; the extraction only widens
the accepted `workspace.harnesses` values and the CLI's supported-harness
list. Agent-namespace users gain a new fan-out target.

## Open Questions

None — the package recipe and the entire check surface are pinned by the
passing sandbox probe (`/tmp/opencode/claude-probe/probe.nix`).
