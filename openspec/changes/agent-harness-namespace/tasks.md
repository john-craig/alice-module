## 1. Harness module extraction

- [ ] 1.1 Create `modules/harnesses/bob.nix` exporting `{ harness, mcpRenderer, supportsAlwaysAllow, … }` (Bob's table record, the `mkMcpServerJson` renderer, the `alwaysAllow` capability flag, and the bob-specific option-description fragments), and rewire `modules/workspaces.nix` to compose its harness table from `harnessModules // { <five inline harnesses> }`, removing the `if name == "bob"` special-cases. Verify: `nix flake check` stays green with no changes to existing check outputs (the `multi-harness-provisions-files` and print checks pin Bob's rendered content).
- [ ] 1.2 Add an eval-level smoke probe (temporary, outside the flake) confirming a `workspace.bob.*`-only workspace provisions byte-identical files before/after the extraction, using the pre-change and post-change engine via `alice-build-workspace.nix` from two `nix build .#alice` outputs. Verify: `diff -r` of the two provisioned targets is empty.

## 2. Bare-path file entries

- [ ] 2.1 Layer a path coercion outside the lines coercion in `coercedFileEntry` (`coercedTo lib.types.path (p: { source = p; }) …`), preserving the path value. Verify: a probe workspace with `workspace.bob.skills."my-generic-skill" = <dir path>;` deploys the tree under `.bob/skills/my-generic-skill/`, and a bare regular-file path under `workspace.file` deploys byte-identical to the explicit `source` form.
- [ ] 2.2 Add a flake check `bare-path-entries` pinning the behavior for `workspace.file` (file path) and one harness skills namespace (directory path), comparing deployed content against the explicit-`source` equivalents. Verify: the new check passes under `nix flake check`.

## 3. Agent namespace and fan-out

- [ ] 3.1 Declare `workspace.agent.rules`, `workspace.agent.skills` (attrsOf the post-2.1 entry type), `workspace.agent.mcpServers` (attrsOf `mcpServerType`), and `workspace.harnesses` (`listOf (enum (attrNames harnessModules))`, `default = []`, `lib.unique` normalisation at consumption). Verify: `nix eval` on a probe module accepts `workspace.harnesses = [ "bob" ];` and rejects `[ "claude" ]` with an error listing the supported values.
- [ ] 3.2 Add the empty-harnesses guard: any non-empty `workspace.agent.*` with empty `workspace.harnesses` fails evaluation naming both options. Verify: probe module with agent assets and no harnesses throws the expected error; an empty agent namespace with default harnesses evaluates cleanly.
- [ ] 3.3 Implement fan-out in `assembleFiles`: agent rules/skills claims at each selected harness's targets with `workspace.agent.* (→ <harness>)` origins; per-harness effective MCP map `namespace // agent` with a server-name collision error naming both option paths; merge-aware single mcpTarget claim per harness. Verify: a probe workspace where `workspace.agent.skills."s" = <dir>;` + `workspace.harnesses = [ "bob" ];` produces the identical tree as `workspace.bob.skills."s" = <dir>;`, and agent+namespace MCP servers render into one `.bob/mcp.json`.
- [ ] 3.4 Route agent entries through non-native validation: `source`-based agent entries and `/nix/store/`-prefixed agent MCP commands fail under `workspace.native = false` with errors naming the agent option. Verify: probe evals fail with the expected assertion messages; text-only agent entries with a non-store command evaluate cleanly under `native = false`.
- [ ] 3.5 Confirm agent-deployed assets participate in lock/ignore/cleanup/GC-root machinery (they flow through the same `allFiles` path — extend the existing cleanup check with one agent-namespace asset). Verify: the extended cleanup check passes, showing the agent asset is removed when no longer declared.

## 4. Print serialization

- [ ] 4.1 Extend the print derivation with `agent = { rules, skills, mcpServers }` and `harnesses` sections using the existing serialisation helpers, and add a check fixture (separate from the public sample workspace) asserting the new sections appear. Verify: the print fixture check passes and `workspace-sample-workspace-print` output is unchanged for workspaces without agent assets.

## 5. CLI — `alice switch --harness`

