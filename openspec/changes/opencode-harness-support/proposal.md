## Why

Nothing validates alice's OpenCode rendering against the real OpenCode CLI —
and empirically the current rendering is wrong: alice writes MCP servers into
`opencode.json` under a `mcpServers` key that real OpenCode silently ignores
(it expects `mcp`), and deploys rules to `.opencode/rule/`, a directory no
OpenCode version reads (its rules mechanism is `AGENTS.md` plus the
`instructions` array in `opencode.json`). Both are silent no-ops today;
pinning a real-CLI registration check — as was done for Bob — surfaces and
fixes exactly this class of bug.

## What Changes

- **Harness module extraction.** OpenCode's harness definition moves from
  the inline table in `modules/workspaces.nix` to
  `modules/harnesses/opencode.nix`, mirroring `bob.nix`. Because the
  `workspace.harnesses` enum derives from `attrNames harnessModules`,
  extracting the module automatically widens the accepted values to
  `bob` and `opencode` (the fan-out, print, and validation machinery is
  generic and needs no other change).
- **BREAKING — OpenCode config contract fixes.** The generated OpenCode
  config moves from the target root to **`.opencode/opencode.json`** — one
  of OpenCode's accepted project-config locations, verified against the real
  CLI — and takes the real document shape: MCP servers keyed at `mcp` (not
  `mcpServers`), a `$schema` key, and an `instructions` array referencing
  every deployed rule file (own and agent-fanned) in sorted order. Rules
  keep deploying as individual files under `.opencode/rule/` (alice's
  namespaced choice); they become loadable by being referenced from
  `instructions` instead of being silently ignored. `AGENTS.md` — the
  user/team-owned convention — is never touched, and a user-authored root
  `opencode.json` remains the user's own (OpenCode deep-merges both files).
  The file is written when MCP servers **or** rules exist. Bob, Claude, Pi,
  Codex, and Hermes rendering stays byte-identical. No working behavior
  regresses: the old `opencode.json` shape and `.opencode/rule/` deployment
  were both ignored by real OpenCode.
- **`alice switch --harness opencode`.** The CLI's supported-harness list
  gains `opencode` (usage text updated); agent-namespace assets can now fan
  out to OpenCode via the flag or `workspace.harnesses = [ "opencode" ];`.
- **OpenCode package.** New flake output `packages.<system>.opencode`
  building the OpenCode CLI from its npm distribution
  (`opencode-linux-x64` 1.19.5 — the platform binary of `opencode-ai`, MIT).
  The prebuilt Bun-compiled ELF is installed **unmodified** and invoked
  through a glibc-loader wrapper: stdenv's fixup mutations (autoPatchelf,
  strip, RPATH shrinking) each silently corrupt the embedded payload,
  degrading the binary to a non-working fallback.
- **OpenCode registration check.** New flake check `opencode-registration`
  provisions a fixture workspace with OpenCode skills (one bare-path
  directory skill through `utils.repo`), rules, and stdio + remote MCP
  servers — declared once through `workspace.opencode.*` and once through
  `workspace.agent.*` fanned via `workspace.harnesses` — then verifies the
  deployment with the real packaged CLI, offline with no credentials and a
  scratch HOME: `opencode mcp list` reports every server (a failed
  connection status is expected offline and still proves registration),
  `opencode debug skill` lists every provisioned skill at its
  `.opencode/skills/` path, `opencode debug config` resolves the `mcp`
  entries and the `instructions` references, and an `opencode mcp add`
  round-trip in a scratch HOME yields a server entry structurally identical
  to alice's rendering.

## Capabilities

### Modified Capabilities

- `agent-harness-namespace`: `workspace.harnesses` accepts `opencode`
  alongside `bob`; the harness-module structure requirement covers
  `modules/harnesses/opencode.nix`; the `--harness` flag gains an
  opencode-acceptance scenario; new requirements for the OpenCode CLI
  package and the OpenCode registration check, mirroring the Bob ones.
- `multi-harness-options`: the MCP rendering requirement's OpenCode row
  becomes a `mcp`-keyed document merged with `instructions` (written when
  servers or rules exist), and the directory-mode rules requirement adds
  the `instructions` wiring for OpenCode rules.

## Impact

- `modules/harnesses/opencode.nix` (new) — layout record, MCP renderer, and
  the config-document builder carrying the contract fixes.
- `modules/workspaces.nix` — compose opencode from the harness module;
  per-harness config-document writer (default `{ mcpServers = … }` unchanged
  for bob/claude/pi); the opencode config target moves to
  `.opencode/opencode.json`, its claim extended to rules-triggered writes;
  module header comment.
- `packages/opencode/default.nix` (new) + flake package output.
- `packages/alice/default.nix` — `supported_harnesses` list and usage text.
- `flake.nix` — `wsOpenCodeRegistration` fixture, `opencode-registration`
  check, updated multi-harness assertions pinning the new
  `.opencode/opencode.json` shape.
- `README.md`, `docs/TESTING.md` — options/`--harness`/packages/layout docs
  and the pinned OpenCode inspection surface.
