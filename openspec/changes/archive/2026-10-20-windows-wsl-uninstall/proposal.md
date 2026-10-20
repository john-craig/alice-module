# Proposal: windows-wsl-uninstall

## Why

`--uninstall` run from native Windows (Git Bash) currently refuses with guidance to re-run inside the WSL distro (design D9 of `windows-wsl-bootstrap`). Since the installer already drives installation through `wsl.exe`, the uninstaller can do the same — giving Windows users a fully automated round trip. Users who only installed WSL for alice also have no guided way to remove the Ubuntu distribution afterwards.

## What Changes

- `--uninstall` from native Windows now performs the uninstall inside the Ubuntu WSL distribution via `wsl.exe` instead of exiting with guidance: alice is removed from the user's Nix profile (as the distro's default user), and Nix is removed from the distro (as root, via `wsl.exe -d Ubuntu -u root` — no sudo password needed).
- The Windows uninstall path prompts whether to also uninstall the Ubuntu WSL distribution itself, **defaulting to "no"**. The prompt warns that unregistering deletes the entire distribution and everything in it.
- New flag `--uninstall-wsl` answers that prompt affirmatively without asking (i.e. unregisters the Ubuntu distro). It is only valid together with `--uninstall`, and only on the native Windows platform (error with guidance elsewhere).
- When WSL removal is chosen, the in-distro alice/Nix removal is skipped (unregistering deletes everything) and the script runs `wsl.exe --unregister Ubuntu`.
- When WSL or the Ubuntu distribution is absent, `--uninstall` from native Windows completes successfully as a no-op with an informational message.
- The Linux, WSL, and macOS uninstall paths are unchanged.
- README and install.sh header documentation updated (the "run --uninstall from inside WSL" guidance is superseded).

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `installer-wsl-bootstrap`: extends the Windows installer flow with WSL-mediated uninstallation — in-distro alice/Nix removal driven from native Windows, the opt-in Ubuntu-distribution removal prompt (default no), the `--uninstall-wsl` flag, and graceful no-op behavior when WSL/distro are absent.

## Impact

- `install.sh`: flag parsing gains `--uninstall-wsl`; new `uninstall_alice_windows()`, `uninstall_nix_windows()`, `uninstall_wsl_distro()` and confirmation prompt; the `main()` windows uninstall branch replaces the refusal message with the driven uninstall.
- `README.md`: Installation section's Windows uninstall note rewritten.
- No changes to flake outputs, modules, or packages.
