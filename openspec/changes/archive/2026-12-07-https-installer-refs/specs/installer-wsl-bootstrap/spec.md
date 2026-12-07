## MODIFIED Requirements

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
