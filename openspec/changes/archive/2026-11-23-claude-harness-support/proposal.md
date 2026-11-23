## Why

Nothing validates alice's Claude Code rendering against the real Claude Code
CLI, and Claude Code cannot be a fan-out target at all: `workspace.harnesses`
rejects `claude`, so `workspace.agent.*` assets and `alice switch --harness`
cannot reach it — it remains one of four inline harness definitions while
Bob and OpenCode are first-class. The OpenCode arc showed exactly what this
gap costs (two silent no-ops); for Claude, probes against the real CLI show
the current rendering is already natively correct — `.claude/rules/`,
`.claude/skills/`, and the `mcpServers`-keyed `.mcp.json` are all read by
Claude Code 2.1.318 as alice renders them — but that fact is pinned only by
a one-off probe, not by an executable check, and the fan-out gap remains.

## What Changes

- **Harness module extraction.** Claude Code's harness definition moves from
  the inline table in `modules/workspaces.nix` to
  `modules/harnesses/claude.nix`, mirroring `bob.nix` and `opencode.nix`.
  Because the `workspace.harnesses` enum derives from `attrNames
  harnessModules`, extracting the module automatically widens the accepted
  values to `bob`, `claude`, and `opencode` (the fan-out, print, and
  validation machinery is generic and needs no other change).
- **No contract changes.** Unlike the OpenCode extraction, Claude's rendered
  output is byte-identical before and after: its rules target
  `.claude/rules/` is a native, documented Claude Code convention (loaded
  every session, no wiring needed), `.claude/skills/<name>/SKILL.md` is the
  native Agent Skills layout, and the root `.mcp.json` keyed at `mcpServers`
  — with typeless stdio entries and `type = "http"` remote entries — is
  exactly what `claude mcp list` / `mcp get` read. Verified against the real
  CLI (see design). No `multi-harness-options` requirements change.
- **`alice switch --harness claude`.** The CLI's supported-harness list gains
  `claude` (usage text updated); agent-namespace assets can now fan out to
  Claude Code via the flag or `workspace.harnesses = [ "claude" ];`.
- **Claude Code package.** New flake output `packages.<system>.claude`
  building the Claude Code CLI from its npm distribution
  (`@anthropic-ai/claude-code-linux-x64` 2.1.318 — the platform binary of
  `@anthropic-ai/claude-code`). The prebuilt Bun-compiled ELF is installed
  **unmodified** and invoked through a glibc-loader wrapper (stdenv's fixup
  mutations corrupt Bun payloads). The package is marked **unfree**
  ("© Anthropic PBC. All rights reserved.") like `packages.bob`; the flake's
  nixpkgs imports already set `allowUnfree = true`. Exposed on x86_64-linux
  only.
- **Claude Code registration check.** New flake check `claude-registration`
  provisions a fixture workspace with Claude Code skills (one bare-path
  directory skill through `utils.repo`), rules, and stdio + HTTP MCP
  servers — declared once through `workspace.claude.*` and once through
  `workspace.agent.*` fanned via `workspace.harnesses` — then verifies the
  deployment with the real packaged CLI, offline with no credentials and a
  scratch HOME: `claude mcp list` reports every server (unapproved
  `.mcp.json` servers are listed as pending approval without any connection
  attempt — deterministic offline), `claude mcp get` reports the exact
  command/args/env/URL alice rendered, and a `claude mcp add --scope
  project` round-trip in a scratch directory yields server entries
  structurally identical to alice's rendering (Claude Code's own writer as
  ground truth). Skills and rules are asserted at the canonical loader
  paths with the fixture content — Claude Code offers no
  non-authenticating skills/rules listing, the same limitation Bob's check
  documents.

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `agent-harness-namespace`: `workspace.harnesses` accepts `claude`
  alongside `bob` and `opencode`; the harness-module structure requirement
  covers `modules/harnesses/claude.nix`; the `--harness` flag gains a
  claude-acceptance scenario; new requirements for the Claude Code CLI
  package and the Claude Code registration check, mirroring the Bob and
  OpenCode ones.

## Impact

- `modules/harnesses/claude.nix` (new) — layout record and MCP renderer
  moved from the engine's inline tables.
- `modules/workspaces.nix` — compose claude from the harness module and
  delete the inline record and renderer; header comment.
- `packages/claude/default.nix` (new) + flake package output (x86_64-linux).
- `packages/alice/default.nix` — `supported_harnesses` list and usage text.
- `flake.nix` — `wsClaudeRegistration` fixture, `claude-registration` check
  (gated to x86_64-linux alongside the package).
- `README.md`, `docs/TESTING.md` — options/`--harness`/packages/layout docs
  and the pinned Claude Code inspection surface.
