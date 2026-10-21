## 1. Prompt helper and flag parsing

- [x] 1.1 Add `confirm_step <label> <description>` next to `ASSUME_YES`: when `ASSUME_YES=1`, log `Auto-accepted with --yes: <label>.` and return; otherwise print the description, ask `Proceed? [y/N]` read from `/dev/tty` (default "no"), and die with `Installation cancelled before <label>.` plus re-run guidance on decline. Verify by extracting the function into a harness and driving it under a pty (`script -qec`) with `y`, `n`, and `ASSUME_YES=1`: rc 0 / rc 1 with the cancel error / rc 0 with the auto-accept log line.
- [x] 1.2 Extend `main()` flag parsing with `-y` as an alias for `--yes` (`-y|--yes) ASSUME_YES=1`) and update both usage `die` messages to `[-y|--yes]`. Verify `bash install.sh --bogus`, `bash install.sh --uninstall-wsl`, and `bash install.sh -y --uninstall-wsl` exit 1 with the updated usage text.

## 2. Non-Windows per-step prompts

- [x] 2.1 Remove `confirm_approval()` and its call in `main()`. Verify a run on a fully satisfied system (Nix present, features configured, alice present/skipped) shows no Open Source Software Notice and completes without prompting; `rg confirm_approval install.sh` finds nothing.
- [x] 2.2 Add `confirm_step` calls after the skip/prerequisite checks in `install_nix_linux` (single- and multi-user branches; move the multi-user sudo check before the prompt), `install_nix_macos`, `ensure_flakes_enabled`, and `install_alice` (after `should_install_alice`). Verify under a pty with a PATH shim providing a failing `nix` and `curl`: the Nix prompt describes the mode, declining exits non-zero before `curl` runs, and a satisfied system (real or mocked) skips each step with an info line and no prompt.

## 3. Windows-path per-step prompts

- [x] 3.1 Replace `confirm_wsl_setup()` with a `confirm_step` call in the WSL-absent branch of `install_wsl_ubuntu`, and add a new `confirm_step` to the distro-missing branch before `wsl.exe --install -d Ubuntu`. Verify with the mock harness (mocked `uname`/`wsl.exe`/`powershell.exe`): each branch prompts before its `wsl.exe` invocation is logged, decline aborts with no WSL command issued, and `-y` logs the auto-accept and proceeds.
- [x] 3.2 Add `confirm_step` calls after the skip checks in `install_nix_windows`, `ensure_flakes_enabled_wsl` (before the `nix.conf` write), and `install_alice_windows` (after `should_install_alice`, naming the remote flake reference). Verify via the mock harness that prompts precede the corresponding `wsl -d Ubuntu` commands and that already-satisfied steps (Nix present, features configured) skip without prompting.

## 4. Documentation and validation

- [x] 4.1 Update the `install.sh` header comment (per-step prompts, `-y` usage line, `--yes` scope note) and the README Installation section (per-step confirmation description, `-y`/`--yes` mention replacing the manager-approval sentence). Verify the docs match the implemented behavior.
- [x] 4.2 Run `bash -n install.sh`, `shellcheck install.sh` (if available), re-run the full prompt scenario suite (interactive accept/decline per step, `-y` auto-accept, satisfied-system no-op, uninstall prompts still interactive with `-y`), and `openspec validate installer-step-prompts --strict`; fix any reported issues.
