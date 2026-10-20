# Design: windows-wsl-bootstrap

## Context

`install.sh` currently handles three platforms. On native Windows (`uname -s` matching `MSYS`/`MINGW`/`CYGWIN`, i.e. Git Bash) it dies; inside WSL it prints manual NixOS-WSL import instructions and dies (`install_nix_wsl`, install.sh:152). The rest of the script already has a working single-user Linux Nix flow (`install_nix_linux`), a flakes enabler (`ensure_flakes_enabled`), and an idempotent alice installer (`install_alice`).

The alice-extension repo implements the Windows flow to emulate in `src/commands/installNix.ts` (WSL detect → elevated `wsl --install -d Ubuntu` → single-user Nix inside `wsl -d Ubuntu`) and `src/commands/installAliceCli.ts` (source `nix.sh`, `nix profile install <flake>#alice` inside `wsl -d Ubuntu`). See proposal.md for motivation.

## Goals / Non-Goals

**Goals:**

- `install.sh` run from Git Bash on Windows completes the full bootstrap: WSL2 + Ubuntu (with UAC elevation) → Nix single-user inside Ubuntu → alice inside Ubuntu, with restart-and-re-run handling in between.
- Running inside any WSL distro installs plain single-user Nix directly (drop the NixOS-WSL-only requirement).
- Keep the script idempotent and stateless across re-runs/reboots.

**Non-Goals:**

- Supporting `--uninstall` from native Windows (guided message instead — see Decisions).
- Distro choice/configuration: Ubuntu is hardcoded, matching the emulated installer.
- WSL1 support, `wsl --set-default-version` handling, or manual `dism`/`bcdedit` feature enablement (all delegated to `wsl --install`).
- Installing NixOS-WSL automatically (the previous manual path is removed, but existing NixOS-WSL installs keep working since Nix is preinstalled there).

## Decisions

### D1: New `windows` platform in `detect_os`, discrete WSL commands (no re-exec)

`detect_os()` returns `windows` for `CYGWIN*|MINGW*|MSYS*` instead of dying. The `windows` branch gets its own install functions that drive `wsl.exe` directly (`wsl -d Ubuntu -- sh -c '<cmd>'`), mirroring the alice-extension commands one-to-one.

*Alternative considered:* after setting up WSL, translate the script path with `wslpath` and re-exec the whole script inside `wsl -d Ubuntu`, letting the existing `wsl`/`linux` flow run natively. Rejected: it requires path translation, a mechanism to avoid double prompts (`confirm_approval` would run on both sides), and forcing the flake ref away from the `/mnt/c` checkout (slow drvfs evaluation). Discrete commands are a faithful emulation, keep Windows-specific logic isolated, and match the reference implementation's mechanics exactly.

### D2: WSL detection via `wsl.exe --status` exit code

`wsl_present()` runs `wsl.exe --status >/dev/null 2>&1`; exit 0 means WSL is installed. This matches `isWslPresent()` in alice-extension `installNix.ts:107-114`. `wsl.exe` stdout is UTF-16LE and garbles bash capture, so output is always discarded and only the exit code is used. A `command -v wsl.exe` check first gives a clear error on Windows versions without WSL tooling.

### D3: Elevation via `Start-Process -Verb RunAs -Wait` through powershell.exe

WSL installation runs `powershell.exe -NoProfile -Command "Start-Process wsl -ArgumentList '--install -d Ubuntu' -Verb RunAs -Wait"` (identical to alice-extension `installNix.ts:79`). The UAC decline or launch failure surfaces as a non-zero powershell exit, which is reported as an error. `--install` handles all feature enablement (VirtualMachinePlatform etc.); no `dism`/`bcdedit` logic is replicated.

### D4: Stateless restart-and-rerun, no persisted progress

After a successful WSL install the script prints a notice ("a system restart may be required; launch Ubuntu once to create your Linux user if prompted; re-run this script to continue") and exits 0 without attempting the Nix install in the same run — matching the extension's "restart and re-run" behavior and its design rationale (stateless re-detection, no persisted state). On re-run, `wsl_present()` succeeds and the flow resumes at Nix.

### D5: Ubuntu distro ensured before use

Because `wsl --status` can succeed while no Ubuntu distro exists, the flow probes `wsl.exe -d Ubuntu -- true` before running install commands. If the probe fails, run `wsl.exe --install -d Ubuntu` directly (distro-only install does not require elevation once WSL is enabled); on failure, fall back to the elevated pattern from D3. All in-WSL commands hardcode `-d Ubuntu`, matching the reference installer.

### D6: In-WSL steps run as discrete `wsl -d Ubuntu -- sh -c` commands

