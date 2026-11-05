## Why

Declaring an asset for a harness today means writing it under that harness's
namespace (`workspace.bob.skills.…`), so content shared across agents is
copied per namespace, and `utils.repo` — which already resolves paths inside
externally fetched repositories — cannot be used in its natural bare form
because file entries only accept inline text or a `source` submodule.
Meanwhile nothing validates alice's Bob rendering against the real Bob CLI.

## What Changes

- **Harness module home.** New directory `modules/harnesses/` containing
  `bob.nix`, the first extracted harness module: it carries Bob's layout
  record (targets, rules mode, renderer) and Bob-specific option fragments
  currently special-cased inside `modules/workspaces.nix`. The engine merges
  harness modules into its harness table; the remaining five harnesses stay
  inline and migrate later.
- **Bare-path file entries.** File entries (`workspace.file`, every harness
  `rules`/`skills`, and the new agent namespace) accept a bare Nix path,
  coerced to `{ source = <path>; }`. Because directory sources already deploy
  their whole tree, this enables the natural syntax
  `workspace.bob.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";`
  deploying `skills/my-skill` from `my-repo` verbatim under
  `.bob/skills/my-generic-skill/` (e.g. `SKILL.md` plus any nested files).
  This also fixes a footgun: today a bare path silently passes the `lines`
  type check, lands in `text`, and fails much later with a confusing error.
- **Agent namespace with harness fan-out.** New options
  `workspace.agent.rules`, `workspace.agent.skills`, and
  `workspace.agent.mcpServers` declare harness-neutral assets, deployed to
  every harness listed in the new `workspace.harnesses` option
  (`workspace.harnesses = [ "bob" ];` produces exactly the same tree as the
  bob-namespaced form). For now `"bob"` is the only supported value; the
  enum widens as harnesses migrate to `modules/harnesses/`. Declaring agent
  assets with an empty `workspace.harnesses` fails evaluation naming both
  options. Fan-out reuses the existing machinery: duplicate-target
  detection, per-harness MCP rendering and validation (including the
  bob-only `alwaysAllow` rule), non-native rejection of `source` entries and
  store-path MCP commands, lock/ignore/cleanup tracking, and GC rooting.
  Agent and namespace MCP servers targeting the same harness merge into one
  configuration file; colliding server names fail evaluation.
- **`alice switch --harness <name>` (repeatable).** Overrides
  `workspace.harnesses` for one run via the same mechanism as
  `--native`/`--no-native` (a `harnessesOverride` forced through the build
  expression). `--dry-run` reports the effective harness list. Only `bob`
  is accepted for now; other names error.
- **Bob package and registration check.** New flake output
  `packages.<system>.bob` packaging the IBM Bob Shell CLI (`@ibm/bob` from
  npm — a prebuilt bundle with no hard dependencies, run with Node ≥ 22).
  A new flake check provisions a workspace with Bob skills (a
  directory-sourced skill exercised through `utils.repo`), rules, and MCP
  servers, then runs the packaged `bob` CLI's non-authenticating
  inspection commands (the `bob mcp` group and the skills/rules
  equivalents, pinned during implementation) and asserts every asset is
  reported as registered.

## Capabilities

### New Capabilities

- `agent-harness-namespace`: harness-neutral asset declaration
  (`workspace.agent.*`), the `workspace.harnesses` fan-out list with its
  validation rules, bare-path file-entry coercion (the
  `utils.repo`-friendly form), the `modules/harnesses/` harness module
  structure, the `alice switch --harness` override, and the packaged
  Bob CLI registration check.

### Modified Capabilities

- `workspace-native-option`: the non-native rejection requirement gains the
  `workspace.agent` namespace — agent `source` entries and store-path MCP
  commands are rejected when `workspace.native = false`, exactly like the
  per-harness namespaces.
- `workspace-print`: the config-inspection output gains `agent` and
  `harnesses` sections alongside the existing per-harness sections.
