# Design — agent-harness-namespace

## Context

See `proposal.md` for motivation. This design builds on the current engine
shape in `modules/workspaces.nix`:

- A `harnesses` table (~lines 190–239) is the single source of truth for the
  six harness namespaces (`bob`, `claude`, `opencode`, `codex`, `piagent`,
  `hermes`); option declaration, provisioning, non-native checks, and print
  serialisation all iterate it.
- File entries (`workspace.file`, every harness `rules`/`skills`) are typed
  `coercedFileEntry` = `coercedTo lines (s: { text = s; }) fileEntryType`.
- `utils` (~line 417) already provides `root` and
  `repo = repo: relPath: repo + "/${relPath}"` (repo-first signature, kept
  per user decision).
- Duplicate-target detection (~lines 630–676) collects claims as
  `(target path, origin option)` pairs across `workspace.file`, harness
  rules/skills, harness `mcpServers` (one claim per non-empty namespace), and
  concat-mode fragments; any path with two origins throws.
- Directory `source`s already expand into whole trees: `assembleFiles` /
  `buildProvisionDrv` (~lines 850–882) walks directory sources recursively
  (`listSourceFiles`) and emits one write per file.
- The CLI override pattern is proven: `packages/alice/default.nix` writes
  `alice-build-workspace.nix` taking `{ workspaceFile, wsName, system,
  wsNative }` and passing `nativeOverride` into the engine import; the engine
  (~lines 1656–1660) applies it as an extra module
  `config.workspace.native = lib.mkForce nativeOverride`.

### Empirical findings (probes under `/tmp/opencode/harness-probe/`)

- `{ source = ./skill-src; }` under
  `workspace.bob.skills."my-generic-skill"` **already deploys the tree** at
  `.bob/skills/my-generic-skill/` (verified: `SKILL.md` plus nested
  `sub/nested.md`). No new deployment machinery is needed for
  directory-valued skills.
- The bare-path form `workspace.bob.skills."my-generic-skill" = ./skill-src;`
  **fails late with a confusing error** (`path '…/skill-src/default.nix'
  does not exist`). Root cause: `lib.types.lines` checks `isStringLike`,
  which accepts paths, so a bare path passes the `coercedTo lines` coercion,
  lands in `text` as a path value, and breaks during derivation evaluation
  far from the user's mistake.

### `@ibm/bob` packaging facts (registry, version 2.0.9)

- Tarball: `https://registry.npmjs.org/@ibm/bob/-/bob-2.0.9.tgz`, integrity
  `sha512-o/au6XXaXynhl9ictqIkxwlBVOHg7v6Anvv67SufUvQGDb26qfUcktH/PiMhvQ0zn41bxspiw83QAGU6ERSdiw==`.
- **Prebuilt**: ships `dist/bob.js` (bundled ESM); `bin.bob` points at it.
  No build step, no lockfile (`_hasShrinkwrap: false`).
- **No hard dependencies** — only `optionalDependencies`
  (`@vscode/ripgrep`, `@lydell/node-pty`, `@officecli/officecli`). The
  package can be wrapped with just Node.js; optional deps degrade gracefully.
- `engines.node >= 22`.
- CLI surface: `bob chat|run|mcp|acp` plus `-v/--version`, `--help`;
  `bob mcp` is documented as "Manage MCP server configurations".
  Project-level MCP config is `.bob/mcp.json` shaped
  `{"mcpServers": { <name>: { command, args, env, alwaysAllow, … } }}` —
  exactly what the engine's Bob renderer already emits.
- Authentication (needed for `chat`/`run`) is via `BOB_API_KEY` or SSO;
  the check must avoid those paths entirely.

## Goals / Non-Goals

**Goals**

- The user's two syntaxes produce identical trees:
  `workspace.bob.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";`
  and the agent-namespace + `workspace.harnesses = [ "bob" ];` equivalent.
- Fan-out reuses every existing safety net (duplicate-target detection,
  per-harness MCP validation, non-native rejection, lock/ignore/cleanup,
  GC roots) rather than adding a parallel path.
- `modules/harnesses/bob.nix` is a real extraction with byte-identical
  behavior, structured so the remaining five harnesses can migrate later by
  adding files.
- The registration check exercises the real `@ibm/bob` CLI offline.

**Non-Goals**

- Migrating `claude`/`opencode`/`codex`/`piagent`/`hermes` out of the inline
  table (they stay inline; the fan-out enum covers `bob` only).
- `alice clean --harness` (the flag is `switch`-only per the request; a
  follow-up can extend it if orphan computation ever needs it).
