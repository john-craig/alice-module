# Proposal: installer-step-prompts

## Why

The installer's single manager-approval prompt gates the whole run with one organizational-policy question while giving users no visibility into — or control over — the individual system modifications the script performs. Per-step confirmation prompts make each modification explicit and declineable, and a `-y`/`--yes` flag keeps unattended runs possible.

## What Changes

- The manager-approval ("Open Source Software Notice") prompt is removed from all install paths; no approval gate precedes the installation anymore.
- Every installation step that modifies the user's system now presents a confirmation prompt immediately before running, describing what the step will do: enabling WSL 2 on native Windows, installing a WSL distribution, installing Nix (single- or multi-user on Linux/WSL, multi-user on macOS, single-user inside WSL from Windows), enabling the `nix-command`/`flakes` experimental features (host-side and inside WSL), and installing the alice CLI into the Nix profile (host-side and inside WSL).
- The Ubuntu-distribution install on the Windows path (WSL present, distro missing) gains a confirmation prompt; previously only WSL enablement prompted.
- Steps detected as already satisfied (Nix present, features configured, alice present or skipped due to a profile conflict) are skipped with an informational message and no prompt, keeping idempotent re-runs prompt-free.
- Declining a prompt aborts with a non-zero exit before the declined step performs any modification, with guidance to re-run; work completed by earlier steps is retained (the flow is stateless).
- `-y` (new short form) and `--yes` (re-purposed) auto-accept every installation-path confirmation prompt, logging each auto-accepted step. Uninstall confirmation prompts remain interactive in every mode — silent uninstalls stay impossible.

## Capabilities

### New Capabilities

- `installer-confirmation-prompts`: per-step confirmation gates for every system-modifying `install.sh` step — prompt content, skip-when-satisfied semantics, abort-on-decline behavior, and the `-y`/`--yes` auto-accept flag (install path only).

### Modified Capabilities

- `installer-wsl-bootstrap`: the pre-WSL-setup gate no longer presents the manager-approval prompt that used to gate all installs; WSL setup (and Ubuntu distribution installation) is confirmed by the standard per-step prompt instead.

## Impact

- `install.sh`: `confirm_approval()` removed; new `confirm_step <label> <description>` helper; prompts added in `install_wsl_ubuntu` (both the WSL-enablement and distro-install paths), `install_nix_linux`, `install_nix_macos`, `install_nix_windows`, `ensure_flakes_enabled`, `ensure_flakes_enabled_wsl`, `install_alice`, and `install_alice_windows`; flag parsing accepts `-y` as an alias for `--yes`; header comments updated.
- `README.md`: Installation section describes the per-step prompts and the `-y`/`--yes` flag.
- No changes to flake outputs, modules, or packages; uninstall paths are unchanged.
