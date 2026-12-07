# Installer WSL Bootstrap Specification

## Purpose

Defines how `install.sh` bootstraps WSL on Windows as a prerequisite for installing Nix and the alice CLI, emulating the alice-extension installer flow: stateless WSL2 + Ubuntu setup with elevation, single-user Nix inside the distro, and alice installed via `nix profile` inside WSL.

## Requirements

### Requirement: Native Windows invocation supported
Running `install.sh` under a native Windows bash environment (Git Bash/MSYS/MINGW/Cygwin) SHALL NOT abort with an unsupported-platform error. The script SHALL detect the native Windows platform and continue with the WSL bootstrap flow.

#### Scenario: Git Bash invocation
- **WHEN** `install.sh` is run from Git Bash (MSYS/MINGW) on Windows
- **THEN** the script SHALL detect native Windows and proceed to WSL presence detection instead of exiting with the "run this inside a WSL 2 shell" error

### Requirement: WSL presence detection on native Windows
On native Windows, the installer SHALL detect whether WSL is installed by invoking `wsl.exe --status` and interpreting a failing exit status as WSL absent.

#### Scenario: WSL installed
- **WHEN** `wsl.exe --status` exits successfully
- **THEN** WSL setup SHALL be skipped and the installer SHALL proceed to Nix installation inside WSL

#### Scenario: WSL not installed
- **WHEN** `wsl.exe --status` fails
- **THEN** the installer SHALL offer to install WSL2 and the Ubuntu distribution

### Requirement: WSL setup confirmation gate
Before enabling WSL 2 on native Windows, the installer SHALL present the standard per-step confirmation prompt, describing that WSL 2 and the Ubuntu distribution will be installed and that an administrator (UAC) prompt will appear. Declining SHALL abort before any system modification. When WSL is already installed, no WSL setup confirmation SHALL be shown and the installer SHALL proceed to the next step.

#### Scenario: WSL setup confirmation declined
- **WHEN** WSL is absent and the user declines the WSL setup confirmation
- **THEN** the installer SHALL abort without enabling WSL or installing any distribution

#### Scenario: WSL setup confirmation accepted
- **WHEN** WSL is absent and the user accepts the WSL setup confirmation
- **THEN** the installer SHALL launch the elevated WSL installation

#### Scenario: WSL already installed
- **WHEN** WSL is already installed when the script runs from native Windows
- **THEN** no WSL setup confirmation SHALL be shown and the installer SHALL proceed to the next step

### Requirement: Elevated WSL2 and Ubuntu installation
When WSL is absent, the installer SHALL install WSL2 with the Ubuntu distribution via `wsl --install -d Ubuntu`, launched as an elevated process through `powershell.exe` (`Start-Process -Verb RunAs -Wait`) so that a UAC prompt is shown, and SHALL wait for the elevated process to finish.

#### Scenario: elevated install launched
- **WHEN** the user has accepted the WSL setup confirmation
- **THEN** the installer SHALL invoke `powershell.exe` to run `wsl --install -d Ubuntu` elevated and wait for it to complete before continuing

#### Scenario: elevated install fails
- **WHEN** the elevated WSL installation fails or cannot be launched
- **THEN** the installer SHALL print an error and exit with a non-zero status

### Requirement: Restart-and-rerun after WSL installation
The installer SHALL NOT persist installation progress state on the Windows path. After installing WSL, it SHALL inform the user that a system restart may be required and that re-running the script continues the installation.

#### Scenario: notice after WSL install
- **WHEN** the WSL installation step completes
- **THEN** the installer SHALL print a restart-and-re-run notice and exit successfully without attempting the Nix installation in the same run

#### Scenario: re-run continues where it left off
- **WHEN** the script is re-run after the restart (or immediately if no restart was needed)
- **THEN** WSL detection SHALL succeed and the flow SHALL continue with Nix installation without repeating the WSL setup

### Requirement: Ubuntu distribution ensured
The installer SHALL ensure the Ubuntu WSL distribution exists before executing commands inside WSL. If WSL is installed but the Ubuntu distribution is missing, the installer SHALL install it via `wsl --install -d Ubuntu`.

#### Scenario: Ubuntu already present
- **WHEN** WSL is installed and the Ubuntu distribution exists
- **THEN** no distribution installation SHALL be performed