- A `buildNpmPackage` dependency build (unnecessary — prebuilt bundle).
- Deploying bob's optional native deps (`ripgrep`, `node-pty`).

## Decisions

### D1 — Path coercion layered outside the lines coercion

`coercedFileEntry` becomes
`coercedTo lib.types.path (p: { source = p; }) <existing coercedTo-lines type>`.
`coercedTo` passes values that do not match its `from` type through
unchanged, so: paths become `{ source = <path>; }` and flow into
`fileEntryType`; strings and attrsets reach the existing lines coercion
untouched. The path layer **must** be outermost because `types.lines`
accepts paths (`isStringLike`); the reverse order would let paths fall into
`text` again. The path value is preserved as a path (never stringified —
`toString` drops context, per project memory l5).

One definition, so every site (`workspace.file`, all harness namespaces, the
new agent namespace) gains the form. This intentionally changes the meaning
of a bare path previously accepted as `text` — that form was broken anyway
(see empirical findings); the README documents the entry shapes.

*Alternatives*: `types.eitherOf` of two coercions (ordering vs the
path-accepting `lines` check is subtle); a custom `mkOptionType` (more code,
same effect).

### D2 — `modules/harnesses/bob.nix` contract

Each harness module is `lib: { harness, mcpRenderer, supportsAlwaysAllow, … }`
where `harness` is the existing table record (title, rulesMode, targets,
renderer key). The engine composes:

```nix
harnessModules = { bob = import ./harnesses/bob.nix { inherit lib; }; };
harnesses = (lib.mapAttrs (_: m: m.harness) harnessModules) // { claude = …; … };
```

Bob's scattered specifics move with it: the table entry, the Bob MCP JSON
renderer (`mkMcpServerJson`), the `alwaysAllow` capability flag, and the
bob-specific option-description fragments currently `if name == "bob"`
special-cases in `mkHarnessOptions`. The engine keeps iterating one merged
table, so provisioning, non-native checks, and print need no structural
change. Import is an explicit attrset — no `readDir` auto-discovery
(deterministic, greppable; auto-discovery is implicit magic that also
complicates the enum in D3).

*Alternatives*: keep bob inline and add a directory placeholder (defers the
real extraction the user asked for); auto-discovery via `readDir` (rejected
above).

### D3 — `workspace.harnesses` enum = the set of harness modules

`workspace.harnesses` is `listOf (enum (builtins.attrNames harnessModules))`
— i.e. `listOf (enum [ "bob" ])` today, growing automatically as harnesses
migrate to `modules/harnesses/`. This is the mechanism behind "only bob is
supported for now": the five inline harnesses exist in the table but are not
fan-out targets. `default = []`.

Guard: evaluation throws when any `workspace.agent.*` is non-empty while
`workspace.harnesses` is empty, naming both options (explicitness over
implicit default-to-all; defaulting to every harness would deploy assets to
namespaces the user never opted into).

Consumers normalise with `lib.unique` (module lists and repeated `--harness`
flags both stay duplicate-free; duplicate entries would otherwise
double-claim targets and trip duplicate detection).

### D4 — Fan-out as merged claims, not a parallel pipeline

`assembleFiles` computes, per selected harness `h` (sorted order for
determinism):

- **rules/skills**: agent entries produce claims at `h.rulesTarget`/
  `h.skillsTarget` with origins like
  `workspace.agent.skills."k" (→ bob)`. Collisions with `workspace.<h>.*`
  at the same path hit the existing duplicate-target error naturally.
- **mcpServers**: the per-harness server map becomes
  `cfg.${h}.mcpServers // cfg.agent.mcpServers` guarded by a name-collision
  check that throws listing both option paths. The mcpTarget claim is made
  once from this **effective** map (origin mentions both sources when both
  are non-empty), so the legitimate agent+namespace merge never fires
  duplicate detection — the current code claims `mcpTarget` once per
  namespace and would misfire. Rendering, `alwaysAllow` validation
  (per-target via `supportsAlwaysAllow`), non-native store-path rejection,
  and `assertHostBinaries` all run against the effective map.

Agent entries reuse `coercedFileEntry` (post-D1) and `mcpServerType`
unchanged, so validation is shared by construction.

### D5 — `--harness` override via the proven `nativeOverride` pattern

- CLI: repeatable `--harness <name>` accumulates into an array, deduped,
  validated against the supported set **before** invoking `nix` (fast,
  clear error), then passed as `--argstr wsHarnessesJSON '["bob"]'`.
