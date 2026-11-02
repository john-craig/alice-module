## 1. Engine: GC root registration

- [ ] 1.1 In the provisioning script in `modules/workspaces.nix`, add output and binary resolution: derive the script's store output from its own executable (`readlink -f "$0"`, up two directories) and skip with an informational note when it is not under `/nix/store/`; resolve `nix-store` via `command -v` with fallbacks to `/run/current-system/sw/bin/nix-store` and `/nix/var/nix/profiles/default/bin/nix-store`. Verify by running the built sample-workspace script against a temp target and confirming the resolved values (e.g. via the registration output).
- [ ] 1.2 Register the root early in every run that modifies the target (provision and `--clean-only`), after target canonicalization and before any asset write: `nix-store --add-root "$TARGET_DIR/.alice/gcroot" -r "$SCRIPT_OUT"` (creating `.alice/` if needed), reporting `registered .alice/gcroot` / `would register .alice/gcroot` under `--dry-run`; a missing `nix-store` prints a note and a failing registration a warning, and neither fails the run. Verify all three outcomes on temp targets, plus that `/nix/var/nix/gcroots/auto/` gains an entry pointing at the target's `.alice/gcroot` and that re-running does not accumulate entries.
- [ ] 1.3 Re-point semantics: switching configurations must move the root to the new script output so dropped dependencies become collectible. Verify with the cleanup-full → cleanup-reduced pair (different outputs): the symlink target changes, and repeated runs of the same configuration keep it stable.
- [ ] 1.4 Ignore-file integration: extend the self lines in `write_ignore_file` so `.alice/gcroot` is listed exactly when the root exists after the run (skipped or failed registration leaves no line). Verify by inspecting `.alice/.gitignore` after a successful registration and after a run with `nix-store` hidden from PATH.
- [ ] 1.5 Confirm the rooted closure covers deployed dependencies: for a workspace with a `workspace.packages` entry and a store-path MCP command, check `nix-store --query --requisites <script-out>` lists both the package and the MCP command's store path. Document the result in the README subsection added by task 3.1.

## 2. Hermetic flake checks

- [ ] 2.1 Add a mock `nix-store` to `flake.nix` (shell script handling `--add-root <path> -r <out>` by creating/re-pointing the symlink, recording its argv to a path given by an env var) so checks can exercise the success path hermetically; the engine finds it through the ambient PATH that `writeShellApplication` wrappers preserve. Verify the mock behaves like the real one for the add-root/realise shape used by the engine.
- [ ] 2.2 Add `gcroot-registers`: provision a cleanup workspace into a temp target with the mock on PATH; assert the engine invoked it with the expected `--add-root <target>/.alice/gcroot -r <script-out>` arguments, the symlink points at the invoked script's own output, the run printed `registered .alice/gcroot`, the lock has no `.alice/gcroot` entry, and `.alice/.gitignore` contains the line.
- [ ] 2.3 Add `gcroot-graceful-skip`: provision without any `nix-store` on PATH; assert the run succeeds, prints the informational note, creates no `.alice/gcroot`, and omits the ignore line.
- [ ] 2.4 Add `gcroot-dry-run`: with the mock on PATH, run with `--dry-run`; assert `would register .alice/gcroot` is printed, the mock was never invoked, and no symlink exists.
- [ ] 2.5 Add `gcroot-repoint`: provision `cleanup-full` then `cleanup-reduced` with the mock on PATH; assert the symlink target changes between the two runs.
- [ ] 2.6 Run the full `nix flake check` and confirm the new checks pass and the existing checks are unaffected by the new note/output line.

## 3. Documentation

- [ ] 3.1 Update `README.md`: add a "Garbage collection safety" subsection under the workspace-behavior documentation (what is rooted and why the script output covers it, self-cleaning lifecycle, the move caveat, the string-context caveat for MCP commands with a `builtins.toString` warning); add `.alice/gcroot` to the repository layout listing; mention the root in the switch-internals provision step.
- [ ] 3.2 Update `docs/TESTING.md` with the new checks, their intent, and the mock-`nix-store` mechanism; verify the documented check names match the implemented ones.

## 4. Validation

- [ ] 4.1 Validate end to end: `nix build .#alice`; a live `alice switch` against a scratch target; verify `.alice/gcroot`, its auto entry under `/nix/var/nix/gcroots/auto/`, `nix-store --query --roots` on the script output, and that a second switch re-points; the full `nix flake check`; `openspec validate workspace-gc-roots --strict`. Fix any reported issues.
