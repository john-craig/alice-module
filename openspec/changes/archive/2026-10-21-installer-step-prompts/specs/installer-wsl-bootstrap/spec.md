## REMOVED Requirements

### Requirement: Approval and confirmation gates before WSL setup
**Reason**: The manager-approval prompt that gated all installs is removed; system modifications are now confirmed individually by the standard per-step confirmation gates (see `installer-confirmation-prompts`), which also cover WSL setup.
**Migration**: The WSL setup confirmation itself is retained, replaced by the "WSL setup confirmation gate" requirement below; only the manager-approval mandate (and its "manager approval declined" scenario) is gone.

## ADDED Requirements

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
