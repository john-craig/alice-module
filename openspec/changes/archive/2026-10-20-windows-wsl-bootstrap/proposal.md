# Proposal: windows-wsl-bootstrap

## Why

`install.sh` cannot complete on Windows today: running it from native Windows (Git Bash/MSYS/Cygwin) dies immediately, and running it inside a plain WSL distro only prints manual NixOS-WSL import instructions and exits. The alice-extension VSCode installer already automates this flow — WSL2 + Ubuntu setup, then single-user Nix and the alice CLI inside the distro — so Windows users should get the same one-run bootstrap experience from `install.sh`.

## What Changes

- Running `install.sh` from native Windows (Git Bash/MSYS/Cygwin) is a supported invocation context instead of a hard error.
- New WSL bootstrap step on native Windows: detect WSL via `wsl.exe --status`; if absent, confirm with the user, then run an elevated `wsl --install -d Ubuntu` via PowerShell `Start-Process -Verb RunAs -Wait` (UAC prompt), and tell the user a restart may be required and to re-run the script (stateless re-detection, no persisted state).
- Once WSL is present: install Nix single-user (`--no-daemon`) inside the Ubuntu WSL distro via `wsl -d Ubuntu -- sh -c '<nixos.org installer> | sh -s -- --no-daemon'`.
- Install alice inside WSL by sourcing `~/.nix-profile/etc/profile.d/nix.sh` and running `nix profile add <flake-ref>#alice` via `wsl -d Ubuntu`.
- Behavior change: running `install.sh` inside a non-NixOS WSL distro now installs plain single-user Nix directly instead of requiring one-time NixOS-WSL manual setup. NixOS-WSL users remain supported (Nix is preinstalled there, so the step is skipped).
- The Windows flow emulates the alice-extension installer (`src/commands/installNix.ts`, `src/commands/installAliceCli.ts`): Ubuntu distro hardcoded, single-user Nix, stateless re-run after reboot.
- Uninstall behavior is unchanged: WSL still routes to the Linux uninstall path, which removes single-user Nix inside the distro.

## Capabilities

### New Capabilities

- `installer-wsl-bootstrap`: `install.sh` Windows/WSL installation path — native-Windows WSL detection and elevated WSL2+Ubuntu setup, reboot-retry handling, single-user Nix installation inside WSL, and WSL-mediated alice installation.

### Modified Capabilities

(none — no existing spec covers the installer)

## Impact

- `install.sh`: new WSL-detection/bootstrap functions, new Windows install dispatch (Nix and alice run inside `wsl -d Ubuntu`), replaced `install_nix_wsl` manual-instructions path with plain single-user Nix install, updated header comments and post-install next steps.
- `README.md`: Windows installation section updated to describe the automated WSL bootstrap (replacing the "must be run inside an existing WSL 2 shell / NixOS-WSL manual import" instructions).
- No changes to `flake.nix`, `modules/`, or `packages/`; no new external dependencies (uses `wsl.exe`/`powershell.exe` present on Windows, `curl` inside the WSL distro as today on Linux).
