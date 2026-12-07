# installer-alice-source Specification

## Purpose
TBD - created by archiving change https-installer-refs. Update Purpose after archive.

## Requirements

### Requirement: Remote flake reference is the public mirror over HTTPS
Whenever `install.sh` installs alice from a remote reference — piped execution without a local checkout, or any installation driven from native Windows — the reference SHALL be `git+https://github.com/john-craig/alice-module.git`, the public alice-module mirror on github.com fetched anonymously over HTTPS. Installing alice from a remote reference SHALL NOT require SSH keys or any credential, and the script's usage header SHALL direct users to clone the public mirror over HTTPS rather than an internal URL.

#### Scenario: Piped execution installs from the mirror
- **WHEN** `install.sh` is executed without a local checkout (for example piped from `curl`)
- **THEN** alice SHALL be installed from `git+https://github.com/john-craig/alice-module.git#alice` without SSH keys or credentials

#### Scenario: Usage header names the public clone URL
- **WHEN** a user reads the usage header of `install.sh`
- **THEN** the documented clone command SHALL use `https://github.com/john-craig/alice-module.git`

### Requirement: Local checkout takes precedence when present
When `install.sh` runs from a directory containing `flake.nix` (a clone), the alice installation SHALL use the local checkout path as the flake reference instead of the remote URL. From native Windows the remote reference SHALL always be used, because the local checkout path is a Windows path that does not exist inside the WSL distribution.

#### Scenario: Run from a clone
- **WHEN** `install.sh` runs from a checkout of this repository on Linux, WSL, or macOS
- **THEN** alice SHALL be installed from the local checkout directory rather than the remote reference

#### Scenario: Run from native Windows
- **WHEN** `install.sh` runs from Git Bash on native Windows, even from a local checkout
- **THEN** alice SHALL be installed inside the Ubuntu WSL distribution from the remote mirror reference

### Requirement: Existing alice profile entries are replaced across flake references
When the user's Nix profile — host-side, or inside the Ubuntu WSL distribution on the Windows path — already contains an alice entry installed by this installer (an alice-owned provider), re-running the installer SHALL replace that entry: the existing entry SHALL be removed before the new one is added, so upgrading across flake references (for example from the former `git+ssh` internal URL to the public mirror) succeeds instead of failing with a profile file conflict. An alice entry provided by another package (for example a home-manager environment) SHALL still be skipped with an identifying message, not replaced.

#### Scenario: Entry installed from an older flake reference
- **WHEN** the profile contains an alice entry installed from a different flake reference than the one the installer is using
- **THEN** the installer SHALL remove the stale entry and install alice from the current reference, rather than failing with a profile file conflict

#### Scenario: Foreign provider still skipped
- **WHEN** another package in the profile (for example a home-manager environment) provides the `alice` executable
- **THEN** the installer SHALL skip the alice installation with a message identifying the providing package, and the existing installation SHALL remain usable