#### Scenario: Ubuntu missing
- **WHEN** WSL is installed but no Ubuntu distribution exists
- **THEN** the installer SHALL install the Ubuntu distribution via `wsl --install -d Ubuntu` before continuing

### Requirement: Single-user Nix installation inside WSL from native Windows
When run from native Windows with WSL ready, the installer SHALL install Nix single-user inside the Ubuntu WSL distribution by piping the official nixos.org installer into `sh` with `--no-daemon`, executed via `wsl -d Ubuntu`. If Nix is already present in the distribution, the step SHALL be skipped.

#### Scenario: Nix absent in the distro
- **WHEN** Nix is not present inside the Ubuntu WSL distribution
- **THEN** the installer SHALL run the official single-user Nix installer (`--no-daemon`) inside `wsl -d Ubuntu`

#### Scenario: Nix already installed in the distro
- **WHEN** Nix is already present inside the Ubuntu WSL distribution
- **THEN** the Nix installation step SHALL be skipped with an informational message

### Requirement: alice installation inside WSL from native Windows
After Nix is available in WSL, the installer SHALL install the alice CLI inside the Ubuntu WSL distribution by sourcing `~/.nix-profile/etc/profile.d/nix.sh` and running `nix profile add <flake-ref>#alice` via `wsl -d Ubuntu`, because the non-login shell used by `wsl.exe` does not source the Nix profile. When invoked from native Windows, the remote flake URL SHALL be used because the local checkout path is not valid inside WSL. When the profile inside the distribution already contains an alice entry installed by this installer, the installer SHALL remove it before the add, so upgrading across flake references succeeds.

#### Scenario: alice installed via nix profile inside WSL
- **WHEN** Nix is installed inside WSL and alice is not yet installed
- **THEN** the installer SHALL source `~/.nix-profile/etc/profile.d/nix.sh` and run `nix profile add` for the alice flake package inside `wsl -d Ubuntu`

#### Scenario: remote flake reference used from native Windows
- **WHEN** `install.sh` is run from native Windows
- **THEN** alice SHALL be installed from the remote flake reference `git+https://github.com/john-craig/alice-module.git#alice` rather than the local checkout path

#### Scenario: stale alice entry inside WSL is replaced
- **WHEN** the profile inside the Ubuntu WSL distribution contains an alice entry installed from a different flake reference
- **THEN** the installer SHALL remove the stale entry before installing alice from the current reference, rather than failing with a profile file conflict

### Requirement: Flakes enabled inside WSL from native Windows
When installing from native Windows, the installer SHALL enable the `nix-command` and `flakes` experimental features for the Nix installation inside the Ubuntu WSL distribution (user-level `~/.config/nix/nix.conf` inside the distro), not on the Windows-side filesystem. Already-configured features SHALL be left untouched.

#### Scenario: fresh Nix install inside WSL
- **WHEN** Nix is installed inside the Ubuntu WSL distribution from native Windows
- **THEN** `~/.config/nix/nix.conf` inside the distro SHALL contain `experimental-features = nix-command flakes`

#### Scenario: features already enabled
- **WHEN** the distro's nix configuration already enables both experimental features
- **THEN** no configuration change SHALL be made

### Requirement: Plain single-user Nix inside an existing WSL shell
When `install.sh` is run inside an existing WSL environment, the installer SHALL install plain single-user Nix directly in that distro (identical to the native Linux path) instead of requiring NixOS-WSL manual setup. When run inside NixOS-WSL, where Nix is preinstalled, the Nix step SHALL be skipped.

#### Scenario: plain WSL distro without Nix
- **WHEN** `install.sh` runs inside a non-NixOS WSL distro that has no Nix
- **THEN** Nix SHALL be installed single-user (`--no-daemon`) directly in that distro

#### Scenario: NixOS-WSL
- **WHEN** `install.sh` runs inside NixOS-WSL
- **THEN** the Nix installation step SHALL be skipped because Nix is already present

### Requirement: Idempotent Windows flow
Re-running `install.sh` on Windows SHALL skip steps that are already complete (WSL setup, Ubuntu distribution, Nix, alice) and only perform outstanding work.