- **Nix:** skip if `wsl -d Ubuntu -- sh -c 'test -x "$HOME/.nix-profile/bin/nix"'` succeeds (mirrors `isNixInstalledInWsl()`, installAliceCli.ts:75-82); require `curl` inside the distro (die with `apt-get install curl` hint, consistent with the Linux path); then `wsl -d Ubuntu -- sh -c "curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install | sh -s -- --no-daemon"` (mirrors installNix.ts:103).
- **Flakes:** a compact in-WSL equivalent of `ensure_flakes_enabled` appends `experimental-features = nix-command flakes` to `~/.config/nix/nix.conf` inside the distro when not already configured (single-user Nix has no daemon, user-level conf needs no sudo). The host-side `ensure_flakes_enabled` is *not* invoked on the `windows` path — it would write to the Windows-side home directory.
- **alice:** `wsl -d Ubuntu -- sh -c '. ~/.nix-profile/etc/profile.d/nix.sh && nix profile add <FLAKE_REF>#alice'` (mirrors installAliceCli.ts:50, keeping `nix profile add` as used by this repo). Sourcing `nix.sh` is required because `wsl.exe -- sh -c` is a non-login, non-interactive shell that does not source `~/.profile`.

### D7: Remote flake reference forced on the Windows path

On the `windows` path the local `REPO_DIR` is a Windows path (e.g. `C:/Users/...`) that does not exist inside WSL, so alice is installed from the remote `git+ssh://git@github.ibm.com/alice-workspaces/alice-module.git` reference (same URL alice-extension uses, already defined at install.sh:43). The in-WSL and Linux/macOS paths keep the existing local-checkout-first logic.

### D8: In-WSL path reuses the Linux flow

`install_nix_wsl()` (manual NixOS-WSL instructions) is deleted. The main dispatch sends `wsl` to `install_nix_linux` (single-user install works in any WSL distro; NixOS-WSL and pre-provisioned distros are skipped by the existing `nix_is_installed` check). `ensure_flakes_enabled` is already WSL-safe for this path: with single-user Nix it writes `~/.config/nix/nix.conf` without sudo, and the daemon restart is guarded by `systemctl is-active`. Uninstall dispatch is unchanged (`linux|wsl) uninstall_nix_linux`).

### D9: `--uninstall` from native Windows prints guidance

`--uninstall` on the `windows` platform prints "run `wsl -d Ubuntu`, then re-run `bash install.sh --uninstall` inside the distro" and exits. Wiring the destructive, sudo-interactive Linux uninstall through `wsl.exe` stdin was considered and rejected — the confirmation prompts and `rm -rf` output belong in a real distro shell.

### D10: MSYS argument-mangling guard

Git Bash/MSYS rewrites POSIX-looking arguments when invoking native executables. All `wsl.exe`/`powershell.exe` invocations are prefixed with `MSYS_NO_PATHCONV=1` (harmless on other platforms) to keep arguments like `--install -d Ubuntu` and the embedded `sh -c` strings intact.

## Risks / Trade-offs

- [UAC prompt declined or elevation blocked by policy] → powershell exits non-zero; the script reports the failure and exits without partial changes. The flow remains re-runnable.
- [`wsl --status` exit-code semantics vary across Windows builds] → same detection basis as the emulated installer; a fresh `wsl --install` re-run is harmless, so worst case the user re-runs once more.
- [Fresh Ubuntu distro not initialized (OOBE user creation pending) when install commands run] → the restart notice tells the user to launch Ubuntu once to create their Linux user before re-running; the distro probe (`wsl -d Ubuntu -- true`) fails cleanly until the distro is usable.
- [git+ssh flake fetch from inside WSL requires SSH keys in the distro] → Windows-side keys are not shared into WSL by default. The Windows next-steps output calls this out (same limitation exists in the alice-extension flow).
- [`wsl --install -d Ubuntu` requires a fairly recent Windows 10 / Windows 11] → a missing `wsl.exe` or failing `--status` on old builds produces the clearest available error; no legacy `dism` fallback is provided (non-goal).
- [Behavior change for in-WSL users: plain Nix install instead of NixOS-WSL guidance] → intentional (proposal); existing NixOS-WSL users are unaffected because their Nix is preinstalled and skipped.

## Migration Plan

Single-file change plus docs; no data or API migration. Rollback is reverting `install.sh` and the README section. Users who previously followed the NixOS-WSL manual instructions remain functional (Nix preinstalled → steps skipped).

## Open Questions

- Whether to allow overriding the target WSL distro via an environment variable (default stays `Ubuntu`); can be added later without changing the default behavior specified here.
