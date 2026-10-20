# Design: windows-wsl-uninstall

## Context

The `windows-wsl-bootstrap` change added an automated Windows install that drives WSL setup and in-distro Nix/alice installation through `wsl.exe`. Its design decision D9 made the native-Windows `--uninstall` refuse with guidance (run inside the distro), because the Linux uninstall is destructive and sudo-interactive. The user has now requested the uninstall be driven through `wsl.exe` as well, plus an opt-in Ubuntu-distribution removal prompt (default "no") controlled by an extra argument. See proposal.md for motivation; the existing `installer-wsl-bootstrap` spec covers the install side.

Relevant existing code: `main()` windows uninstall branch prints the refusal; `uninstall_alice()` and `uninstall_nix_linux()` are the host-side implementations; `wsl_sh`/`wsl_sh_ok`/`wsl_present` are the WSL helpers.

## Goals / Non-Goals

**Goals:**

- `--uninstall` from Git Bash removes alice and Nix inside the Ubuntu distro, driven via `wsl.exe`.
- Opt-in, clearly-warned removal of the Ubuntu distribution itself (prompt default "no"; `--uninstall-wsl` flag to answer "yes" non-interactively).
- Graceful no-op when WSL or the distro is absent; unchanged Linux/WSL/macOS uninstall behavior.

**Non-Goals:**

- Removing the WSL platform itself (`wsl --uninstall` / Windows features) — out of scope by user decision; only the Ubuntu distro is unregistered.
- Offering distro removal from inside a WSL shell (a running distro cannot unregister itself).

## Decisions

### D1: Drive in-distro steps with `wsl.exe`, privileged steps as root via `-u root`

Alice removal runs as the distro's default user through the existing `wsl_sh` helper (the Nix profile lives in that user's home). System-level Nix removal runs via a new `wsl_sh_root` helper (`wsl.exe -d Ubuntu -u root -- sh -c '…'`) — WSL permits launching as root without a password, which sidesteps piping sudo password prompts through `wsl.exe`.

*Alternatives considered:* (a) keep the refusal — superseded by the user's request; (b) re-exec the whole script inside WSL via `wslpath` — rejected for the same reasons as bootstrap D1 (path translation, double prompts); (c) run everything as the default user with `sudo` inside the command string — rejected because sudo's interactive password prompt through `wsl.exe` stdio is fragile.

### D2: Mirror the host-side uninstall logic, minus sudo

`uninstall_nix_windows()` reproduces `uninstall_nix_linux()`'s steps (guarded systemctl stop/disable, `rm -rf` of `/nix`, `/etc/nix`, user-level nix paths, `nixbld1..32`/`nixbld` cleanup, shell-init warnings) with the `sudo` prefixes dropped, since it already runs as root. The default user's home is captured beforehand via `wsl_sh 'echo $HOME'` and embedded in the root command, because `$HOME` under `-u root` resolves to `/root`. Embedded command strings keep the established quoting rules (single quotes only, no double quotes, no Windows-side `$` expansion that must survive).

### D3: Distro removal = `wsl --unregister Ubuntu` only, and it short-circuits in-distro steps

By user decision, "uninstall WSL itself" unregisters only the Ubuntu distribution (`wsl.exe --unregister Ubuntu` — immediate, no elevation). Because unregistering deletes the entire distro filesystem, alice/Nix removal inside it is skipped when the user opts in. The prompt (and flag help text) states plainly that this deletes the whole distribution and everything in it — the distro may contain unrelated user data. Other distros and the WSL platform are never touched.

### D4: Prompt defaults to "no"; `--uninstall-wsl` answers it non-interactively

The prompt appears on the Windows uninstall path only, after the existing `confirm_uninstall` gate, read from `/dev/tty` like the other prompts (default "no" on empty/invalid input, matching the y/N convention used elsewhere in the script). `--uninstall-wsl` skips the prompt and answers "yes". It is a usage error without `--uninstall`, and an error with guidance on non-Windows platforms (where it cannot apply). This replaces bootstrap design D9's refusal message.

### D5: Graceful no-op when WSL or the distro is absent

The Windows uninstall path first checks `wsl_present()` and the Ubuntu-distro probe (`wsl_sh_ok true`). If either fails, it reports "nothing to uninstall" and exits successfully — consistent with the installer's stateless detection approach and safe to re-run.

## Risks / Trade-offs

- [`wsl --unregister Ubuntu` destroys all data in the distro, including unrelated user files] → the prompt defaults to "no" and its text states the consequence explicitly; the destructive flag is opt-in only.
- [Default-user home captured via `echo $HOME` breaks if the path contains spaces] → Ubuntu OOBE usernames cannot contain spaces; acceptable, and the failure mode is a non-fatal `rm` of a nonexistent path.
- [`-u root` requires no password — intentionally used only for the removal steps the host-side uninstall already performs with `sudo`] → scope is identical to `uninstall_nix_linux`; no additional privilege is exercised.
- [Alice/Nix removal driven through `wsl.exe` shows raw command output without the host-side info banners] → each step is wrapped in an `info` banner on the Windows side, and failures die with a clear message (matching the install-side style).
- [Users with data in Ubuntu who expect "uninstall" to mean only alice+Nix] → default "no" keeps the distro; README documents both outcomes.

## Migration Plan

Single-file change plus docs; rollback is reverting `install.sh` and the README section. No state migration — the flow is stateless. Behavior change is limited to the native-Windows `--uninstall` branch (previously a refusal with exit 1, now a driven uninstall).

## Open Questions

(none)
