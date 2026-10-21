# Installer Confirmation Prompts Specification

## Purpose

Defines the confirmation gates of the `install.sh` bootstrapper: every installation step that modifies the user's system asks for consent immediately before running, already-satisfied steps skip without prompting, declining aborts before that step touches the system, and `-y`/`--yes` auto-accepts the prompts on the install path only.

## Requirements

### Requirement: Confirmation before each system-modifying installation step
Immediately before performing an installation step that modifies the user's system, the installer SHALL present an interactive confirmation prompt that describes what the step will do. This SHALL apply to every system-modifying step on every platform: enabling WSL 2 on native Windows, installing a WSL distribution, installing Nix on Linux, WSL, or macOS (naming single- vs multi-user mode where applicable), installing Nix inside the Ubuntu WSL distribution from native Windows, enabling the `nix-command` and `flakes` experimental features (host-side and inside WSL), and installing the alice CLI into the Nix profile (host-side and inside WSL, naming the flake reference used).

#### Scenario: Nix install prompted
- **WHEN** Nix is not installed on Linux, WSL, or macOS and the installer is about to run the Nix installer
- **THEN** the installer SHALL describe the Nix installation (including the installation mode and what it creates) and ask for confirmation before running it

#### Scenario: Nix install inside WSL prompted from Windows
- **WHEN** the script runs from native Windows and Nix is not yet installed inside the Ubuntu WSL distribution
- **THEN** the installer SHALL describe the in-distro Nix installation and ask for confirmation before running it

#### Scenario: alice install prompted
- **WHEN** alice is about to be installed into a Nix profile
- **THEN** the installer SHALL name the flake reference it will install from and ask for confirmation before modifying the profile

#### Scenario: experimental features prompted
- **WHEN** the `nix-command` and `flakes` experimental features are not yet configured
- **THEN** the installer SHALL describe the configuration change (which nix.conf is written and that the Nix daemon may be restarted) and ask for confirmation before writing it

### Requirement: Already-satisfied steps are not prompted
Confirmation prompts SHALL appear only for work that is about to be performed. A step detected as already satisfied — an existing functional Nix installation, already-configured experimental features, or an alice installation that is present or skipped to avoid a profile conflict — SHALL be skipped with an informational message and SHALL NOT prompt.

#### Scenario: Nix already installed
- **WHEN** Nix is already installed and functional
- **THEN** the Nix step SHALL be skipped with an informational message and no confirmation prompt

#### Scenario: idempotent re-run
- **WHEN** the script is re-run after a fully successful installation
- **THEN** no confirmation prompt SHALL be shown and the script SHALL complete successfully without modifying the system

### Requirement: Declining a step aborts before it modifies the system
When the user declines a confirmation prompt, the installer SHALL abort with a non-zero exit status before the declined step performs any modification, and SHALL print guidance that re-running the script resumes with the completed steps skipped. Modifications performed by steps the user accepted earlier in the same or a previous run SHALL be retained.

#### Scenario: decline at the Nix step
- **WHEN** the user declines the Nix installation confirmation
- **THEN** the installer SHALL exit non-zero without downloading or running the Nix installer

#### Scenario: earlier steps retained after a decline
- **WHEN** the user accepts the Nix installation but declines the alice installation confirmation
- **THEN** the installer SHALL exit non-zero and the Nix installation SHALL remain in place

### Requirement: -y/--yes auto-accepts installation prompts only
`install.sh` SHALL accept `-y` and `--yes` as equivalent flags that auto-accept every confirmation prompt on the installation path, logging each auto-accepted step. The flags SHALL NOT affect the uninstall confirmation prompts: those SHALL remain interactive in every mode, so silent uninstalls stay impossible.

#### Scenario: unattended install
- **WHEN** `install.sh -y` (or `--yes`) is run and steps would otherwise prompt
- **THEN** each step SHALL proceed without waiting for input and the run SHALL log the auto-acceptance

#### Scenario: uninstall prompts stay interactive
- **WHEN** `install.sh --uninstall` is run together with `-y`/`--yes`
- **THEN** the uninstall confirmation prompts SHALL still be presented and SHALL NOT be auto-accepted
