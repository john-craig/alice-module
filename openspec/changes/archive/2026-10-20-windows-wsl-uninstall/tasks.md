## 1. Argument parsing and platform gating

- [x] 1.1 Extend flag parsing in `main()` with `--uninstall-wsl`: sets a variable alongside `do_uninstall`; dies with a usage error when given without `--uninstall`; on non-Windows platforms dies with an error explaining WSL removal can only be driven from native Windows. Verify with `bash -n install.sh` and a mocked-`uname` run of `main --uninstall --uninstall-wsl` on the windows platform (prompt skipped) and on linux (usage/guidance errors).

## 2. WSL-mediated uninstall implementation

- [x] 2.1 Add `wsl_sh_root()` (same as `wsl_sh` but with `-u root`) and `uninstall_alice_windows()`: skip with an info message when Nix is absent in the distro; otherwise source `~/.nix-profile/etc/profile.d/nix.sh` inside `wsl -d Ubuntu`, locate the alice profile entry (mirroring `uninstall_alice`'s `nix profile list`/`awk`/`grep` logic, with `--extra-experimental-features nix-command`), and remove it — skipping gracefully when not found. Verify via the mock harness that the composed command matches the host-side logic and that the not-found path exits 0.
- [x] 2.2 Add `uninstall_nix_windows()`: capture the default user's home via `wsl_sh 'echo $HOME'`, then run the `uninstall_nix_linux` sequence as root through `wsl_sh_root` (guarded systemctl stop/disable, `rm -rf` of `/nix`, `/etc/nix`, `/etc/profile.d/nix.sh`, the user-level nix paths for the captured home and `/root`, `nixbld1..32` user cleanup, `nixbld` group cleanup, shell-init warnings) — skipping with an info message when `/nix` is absent. Verify via the mock harness against a sandbox HOME that the files are removed and the absent case is a clean skip.
- [x] 2.3 Add `confirm_uninstall_wsl()` (prompt read from `/dev/tty`, default "no", warning that unregistering deletes the entire Ubuntu distribution and all data in it) and `uninstall_wsl_distro()` running `MSYS_NO_PATHCONV=1 wsl.exe --unregister Ubuntu` with success/error messages. Verify the decline path leaves the distro registered (mock log assertion) and that the command string is exactly `wsl.exe [--unregister] [Ubuntu]`.

## 3. Main dispatch and no-op handling

- [x] 3.1 Replace the `main()` windows uninstall refusal with the driven flow: `confirm_uninstall` → resolve the WSL-removal answer (`--uninstall-wsl` flag or `confirm_uninstall_wsl` prompt) → `wsl_present`/distro-probe no-op exit when absent → if removing the distro, `uninstall_wsl_distro` only; otherwise `uninstall_alice_windows` + `uninstall_nix_windows` → success message. Verify end-to-end with the mock harness: full uninstall, distro-removal path (no in-distro commands logged), no-op paths (WSL absent, distro absent), and unchanged linux/wsl/macos dispatch.

## 4. Documentation and validation

- [x] 4.1 Update the install.sh header comment and the README Installation section: `--uninstall` from Git Bash now drives the uninstall through WSL; document `--uninstall-wsl` and the prompt default ("no") with the whole-distro-deletion warning. Verify docs match the implemented behavior.
- [x] 4.2 Run `bash -n install.sh`, extend the mock harness (`/tmp/opencode/wsltest/`) with the new uninstall scenarios, run the full suite, and run `openspec validate windows-wsl-uninstall --strict`; fix any reported issues.