#### Scenario: fully installed system
- **WHEN** `install.sh` is re-run after a fully successful Windows installation
- **THEN** every step SHALL be reported as already satisfied and the script SHALL exit successfully without modifying the system

#### Scenario: partial progress
- **WHEN** `install.sh` is re-run after a run that completed WSL setup but not Nix
- **THEN** WSL setup SHALL be skipped and the flow SHALL resume at Nix installation

### Requirement: WSL-mediated uninstall from native Windows
Running `install.sh --uninstall` from native Windows SHALL NOT exit with guidance. It SHALL uninstall alice and Nix inside the Ubuntu WSL distribution by driving commands through `wsl.exe -d Ubuntu`: alice is removed from the Nix profile of the distro's default user, and the system-level Nix removal (store, config, build users) runs as root. Steps whose artifacts are already absent SHALL be skipped with an informational message.

#### Scenario: full uninstall from Git Bash
- **WHEN** `install.sh --uninstall` is run from Git Bash with WSL and the Ubuntu distribution ready and alice + Nix installed
- **THEN** alice SHALL be removed from the user's Nix profile inside the distro and Nix SHALL be removed from the distro, driven via `wsl.exe -d Ubuntu`

#### Scenario: alice not installed
- **WHEN** the distro has Nix but no alice entry in the Nix profile
- **THEN** the alice removal step SHALL be skipped with an informational message and the Nix removal SHALL proceed

#### Scenario: Nix not installed
- **WHEN** the distro has no Nix installation
- **THEN** the Nix removal step SHALL be skipped with an informational message and the uninstall SHALL complete successfully

### Requirement: Graceful no-op when WSL is absent on uninstall
When `--uninstall` is run from native Windows and WSL is not installed, or the Ubuntu distribution is not present, the uninstaller SHALL complete successfully with an informational message instead of failing.

#### Scenario: WSL absent
- **WHEN** `install.sh --uninstall` is run from native Windows and `wsl.exe --status` fails
- **THEN** the uninstaller SHALL report there is nothing to uninstall and exit successfully

#### Scenario: Ubuntu distribution absent
- **WHEN** WSL is installed but the Ubuntu distribution is not present
- **THEN** the uninstaller SHALL report there is nothing to uninstall and exit successfully

### Requirement: Ubuntu distribution removal prompt
On the native Windows uninstall path, the installer SHALL ask whether to also uninstall the Ubuntu WSL distribution itself. The prompt SHALL default to "no", and it SHALL warn that unregistering deletes the entire Ubuntu distribution and all data in it. When declined (the default), only the in-distro alice and Nix removal SHALL run. When accepted, the in-distro removal steps SHALL be skipped and the Ubuntu distribution SHALL be unregistered via `wsl.exe --unregister Ubuntu`.

#### Scenario: prompt declined (default)
- **WHEN** the user declines the Ubuntu-distribution removal prompt
- **THEN** the Ubuntu distribution SHALL remain registered and only alice and Nix SHALL be removed inside it

#### Scenario: prompt accepted
- **WHEN** the user accepts the Ubuntu-distribution removal prompt
- **THEN** the installer SHALL skip the in-distro alice/Nix removal and unregister the Ubuntu distribution via `wsl.exe --unregister Ubuntu`

### Requirement: --uninstall-wsl flag
`install.sh` SHALL accept an `--uninstall-wsl` flag that answers the Ubuntu-distribution removal prompt affirmatively without prompting. The flag SHALL only be valid together with `--uninstall`; using it alone SHALL produce a usage error. The flag SHALL only be honored on the native Windows platform; on Linux, WSL, or macOS it SHALL produce an error explaining that WSL removal can only be driven from native Windows.

#### Scenario: flag skips the prompt
- **WHEN** `install.sh --uninstall --uninstall-wsl` is run from Git Bash with the Ubuntu distribution present
- **THEN** no removal prompt SHALL be shown and the Ubuntu distribution SHALL be unregistered

#### Scenario: flag without --uninstall
- **WHEN** `install.sh --uninstall-wsl` is run without `--uninstall`
- **THEN** the script SHALL exit with a usage error

#### Scenario: flag on a non-Windows platform
- **WHEN** `install.sh --uninstall --uninstall-wsl` is run on Linux, WSL, or macOS
- **THEN** the script SHALL exit with an error explaining that WSL removal can only be performed from native Windows
