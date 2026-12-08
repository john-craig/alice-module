## 1. Engine — harness capability model

- [x] 1.1 Add `supports.rules` to the harness layout records: `true` for bob, claude, and opencode (in `modules/harnesses/*.nix`), `false` for the inline codex, piagent, and hermes records; drop `rulesMode`/`rulesTarget` from the unsupported records; update the layout-table comment block (`rulesMode` is directory-only, capabilities gate asset kinds)
- [x] 1.2 Update `mkHarnessOptions`: the `rules` option description for harnesses with `supports.rules = false` states that declarations are accepted for compatibility, skipped at provisioning time, and reported with a warning; the directory-mode description is unchanged
- [x] 1.3 Update the file-header comment table in `modules/workspaces.nix`: the codex/piagent/hermes rows no longer claim `AGENTS.md`/`.hermes.md` rules concatenation
- [x] 1.4 Widen the `workspace.harnesses` enum from the extracted harness modules to the full layout table (all six harnesses) — required by the agent-fan-out skip scenarios (`workspace.harnesses = [ "codex" ]` must evaluate); update the option description

## 2. Engine — skip-and-warn semantics

- [x] 2.1 In `assembleFiles`: delete `concatHarnessNames`, `concatTargets`, `concatClaims`, `fragmentText`, `chomp`, `concatEntries`, and the `agentConcatCheck` throw; gate every rules claim and rules entry (direct and agent-fanned) on `supports.rules`; collect a `ruleSkips` list (harness name, declaring option, sorted entry names) returned alongside `files`/`validation` and forced by the same deepSeq
- [x] 2.2 In `buildProvisionDrv`: render one `warn` line per skip immediately after the `warn()` definition, naming the harness title, the asset kind, the declaring option, and the sorted entry names, so it prints in normal, `--dry-run`, and `--clean-only` invocations
- [x] 2.3 Keep duplicate-target detection and non-native validation otherwise unchanged: concat claims disappear from the claim set, the duplicate-target error text no longer mentions concatenated rule files, and `mkNonNativeChecks` still validates declared entries for every harness

## 3. Checks

- [x] 3.1 Rework the multi-harness provisioning check: codex/piagent/hermes fixtures keep their skills and MCP servers; assert `AGENTS.md` and `.hermes.md` are NOT created and the skip warnings appear on stderr naming the harnesses and entries
- [x] 3.2 Add an agent fan-out check: `workspace.harnesses = [ "bob" "codex" ]` with agent rules and skills — rules deploy under `.bob/rules/` only, the codex skip is warned, and agent skills still deploy to `.codex/skills/` (also asserts the `--dry-run` warning and that nothing is written)
- [x] 3.3 Replace the agent-rules-to-concat-harness rejection check (previously expected the `agentConcatCheck` throw) with the warn-and-skip acceptance check — no such rejection check existed in flake.nix (verified by grep), so the acceptance coverage lives in the 3.2 fan-out check and the 3.5 coexistence check
- [x] 3.4 Add an orphan-reconciliation check: a target pre-seeded with an alice-recorded `AGENTS.md` lock entry from a prior concat deployment has the file removed on the next switch (`concat-orphan-removed`, modeled on `cleanup-removes-orphans`)
- [x] 3.5 Update the duplicate-target fixture that collided `workspace.file."AGENTS.md"` with codex rules: no longer a collision — the file entry deploys and the codex rules are skipped with a warning (`wsDuplicateTarget` now collides `workspace.file.".bob/rules/x.md"` with `workspace.bob.rules."x.md"` so `duplicate-target-rejected` keeps covering the rejection; the legacy AGENTS.md shape is covered by `agents-md-file-coexists-with-skipped-rules`)

## 4. Documentation

- [x] 4.1 Update `README.md`: the harness table's rules column for codex/piagent/hermes reads "not supported — skipped with a warning"; rewrite the concatenated-files ignore note and the one-instructions-file paragraph; document the `workspace.file."AGENTS.md"` migration path; update the `workspace.harnesses` enum paragraph and the fan-out rules bullet
- [x] 4.2 Grep `docs/` for concatenated-rules claims and update any hits (none found — remaining `AGENTS.md` mentions describe other tools' native behavior or the user-owned OpenCode contract)

## 5. Verification

- [x] 5.1 Run `nix flake check`; verify all checks are green (all 74 passed)
- [x] 5.2 Run `openspec validate deprecate-concat-rules --strict` (the openspec CLI lives at `~/.nix-profile/bin/openspec`, not in the devShell); verify the change validates
- [x] 5.3 Re-run `alice switch` in the repository root; verify the derived state (`.opencode/opencode.json`) is content-identical — this workspace declares no concat rules (structurally identical; the only byte difference is the rebuilt clinotes store path, from nixpkgs/fastmcp drift unrelated to this change)
