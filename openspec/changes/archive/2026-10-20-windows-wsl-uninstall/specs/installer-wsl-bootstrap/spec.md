## ADDED Requirements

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
