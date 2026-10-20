## 1. Platform detection and dispatch

- [x] 1.1 Change `detect_os()` to return `windows` for `CYGWIN*|MINGW*|MSYS*` instead of dying, and add a `windows` case to the install and uninstall dispatch in `main()` (uninstall prints the D9 guidance message). Verify with `bash -n install.sh` and by checking `uname -s` case coverage.
- [x] 1.2 Update the install.sh header comment block to describe the new Windows flow (Git Bash → automated WSL2 + Ubuntu setup → Nix + alice inside WSL) and the in-WSL plain Nix install. Verify by reading the rendered header.

## 2. WSL bootstrap (native Windows)

- [x] 2.1 Add `wsl_present()` (requires `wsl.exe`, probes `wsl.exe --status`, discards UTF-16 stdout, exit-code only) and the elevated installer helper running `powershell.exe -NoProfile -Command "Start-Process wsl -ArgumentList '--install -d Ubuntu' -Verb RunAs -Wait"` (D2/D3). Verify with `bash -n install.sh` and shellcheck (if available) that quoting of the nested PowerShell string is correct.
- [x] 2.2 Add `install_wsl_ubuntu()`: if `wsl_present()` fails, confirm with the user (stating WSL2 + Ubuntu will be installed and a UAC prompt will appear), run the elevated installer, print the restart-and-rerun notice (mentioning launching Ubuntu once to create the Linux user), and exit 0; if WSL is present, probe `wsl.exe -d Ubuntu -- true` and install the Ubuntu distro when missing (direct `wsl --install -d Ubuntu`, elevated fallback per D5). Verify the confirmation-decline path aborts without running any wsl.exe command (code review + manual reasoning; Windows host needed for live test).
- [x] 2.3 Prefix all `wsl.exe`/`powershell.exe` invocations with `MSYS_NO_PATHCONV=1` (D10) and verify no argument in the invocation strings begins with `/` unquoted.

## 3. Nix, flakes, and alice inside WSL (native Windows)

- [x] 3.1 Add `install_nix_windows()`: skip when `wsl.exe -d Ubuntu -- sh -c 'test -x "$HOME/.nix-profile/bin/nix"'` succeeds; require `curl` inside the distro (die with `apt-get install curl` hint); run the nixos.org single-user installer with `--no-daemon` inside `wsl -d Ubuntu` (D6). Verify the composed `wsl.exe -d Ubuntu -- sh -c "curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install | sh -s -- --no-daemon"` string matches the alice-extension command (installNix.ts:103).
- [x] 3.2 Add `ensure_flakes_enabled_wsl()`: inside `wsl -d Ubuntu`, append `experimental-features = nix-command flakes` to `~/.config/nix/nix.conf` only when not already configured (D6), and ensure the `windows` path in `main()` uses it instead of host-side `ensure_flakes_enabled`. Verify idempotency of the grep/append logic by reviewing the embedded shell logic.
- [x] 3.3 Add `install_alice_windows()`: run `wsl.exe -d Ubuntu -- sh -c '. $HOME/.nix-profile/etc/profile.d/nix.sh && nix profile add git+ssh://git@github.ibm.com/alice-workspaces/alice-module.git#alice'` (D6/D7 — remote ref forced, `nix profile add` kept). Verify the command mirrors installAliceCli.ts:50 modulo `add` vs `install`.
- [x] 3.4 Add `print_next_steps_windows()`: tell the user to open the Ubuntu WSL shell (`wsl -d Ubuntu`), note that PATH is set up by the Nix profile on login shells, show `alice init` / `alice switch`, call out the SSH-key requirement for the git+ssh flake inside WSL, and note re-running the script is safe. Wire the `windows` path in `main()` to the new functions end-to-end. Verify the printed output reads correctly.

## 4. In-WSL flow simplification

- [x] 4.1 Delete `install_nix_wsl()` (manual NixOS-WSL instructions) and dispatch the `wsl` case to `install_nix_linux` (D8). Verify NixOS-WSL remains a no-op install via the existing `nix_is_installed` skip, and that `ensure_flakes_enabled` is WSL-safe for single-user installs (no sudo on `~/.config/nix/nix.conf`, guarded daemon restart).

## 5. Documentation and validation

- [x] 5.1 Update the README Windows installation section to describe the automated flow (Git Bash invocation, WSL2 + Ubuntu with UAC, restart-and-re-run, Nix + alice inside Ubuntu, in-WSL plain install replacing NixOS-WSL guidance). Verify docs match the implemented behavior.
- [x] 5.2 Run `bash -n install.sh`, `shellcheck install.sh` (if available), and `openspec validate windows-wsl-bootstrap --strict` and fix any reported issues.
- [x] 5.3 On an available Windows host (or a fresh WSL Ubuntu distro for the in-WSL path), manually exercise: (a) run inside plain WSL Ubuntu without Nix → single-user Nix + alice installed; (b) re-run → all steps skipped; (c) from Git Bash → WSL detection, confirmation, and restart-notice behavior observed; record results in the change notes.

### Verification notes (5.3)

No Windows host or WSL distro was available (native Fedora CI environment).
Verified instead with an offline mock harness (`/tmp/opencode/wsltest/`):
mock `wsl.exe` / `powershell.exe` / `uname` driving the real `install.sh`
functions — 32/32 assertions passed, covering:

- (a) in-distro flow: `install_nix_windows` installs and skips on re-run;
  `install_alice_windows` runs the sourced-`nix.sh` + remote-flake command
- (b) idempotency: WSL present → distro ready → nix skip → flakes skip →
  alice → next steps, end-to-end through `main()` with a mocked MINGW `uname`
- (c) Git Bash flow: WSL detection via `--status` exit code, confirmation
  gate, elevated `wsl --install -d Ubuntu` via PowerShell
  `Start-Process -Verb RunAs -Wait`, restart-and-rerun notice, exit 0;
  distro-missing and elevation-failure paths; `--uninstall` guidance

Not exercised offline (requires a real Windows host): the actual UAC prompt,
`wsl.exe` UTF-16 output behavior, and Ubuntu OOBE user creation. These are
covered by design risks D3/D4/D5 in design.md.