- `alice-build-workspace.nix` gains a `wsHarnessesJSON` parameter
  (`""` = defer to module) and derives
  `harnessesOverride = if wsHarnessesJSON == "" then null else builtins.fromJSON wsHarnessesJSON`.
  JSON-as-string keeps the shell boundary uniform with `wsNative`.
  `fromJSON` is safe here per project memory l1: harness names are
  context-free plain strings.
- Engine: `harnessesOverride ? null` parameter; `buildWorkspaceConfig`
  appends `lib.optional (harnessesOverride != null)
  { config.workspace.harnesses = lib.mkForce harnessesOverride; }` —
  mirroring `nativeOverride` (~lines 1656–1660). `mkForce` = full
  replacement, matching "overrides the harness array value".
- `--dry-run` reports the effective list (it already reads the evaluated
  config; add the harnesses line to its output).

*Alternatives*: `--arg` with a Nix list literal (equally valid; JSON string
chosen for pattern uniformity); `alice clean` support (non-goal).

### D6 — Bob package without `buildNpmPackage`

`packages/bob/default.nix`: `fetchurl` the 2.0.9 tarball (integrity above),
unpack, install `dist/` + `package.json` + license under `$out/lib/bob/`,
and write `bin/bob` wrapping `${nodejs_22}/bin/node $out/lib/bob/dist/bob.js`
(`makeWrapper`). No dependency resolution is performed or needed (prebuilt,
no hard deps). Exposed as `packages.<system>.bob` so users can run the exact
bob alice validated against. Version bumps are manual, like any pinned
dependency.

### D7 — Registration check (`bob-registration`)

- Check-local fixture "repo" directory (`checks/fixtures/` or inline
  `writeText`-based module) containing `skills/my-skill/SKILL.md` plus a
  nested file; referenced through `utils.repo` with a **bare-path** entry —
  exercising the user's exact syntax.
- The check workspace uses **both** declaration forms (one asset via
  `workspace.bob.*`, one via `workspace.agent.*` + `workspace.harnesses`),
  plus a rule and a stdio MCP server, so merge behavior is covered too.
- Provision into a sandbox-writable temp target (established
  `mkCleanupWs`-style pattern; mind memory l6 — never assign `$out` in the
  check script body).
- Run the packaged `bob` CLI's **non-authenticating inspection commands**
  (from the `bob mcp` group and the skills/rules equivalents) and assert
  every provisioned asset appears in the reported registration state. Exact
  invocations are pinned empirically as the first step of the check task
  (`bob --help`, `bob mcp --help`), then documented in `docs/TESTING.md`.
- The check must succeed with no `BOB_API_KEY` and no network (sandbox).

### D8 — Print and docs

- The print derivation gains `agent = { rules, skills, mcpServers }` and
  `harnesses = [ … ]` fields using the existing serialisation helpers; a
  dedicated check fixture (not the public sample workspace) asserts the new
  sections so the sample's printed output stays stable for existing users.
- README: options reference for `workspace.agent.*` / `workspace.harnesses`,
  bare-path entry form (with the `utils.repo` example, repo-first), the
  `--harness` flag, `packages.bob`; `docs/TESTING.md` gains rows for every
  new check; the module header comment in `workspaces.nix` gains an
  agent-namespace example block.

## Risks / Trade-offs

- [Bare-path coercion changes previously-accepted (broken) `text = <path>`
  entries] → the old form failed late with confusing errors; new form is a
  strict improvement. Documented in README entry-shape docs.
- [Coercion ordering is load-bearing (path must stay outermost)] → pinned by
  an explicit eval test that a bare path deploys a tree; regression would
  fail it loudly.
- [Exact bob inspection commands unknown until implementation] → pinned as
  the first step of the check task; if a needed listing requires auth or
  network, fall back to bob's config-parsing surface and document — and
  escalate to the user if neither exists (that would change the check's
  shape).
- [Optional deps skipped (`ripgrep`, `node-pty`)] → bob degrades gracefully;
  if the pinned inspection commands need one, add it to the wrapper (small,
  local fix).
- [~19 MB tarball in the store] → acceptable for a pinned, integrity-hashed
  dependency.
- [`mkForce` override can surprise] → same semantics as `--native`;
  `--dry-run` reports the effective list.

## Migration Plan

Purely additive: new options default to empty, existing namespaces render
identically (D2 extraction is verified byte-identical), and the CLI flag is
opt-in. Rollback = revert the commit; no persisted state changes shape (the
lock/ignore formats are unchanged; agent assets are ordinary alice-created
assets).

## Open Questions

- The exact `bob` inspection invocations (and whether they need `ripgrep`) —
  pinned empirically during the check task; does not affect this design.