- [ ] 5.1 Extend `alice-build-workspace.nix` (`packages/alice/default.nix`) with a `wsHarnessesJSON` parameter (`""` = defer) mapping to `harnessesOverride = builtins.fromJSON`, and add the `harnessesOverride ? null` engine parameter applying `config.workspace.harnesses = lib.mkForce …` in `buildWorkspaceConfig`, mirroring `nativeOverride`. Verify: rebuild `.#alice` and provision a probe workspace via its build expression with `wsHarnessesJSON = ''["bob"]''`, confirming agent assets deploy to Bob.
- [ ] 5.2 Add repeatable `--harness <name>` parsing to `alice switch`: accumulate, dedupe, validate against the supported set before invoking `nix`, and pass `--argstr wsHarnessesJSON`. Verify: `alice switch --harness bob` provisions agent assets on a module without `workspace.harnesses`; `alice switch --harness claude` exits non-zero with a supported-values error before any nix invocation; `--harness bob --harness bob` succeeds.
- [ ] 5.3 Report the effective harness list in `--dry-run` output. Verify: `alice switch --harness bob --dry-run` on a workspace with agent assets shows `bob` as the effective list; without the flag the module-declared list (or empty) is shown.

## 6. Bob CLI package

- [ ] 6.1 Create `packages/bob/default.nix`: `fetchurl` the `@ibm/bob` 2.0.9 tarball (integrity per design), install `dist/` + `package.json` + license, and wrap `bin/bob` around `${nodejs_22}/bin-node dist/bob.js` (via `makeWrapper`). Verify: `nix build .#bob && ./result/bin/bob --version` prints the packaged version offline.
- [ ] 6.2 Expose `packages.<system>.bob` in the flake outputs. Verify: `nix build .#bob` succeeds and the package appears in `nix flake show`.

## 7. Bob registration check

- [ ] 7.1 Pin the inspection surface: run the packaged `bob` CLI offline (`--help`, `bob mcp --help`, and the skills/rules equivalents) and record the non-authenticating commands that report skill, rule, and MCP-server registration, noting any optional-dependency needs (e.g. ripgrep). Verify: chosen commands run with no `BOB_API_KEY` and no network; findings documented in `docs/TESTING.md`.
- [ ] 7.2 Build the check fixture: a local "repo" directory with `skills/my-skill/SKILL.md` plus a nested file, and a check workspace declaring one skill via `workspace.bob.skills` (bare path through `utils.repo`), one via `workspace.agent.skills` + `workspace.harnesses = [ "bob" ];`, a rule, and a stdio MCP server. Verify: the workspace evaluates and provisions into a sandbox-writable temp target inside a probe runCommand.
- [ ] 7.3 Add `checks.<system>.bob-registration`: provision the fixture target, run the pinned bob inspection commands, and assert every provisioned skill, rule, and MCP server is reported as registered (script body must not assign `$out`). Verify: the check passes under `nix flake check` with no credentials set.

## 8. Documentation

- [ ] 8.1 Update `README.md`: options reference for `workspace.agent.*` and `workspace.harnesses`, the bare-path entry form (with the repo-first `utils.repo my-repo "skills/my-skill"` example and both equivalent syntaxes), the `--harness` flag in the CLI usage, `packages.bob`, and the `modules/harnesses/` structure. Verify: examples in the README match the checked behavior.
- [ ] 8.2 Update `docs/TESTING.md` with rows for every new check (`bare-path-entries`, print fixture, cleanup extension, `bob-registration`) and the pinned bob inspection commands. Verify: each row names the check and what it asserts.
- [ ] 8.3 Extend the module header comment in `modules/workspaces.nix` with an agent-namespace example block (both syntaxes producing `.bob/skills/my-generic-skill/SKILL.md`). Verify: header examples stay consistent with README wording.

## 9. Validation

- [ ] 9.1 Run the full `nix flake check` and confirm every check (existing and new) passes. Verify: exit code 0 with no check failures; diagnose any sandbox-only failures by re-running unsandboxed per project memory.
- [ ] 9.2 Run `openspec validate agent-harness-namespace --strict` and `openspec status --change agent-harness-namespace`, confirming all artifacts are complete and every completed task checkbox is marked. Verify: validation reports the change valid and ready to apply.
