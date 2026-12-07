#!/usr/bin/env bash
# install.sh — Bootstrap Nix and install the alice-module CLI
#
# Supported platforms
# -------------------
#   Linux   — single-user Nix installation by default (multi-user if already present)
#   WSL     — plain single-user Nix installation, like native Linux (a
#             preinstalled Nix, e.g. in NixOS-WSL, is detected and skipped)
#   macOS   — multi-user Nix installation via https://nixos.org/download/
#   Windows — run from Git Bash: sets up WSL 2 with the Ubuntu distribution
#             (elevated `wsl --install -d Ubuntu`, UAC prompt), then installs
#             Nix (single-user) and alice inside it. A restart may be needed;
#             re-run the script afterwards to continue. `--uninstall` from
#             Git Bash removes them again, optionally unregistering the
#             Ubuntu distribution (`--uninstall-wsl`).
#
# Usage
# -----
#   git clone https://github.com/john-craig/alice-module.git
#   bash alice-module/install.sh
#   bash alice-module/install.sh -y            # auto-accept the per-step
#                                 # confirmation prompts (WSL setup, Nix
#                                 # install, alice install)
#   bash alice-module/install.sh --uninstall   # remove alice and Nix from the system
#   bash alice-module/install.sh --uninstall --uninstall-wsl
#                                 # also unregister the Ubuntu WSL distribution
#                                 # (Windows only; deletes the whole distro)
#
# Every installation step that modifies the system (WSL setup, Nix install,
# experimental-features config, alice install) asks for confirmation before
# it runs; -y/--yes auto-accepts these prompts. The uninstall confirmation
# prompts are always interactive; --yes never skips them.
#
# The script is idempotent: re-running it after a successful install is safe.

set -euo pipefail

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
BOLD='\033[1m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
RESET='\033[0m'

info()    { printf "${BOLD}[alice-install]${RESET} %s\n"         "$*"; }
success() { printf "${BOLD}${GREEN}[alice-install]${RESET} %s\n" "$*"; }
warn()    { printf "${BOLD}${YELLOW}[alice-install]${RESET} %s\n" "$*" >&2; }
die()     { printf "${BOLD}${RED}[alice-install] ERROR:${RESET} %s\n" "$*" >&2; exit 1; }

# Absolute path to this repo (works whether the script is piped or run directly)
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)"

# The flake reference used for `nix run` / `nix profile install`.
# When running from a local clone we use the repo dir; otherwise the upstream URL.
# The remote URL is also used for every install driven from native Windows:
# the local checkout path is a Windows path that does not exist inside WSL.
# The remote reference is the public alice-module mirror on github.com, fetched
# over plain HTTPS — no SSH keys or credentials are required.
FLAKE_REF_REMOTE="git+https://github.com/john-craig/alice-module.git"

if [ -f "$REPO_DIR/flake.nix" ]; then
  FLAKE_REF="$REPO_DIR"
else
  FLAKE_REF="$FLAKE_REF_REMOTE"
fi

# Non-interactive mode (-y/--yes): auto-accept the per-step confirmation
# prompts for every installation step that modifies the system (WSL setup,
# Nix install, experimental-features config, alice install). The uninstall
# prompts are never skipped — silent uninstalls must stay impossible.
ASSUME_YES=0

# ---------------------------------------------------------------------------
# Per-step confirmation prompt
#
# confirm_step <label> <description>
#
# Ask the user to confirm an installation step that modifies the system.
# <label> is a short gerund phrase naming the step ("installing Nix on
# Linux"); it is used in the --yes log line and the cancellation error.
# <description> is the full text printed above the "Proceed?" prompt,
# explaining what the step will do. Auto-accepted with -y/--yes.
# ---------------------------------------------------------------------------
confirm_step() {
  if [ "$ASSUME_YES" -eq 1 ]; then
    info "Auto-accepted with --yes: ${1}."
    return 0
  fi

  printf "\n"
  printf "%s\n" "$2"
  printf "\n"
  printf "Proceed? [y/N] "

  local answer
  read -r answer </dev/tty
  case "$answer" in
    [yY]|[yY][eE][sS]) ;;
    *) die "Installation cancelled before ${1}. Re-run the script to try again — completed steps are skipped." ;;
  esac
  printf "\n"
}

# ---------------------------------------------------------------------------
# OS detection
# ---------------------------------------------------------------------------
detect_os() {
  case "$(uname -s)" in
    Linux*)
      # Distinguish WSL from native Linux
      if grep -qi microsoft /proc/version 2>/dev/null || \
         grep -qi wsl       /proc/version 2>/dev/null; then
        echo "wsl"
      else
        echo "linux"
      fi
      ;;
    Darwin*) echo "macos" ;;
    # Git Bash / Cygwin / MSYS on native Windows — the installer bootstraps
    # WSL 2 + Ubuntu itself (see the Windows section below).
    CYGWIN*|MINGW*|MSYS*) echo "windows" ;;
    *) die "Unsupported operating system: $(uname -s)" ;;
  esac
}

# ---------------------------------------------------------------------------
# Check whether Nix is already installed and functional
# ---------------------------------------------------------------------------
nix_is_installed() {
  command -v nix >/dev/null 2>&1 && nix --version >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Detect whether an existing Nix installation is multi-user (daemon) mode
# ---------------------------------------------------------------------------
nix_is_multiuser() {
  # Linux: nixbld group exists and nix-daemon unit is present
  if getent group nixbld >/dev/null 2>&1 && \
     { systemctl list-unit-files nix-daemon.service >/dev/null 2>&1 || \
       [ -f /etc/systemd/system/nix-daemon.service ]; }; then
    return 0
  fi
  # macOS: daemon LaunchDaemon plist is present
  if [ -f /Library/LaunchDaemons/org.nixos.nix-daemon.plist ]; then
    return 0
  fi
  return 1
}

# ---------------------------------------------------------------------------
# Linux — single-user Nix installation (multi-user if already present)
# ---------------------------------------------------------------------------
install_nix_linux() {
  # Source single-user profile so nix_is_installed() works in non-login shells
  # shellcheck disable=SC1091
  if [ -f "$HOME/.nix-profile/etc/profile.d/nix.sh" ]; then
    . "$HOME/.nix-profile/etc/profile.d/nix.sh"
  elif [ -f /etc/profile.d/nix.sh ]; then
    . /etc/profile.d/nix.sh
  fi

  if nix_is_installed; then
    info "Nix is already installed ($(nix --version)). Skipping."
    return
  fi

  # Require curl
  if ! command -v curl >/dev/null 2>&1; then
    die "curl is required but not found. Install it with your package manager, e.g.:\n  sudo apt-get install -y curl"
  fi

  if nix_is_multiuser; then
    if [ "$(id -u)" -ne 0 ] && ! command -v sudo >/dev/null 2>&1; then
      die "sudo is required for multi-user Nix installation but was not found."
    fi
    confirm_step "installing Nix (multi-user) on Linux" \
      "An existing multi-user Nix installation was detected.
This will install Nix (https://nixos.org), an open source package manager,
in multi-user mode: it creates /nix, a nixbld group with build users, and
a systemd nix-daemon service (sudo is required)."
    info "Installing Nix (multi-user) on Linux …"
    curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install | sh -s -- --daemon
    # shellcheck disable=SC1091
    if [ -f /etc/profile.d/nix.sh ]; then
      . /etc/profile.d/nix.sh
    fi
  else
    confirm_step "installing Nix (single-user) on Linux" \
      "This will install Nix (https://nixos.org), an open source package
manager, in single-user mode: it creates /nix and ~/.nix-profile for the
current user."
    info "Installing Nix (single-user) on Linux …"
    curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install | sh -s -- --no-daemon
    # shellcheck disable=SC1091
    if [ -f "$HOME/.nix-profile/etc/profile.d/nix.sh" ]; then
      . "$HOME/.nix-profile/etc/profile.d/nix.sh"
    fi
  fi

  if ! nix_is_installed; then
    die "Nix installation completed but 'nix' is still not on PATH.\n\
Please open a new shell and re-run this script, or source the Nix profile manually:\n\
  source ~/.nix-profile/etc/profile.d/nix.sh"
  fi

  success "Nix installed successfully ($(nix --version))."
}

# ---------------------------------------------------------------------------
# Windows — WSL 2 + Ubuntu bootstrap
#
# When run from native Windows (Git Bash / MSYS / Cygwin), the installer sets
# up WSL 2 with the Ubuntu distribution as a prerequisite (an elevated
# `wsl --install -d Ubuntu` via powershell.exe shows a UAC prompt), then
# installs Nix (single-user) and alice inside that distribution by running
# commands through `wsl.exe`. This mirrors the installer flow of the alice
# VS Code extension.
#
# WSL setup may require a system restart. The flow is stateless: no progress
# is persisted; the user simply re-runs the script and completed steps are
# detected and skipped.
# ---------------------------------------------------------------------------

# WSL distribution used for all WSL-side operations (the alice extension
# installer also hardcodes Ubuntu).
WSL_DISTRO="Ubuntu"

# Run a shell command inside the Ubuntu WSL distribution. MSYS_NO_PATHCONV=1
# stops Git Bash from rewriting POSIX-looking arguments when invoking native
# Windows executables.
wsl_sh() {
  MSYS_NO_PATHCONV=1 wsl.exe -d "$WSL_DISTRO" -- sh -c "$1"
}

# Report only the exit status of a command run inside the WSL distribution.
wsl_sh_ok() {
  wsl_sh "$1" >/dev/null 2>&1
}

# Run a shell command inside the Ubuntu WSL distribution as root. WSL allows
# launching as root without a password — used for the privileged uninstall
# steps, mirroring what the host-side uninstall does with sudo.
wsl_sh_root() {
  MSYS_NO_PATHCONV=1 wsl.exe -d "$WSL_DISTRO" -u root -- sh -c "$1"
}

# Detect whether WSL is installed. `wsl.exe --status` prints UTF-16LE text
# that garbles bash capture, so only its exit code is used.
wsl_present() {
  if ! command -v wsl.exe >/dev/null 2>&1; then
    die "wsl.exe was not found on PATH.\n\
WSL requires a recent Windows 10 or Windows 11; please update Windows,\n\
or run this script from inside an existing WSL shell."
  fi
  MSYS_NO_PATHCONV=1 wsl.exe --status >/dev/null 2>&1
}

# Install WSL 2 with the Ubuntu distribution from an elevated process
# (Start-Process -Verb RunAs shows the UAC prompt; -Wait blocks until it
# finishes). Mirrors the alice extension installer.
install_wsl_elevated() {
  info "Launching elevated WSL installation — accept the UAC prompt …"
  if ! MSYS_NO_PATHCONV=1 powershell.exe -NoProfile -Command \
       "Start-Process wsl -ArgumentList '--install -d $WSL_DISTRO' -Verb RunAs -Wait"; then
    die "WSL installation failed or was cancelled at the UAC prompt.\n\
Re-run this script to try again."
  fi
}

# Notice printed after WSL or the Ubuntu distribution has been installed:
# a restart may be required, Ubuntu must be launched once to create the
# Linux user, and the script must be re-run to continue.
print_wsl_restart_notice() {
  cat <<EOF

${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}
${BOLD}  WSL 2 and Ubuntu have been set up${RESET}
${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}

  1. A system restart may be required to finish the WSL setup.

  2. After restarting (or if no restart was needed), launch the Ubuntu
     terminal once — run "wsl -d $WSL_DISTRO" from PowerShell, or open
     "Ubuntu" from the Start menu — and create your Linux user if you
     are prompted to do so.

  3. Re-run this script to continue with the Nix and alice installation:

       bash alice-module/install.sh

  The installer is stateless — it detects what is already done and
  continues from there.

EOF
}

# Ensure WSL is installed and the Ubuntu distribution is usable. Exits the
# script (successfully) whenever WSL or the distribution was (re)installed,
# because a restart or a first launch may be required before anything can
# run inside the distro.
install_wsl_ubuntu() {
  if wsl_present; then
    info "WSL is already installed."
  else
    warn "WSL is not installed on this system."
    confirm_step "setting up WSL 2 with the $WSL_DISTRO distribution" \
      "This will enable WSL 2 and install the $WSL_DISTRO distribution on
your system. An administrator (UAC) prompt will appear to approve it."
    install_wsl_elevated
    print_wsl_restart_notice
    exit 0
  fi

  # WSL is installed — make sure the Ubuntu distribution exists and runs.
  if ! wsl_sh_ok true; then
    info "The $WSL_DISTRO WSL distribution is not installed."
    confirm_step "installing the $WSL_DISTRO WSL distribution" \
      "This will install the $WSL_DISTRO distribution for WSL. An
administrator (UAC) prompt may appear to approve it."
    info "Installing the $WSL_DISTRO distribution …"
    if ! MSYS_NO_PATHCONV=1 wsl.exe --install -d "$WSL_DISTRO"; then
      warn "Distribution install failed — retrying elevated …"
      install_wsl_elevated
    fi
    print_wsl_restart_notice
    exit 0
  fi

  info "The $WSL_DISTRO WSL distribution is ready."
}

# Install single-user Nix inside the Ubuntu WSL distribution (run from
# native Windows).
install_nix_windows() {
  if wsl_sh_ok 'test -x ~/.nix-profile/bin/nix'; then
    info "Nix is already installed inside $WSL_DISTRO. Skipping."
    return
  fi

  # Same curl requirement as the Linux path, checked inside the distro.
  if ! wsl_sh_ok 'command -v curl >/dev/null 2>&1'; then
    die "curl is required inside the $WSL_DISTRO WSL distribution but was not found.\n\
Open the Ubuntu shell and install it, then re-run this script:\n\
  sudo apt-get install -y curl"
  fi

  confirm_step "installing Nix (single-user) inside $WSL_DISTRO" \
    "This will install Nix (https://nixos.org), an open source package
manager, in single-user mode inside the $WSL_DISTRO WSL distribution: it
creates /nix and ~/.nix-profile for the WSL user."

  info "Installing Nix (single-user) inside $WSL_DISTRO …"
  if ! wsl_sh "curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install | sh -s -- --no-daemon"; then
    die "The Nix installer failed inside $WSL_DISTRO. See the output above."
  fi

  if ! wsl_sh_ok 'test -x ~/.nix-profile/bin/nix'; then
    die "Nix was installed inside $WSL_DISTRO but does not appear to be functional.\n\
Open the Ubuntu shell and re-run this script, or source the Nix profile:\n\
  . \$HOME/.nix-profile/etc/profile.d/nix.sh"
  fi

  success "Nix installed successfully inside $WSL_DISTRO."
}

# Enable the nix-command/flakes experimental features for the single-user
# Nix install inside the Ubuntu WSL distribution (user-level config, no
# daemon). The host-side ensure_flakes_enabled() must not be used on the
# Windows path — it would write to the Windows-side home directory.
ensure_flakes_enabled_wsl() {
  if wsl_sh_ok '[ -f /etc/nix/nix.conf ] && grep -q nix-command /etc/nix/nix.conf && grep -q flakes /etc/nix/nix.conf' \
     || wsl_sh_ok '[ -f ~/.config/nix/nix.conf ] && grep -q nix-command ~/.config/nix/nix.conf && grep -q flakes ~/.config/nix/nix.conf'; then
    info "Experimental features already configured inside $WSL_DISTRO."
    return
  fi

  confirm_step "enabling the Nix experimental features inside $WSL_DISTRO" \
    "This will set 'experimental-features = nix-command flakes' in the Nix
configuration (~/.config/nix/nix.conf) of the $WSL_DISTRO WSL
distribution. These features are required to install alice from a flake."

  info "Enabling Nix experimental features: nix-command flakes (inside $WSL_DISTRO) …"
  wsl_sh "mkdir -p ~/.config/nix; if [ -f ~/.config/nix/nix.conf ] && grep -q experimental-features ~/.config/nix/nix.conf; then sed -i 's/^experimental-features\s*=.*/experimental-features = nix-command flakes/' ~/.config/nix/nix.conf; else echo experimental-features = nix-command flakes >> ~/.config/nix/nix.conf; fi"
  success "Experimental features enabled inside $WSL_DISTRO."
}

# Resolve the store path providing bin/alice in the user's Nix profile inside
# the WSL distribution (see alice_profile_provider for the rationale).
alice_profile_provider_wsl() {
  wsl_sh 'p="$HOME/.nix-profile/bin/alice"
    if [ ! -e "$p" ] && [ -e "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/profile/bin/alice" ]; then
      p="${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/profile/bin/alice"
    fi
    if [ -e "$p" ]; then
      readlink "$p" 2>/dev/null || true
    fi' | tr -d '\r\n'
}

# Install the alice CLI inside the Ubuntu WSL distribution (run from native
# Windows). Always uses the remote flake reference: the local checkout path
# is a Windows path that does not exist inside WSL.
install_alice_windows() {
  info "Installing alice into the user Nix profile inside $WSL_DISTRO …"
  info "Flake reference: ${FLAKE_REF_REMOTE}#alice"

  local provider
  provider="$(alice_profile_provider_wsl)"
  if ! should_install_alice "$provider" "in the Nix profile inside $WSL_DISTRO"; then
    info "alice is already available — nothing to do."
    return 0
  fi

  confirm_step "installing alice into the Nix profile inside $WSL_DISTRO" \
    "This will install the alice CLI into the user Nix profile inside the
$WSL_DISTRO WSL distribution, from the flake reference
${FLAKE_REF_REMOTE}#alice (an existing installation — including one from
an older flake reference — is replaced)."

  # Replace an existing alice entry before adding: `nix profile add` upgrades
  # in place only when the entry was installed from the same flake reference
  # and fails with a file conflict otherwise (see install_alice).
  if [ -n "$provider" ]; then
    info "Replacing the existing alice profile entry inside $WSL_DISTRO (it may come from an older flake reference) …"
    wsl_sh ". \$HOME/.nix-profile/etc/profile.d/nix.sh && nix profile remove alice" \
      || warn "No removable profile entry named 'alice' found inside $WSL_DISTRO — continuing with the install."
  fi

  # `wsl.exe -- sh -c` runs a non-login, non-interactive shell that does not
  # source ~/.profile (where the single-user Nix installer registers PATH),
  # so the Nix profile script must be sourced explicitly.
  if ! wsl_sh ". \$HOME/.nix-profile/etc/profile.d/nix.sh && nix profile add ${FLAKE_REF_REMOTE}#alice"; then
    die "Failed to install alice inside $WSL_DISTRO.\n\
Check the output above — the flake is fetched over HTTPS from the public\n\
alice-module mirror on github.com, which needs no credentials; verify\n\
network access to github.com from inside the WSL distribution. If the output\n\
shows a profile conflict, remove the stale entry manually and re-run:\n\
  nix profile remove alice"
  fi

  success "alice installed inside $WSL_DISTRO."
}

# Post-install instructions for the Windows (WSL) flow.
print_next_steps_windows() {
  cat <<EOF

${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}
${GREEN}${BOLD}  alice-module installed successfully!${RESET}
${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}

Nix and alice are installed inside the $WSL_DISTRO WSL distribution.

Next steps:

  1. Open the Ubuntu WSL shell:
       wsl -d $WSL_DISTRO

  2. Ensure ~/.nix-profile/bin is on your PATH (added automatically by
     the Nix installer in login shells):
       export PATH="\$HOME/.nix-profile/bin:\$PATH"

  3. Create a workspace config in your project:
       alice init

  4. Provision the workspace:
       alice switch

  Note: alice is installed over HTTPS from the public alice-module mirror
  (${FLAKE_REF_REMOTE}) — no SSH keys or credentials are required.

  Re-running this script is safe: completed steps are skipped.

  Full documentation: ${FLAKE_REF_REMOTE}

EOF
}

# ---------------------------------------------------------------------------
# Windows — WSL-mediated uninstall
#
# `--uninstall` run from native Windows drives the uninstall through
# `wsl.exe`: alice and Nix are removed inside the Ubuntu distribution
# (alice as the distro's default user, Nix as root via `wsl.exe -u root`).
# Optionally the Ubuntu distribution itself can be unregistered
# (`wsl.exe --unregister Ubuntu`) — via a prompt (default: no) or the
# `--uninstall-wsl` flag. Unregistering deletes the entire distribution,
# so the in-distro removal steps are skipped when it is chosen.
# ---------------------------------------------------------------------------

# Ask whether the Ubuntu WSL distribution itself should also be uninstalled
# (default: no). Unregistering deletes the entire distribution and all data
# in it — not only alice and Nix.
confirm_uninstall_wsl() {
  printf "\n"
  printf "The Ubuntu WSL distribution itself can also be uninstalled.\n"
  printf "${BOLD}${RED}WARNING:${RESET} unregistering deletes the ENTIRE Ubuntu\n"
  printf "distribution and everything in it — not only alice and Nix.\n"
  printf "\n"
  printf "Also uninstall the $WSL_DISTRO WSL distribution? [y/N] "

  local answer
  read -r answer </dev/tty
  case "$answer" in
    [yY]|[yY][eE][sS]) ;;
    *) return 1 ;;
  esac
  printf "\n"
}

# Unregister the Ubuntu WSL distribution. This deletes the entire
# distribution filesystem — alice, Nix, and any other data in it.
uninstall_wsl_distro() {
  info "Unregistering the $WSL_DISTRO WSL distribution …"
  if ! MSYS_NO_PATHCONV=1 wsl.exe --unregister "$WSL_DISTRO"; then
    die "Failed to unregister the $WSL_DISTRO WSL distribution.\n\
See the output above."
  fi
  success "The $WSL_DISTRO WSL distribution has been unregistered."
}

# Remove alice from the Nix profile inside the Ubuntu WSL distribution
# (run from native Windows). Mirrors the host-side uninstall_alice.
uninstall_alice_windows() {
  if ! wsl_sh_ok 'test -x ~/.nix-profile/bin/nix'; then
    info "Nix is not installed inside $WSL_DISTRO — skipping alice profile removal."
    return
  fi

  # `wsl.exe -- sh -c` runs a non-login shell that does not source
  # ~/.profile, so the Nix profile script must be sourced explicitly.
  if ! wsl_sh ". \$HOME/.nix-profile/etc/profile.d/nix.sh && nix --extra-experimental-features nix-command profile list 2>/dev/null | grep -q '^Name: alice'"; then
    info "alice was not found in the Nix profile inside $WSL_DISTRO — nothing to remove."
    return
  fi

  info "Removing alice from the Nix profile inside $WSL_DISTRO …"
  if ! wsl_sh ". \$HOME/.nix-profile/etc/profile.d/nix.sh && nix --extra-experimental-features nix-command profile list 2>/dev/null | awk '/^Name:/ { print \$2 }' | grep '^alice' | head -1 | while read -r name; do nix --extra-experimental-features nix-command profile remove \$name; done"; then
    die "Failed to remove alice from the Nix profile inside $WSL_DISTRO.\n\
See the output above."
  fi

  success "alice removed from the Nix profile inside $WSL_DISTRO."
}

# Remove Nix from inside the Ubuntu WSL distribution (run from native
# Windows). Mirrors the host-side uninstall_nix_linux, executed as root via
# `wsl.exe -u root` (no sudo password needed).
uninstall_nix_windows() {
  if ! wsl_sh_ok 'test -d /nix'; then
    info "Nix does not appear to be installed inside $WSL_DISTRO (/nix not found). Skipping."
    return
  fi

  info "Uninstalling Nix inside $WSL_DISTRO …"

  # The removal runs as root, where $HOME resolves to /root — capture the
  # default user's home so their profile files are removed as well.
  local user_home
  user_home="$(wsl_sh 'echo $HOME')"
  case "$user_home" in
    ""|*[[:space:]]*)
      die "Could not determine a usable home directory inside $WSL_DISTRO."
      ;;
  esac

  # 1. Stop and disable the daemon (no-op without systemd/daemon)
  # 2. Remove Nix files (system-wide, default user, and root)
  # 3. Remove build users and group
  if ! wsl_sh_root "if command -v systemctl >/dev/null 2>&1; then systemctl stop nix-daemon.service 2>/dev/null || true; systemctl disable nix-daemon.socket nix-daemon.service 2>/dev/null || true; systemctl daemon-reload 2>/dev/null || true; fi; rm -rf /etc/nix /etc/profile.d/nix.sh /etc/tmpfiles.d/nix-daemon.conf /nix $user_home/.local/share/nix $user_home/.local/state/nix $user_home/.cache/nix $user_home/.nix-defexpr $user_home/.nix-profile $user_home/.nix-channels /root/.nix-channels /root/.nix-defexpr /root/.nix-profile /root/.cache/nix; for i in \$(seq 1 32); do userdel nixbld\$i 2>/dev/null || true; done; groupdel nixbld 2>/dev/null || true"; then
    die "Failed to remove Nix inside $WSL_DISTRO. See the output above."
  fi

  # 4. Advisory: leftover Nix stanzas in system-wide shell init files.
  wsl_sh_root "for f in /etc/bash.bashrc /etc/bashrc /etc/profile /etc/zsh/zshrc /etc/zshrc; do if [ -f \$f ] && grep -q nix-daemon \$f 2>/dev/null; then echo You may want to remove the Nix stanza from \$f manually.; fi; done" || true

  success "Nix uninstalled from $WSL_DISTRO."
}

# Uninstall alice and Nix from the Ubuntu WSL distribution, driven from
# native Windows via wsl.exe. Optionally unregisters the whole distribution.
# Argument: 1 = also unregister the Ubuntu distribution (--uninstall-wsl).
uninstall_windows() {
  local remove_distro="${1:-0}"

  confirm_uninstall

  # Nothing to do when WSL or the Ubuntu distribution is absent.
  if ! wsl_present; then
    info "WSL is not installed — nothing to uninstall."
    success "Uninstall complete."
    return
  fi
  if ! wsl_sh_ok true; then
    info "The $WSL_DISTRO WSL distribution is not installed — nothing to uninstall."
    success "Uninstall complete."
    return
  fi

  if [ "$remove_distro" -ne 1 ] && confirm_uninstall_wsl; then
    remove_distro=1
  fi

  if [ "$remove_distro" -eq 1 ]; then
    # Unregistering deletes the entire distribution — alice and Nix go
    # with it, so the in-distro removal steps are skipped.
    uninstall_wsl_distro
  else
    uninstall_alice_windows
    uninstall_nix_windows
  fi

  success "Uninstall complete."
}

# ---------------------------------------------------------------------------
# macOS — multi-user Nix installation
# ---------------------------------------------------------------------------
install_nix_macos() {
  # Source the daemon profile so nix_is_installed() works in non-interactive
  # shells (e.g. curl | bash).
  # shellcheck disable=SC1091
  if [ -f '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
    . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
  fi

  if nix_is_installed; then
    info "Nix is already installed ($(nix --version)). Skipping Nix install."
    return
  fi

  if ! command -v curl >/dev/null 2>&1; then
    die "curl is required but not found."
  fi

  confirm_step "installing Nix (multi-user) on macOS" \
    "This will install Nix (https://nixos.org), an open source package
manager, in multi-user mode: it creates a dedicated 'Nix Store' APFS
volume mounted at /nix, Nix build users, and a background daemon. The
installer will ask for your password (sudo)."

  info "Installing Nix (multi-user) on macOS …"
  curl --proto '=https' --tlsv1.2 -L https://nixos.org/nix/install | sh

  # shellcheck disable=SC1091
  if [ -f '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
    . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
  fi

  if ! nix_is_installed; then
    die "Nix installation completed but 'nix' is still not on PATH.\n\
Please open a new shell and re-run this script."
  fi

  success "Nix installed successfully ($(nix --version))."
}

# ---------------------------------------------------------------------------
# Enable the 'nix-command' and 'flakes' experimental features if needed.
# These are required for `nix run`, `nix profile`, and `nix build`.
# ---------------------------------------------------------------------------
ensure_flakes_enabled() {
  # Check whether both features are already present in the effective config.
  # We deliberately avoid `nix flake --help` here because that subcommand
  # itself requires nix-command to be enabled and would error out on a fresh
  # install before we have had a chance to write the config.
  local _nix_conf_check
  for _nix_conf_check in \
      "/etc/nix/nix.conf" \
      "$HOME/.config/nix/nix.conf"; do
    if [ -f "$_nix_conf_check" ] \
       && grep -q "nix-command" "$_nix_conf_check" \
       && grep -q "flakes"      "$_nix_conf_check"; then
      info "Experimental features already configured in $_nix_conf_check."
      return
    fi
  done

  confirm_step "enabling the Nix experimental features (nix-command, flakes)" \
    "This will set 'experimental-features = nix-command flakes' in your Nix
configuration (~/.config/nix/nix.conf, or /etc/nix/nix.conf for
multi-user installations) and restart the Nix daemon if it is running.
These features are required to install alice from a flake."

  info "Enabling Nix experimental features: nix-command flakes …"

  local nix_conf
  # Prefer the system-wide daemon config when running as root or when the
  # daemon config already exists; otherwise use the user config.
  if [ -w /etc/nix/nix.conf ] 2>/dev/null; then
    nix_conf="/etc/nix/nix.conf"
  elif [ -d /etc/nix ] && sudo test -w /etc/nix/nix.conf 2>/dev/null; then
    nix_conf="/etc/nix/nix.conf"
    _use_sudo=1
  else
    mkdir -p "$HOME/.config/nix"
    nix_conf="$HOME/.config/nix/nix.conf"
  fi

  local feature_line="experimental-features = nix-command flakes"

  if grep -q "experimental-features" "$nix_conf" 2>/dev/null; then
    # The key already exists — patch it in-place to include both features
    if grep -q "nix-command" "$nix_conf" && grep -q "flakes" "$nix_conf"; then
      info "Experimental features already configured in $nix_conf."
      return
    fi
    warn "Patching $nix_conf to add missing experimental features."
    if [ "${_use_sudo:-0}" -eq 1 ]; then
      sudo sed -i 's/^experimental-features\s*=.*/'"$feature_line"'/' "$nix_conf"
    else
      sed -i 's/^experimental-features\s*=.*/'"$feature_line"'/' "$nix_conf"
    fi
  else
    if [ "${_use_sudo:-0}" -eq 1 ]; then
      echo "$feature_line" | sudo tee -a "$nix_conf" >/dev/null
    else
      echo "$feature_line" >> "$nix_conf"
    fi
  fi

  success "Experimental features enabled in $nix_conf."

  # Reload the Nix daemon so it picks up the new config
  if command -v systemctl >/dev/null 2>&1 && systemctl is-active nix-daemon.service >/dev/null 2>&1; then
    info "Restarting nix-daemon to pick up config changes …"
    sudo systemctl restart nix-daemon.service
  elif command -v launchctl >/dev/null 2>&1; then
    # macOS launchd — nix-daemon is managed via launchctl
    info "Restarting nix-daemon via launchctl …"
    sudo launchctl kickstart -k system/org.nixos.nix-daemon 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
# Install the alice CLI into the user's Nix profile
# ---------------------------------------------------------------------------
# Resolve the store path that provides bin/alice in the user's Nix profile,
# or nothing when the profile does not provide alice. `nix profile add` fails
# with a conflicting-file error when another profile package already provides
# bin/alice — most commonly the home-manager aggregate (`home-manager-path`),
# whose store path contains the alice executable — so install_alice must check
# for an existing provider first.
alice_profile_provider() {
  local bin="$HOME/.nix-profile/bin/alice"
  if [ ! -e "$bin" ] \
     && [ -e "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/profile/bin/alice" ]; then
    bin="${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/profile/bin/alice"
  fi
  if [ -e "$bin" ]; then
    readlink "$bin" 2>/dev/null || true
  fi
}

# Decide whether the alice installation should proceed, given the provider
# store path ("" when the profile does not provide alice) and a location label
# for the messages. Returns 0 to proceed (no provider, or an alice-owned
# provider that `nix profile add` upgrades in place) and 1 after printing a
# skip notice when another package (e.g. home-manager) already provides alice.
should_install_alice() {
  local provider="$1"
  local where="$2"
  if [ -n "$provider" ]; then
    case "$provider" in
      /nix/store/*-alice/bin/alice)
        info "alice is already installed ${where} — upgrading to the latest version."
        return 0
        ;;
      *)
        warn "alice is already provided by another package ${where}:"
        warn "  ${provider}"
        warn "Skipping the alice installation to avoid a profile conflict."
        warn "To install alice through this script instead, remove the other package first:"
        warn "  nix profile list   # find the providing package"
        warn "  nix profile remove <name>"
        return 1
        ;;
    esac
  fi
  return 0
}

install_alice() {
  info "Installing alice into the user Nix profile …"
  info "Flake reference: ${FLAKE_REF}#alice"

  local provider
  provider="$(alice_profile_provider)"
  if ! should_install_alice "$provider" "in the Nix profile"; then
    info "alice is already available — nothing to do."
    return 0
  fi

  confirm_step "installing alice into the user Nix profile" \
    "This will install the alice CLI into your user Nix profile from the
flake reference ${FLAKE_REF}#alice (an existing installation — including
one from an older flake reference — is replaced)."

  # Replace an existing alice entry instead of relying on `nix profile add`
  # to upgrade it: add upgrades in place only when the entry was installed
  # from the same flake reference, and fails with a file conflict otherwise
  # (e.g. an entry from the former SSH-based internal remote).
  if [ -n "$provider" ]; then
    info "Replacing the existing alice profile entry (it may come from an older flake reference) …"
    nix profile remove alice \
      || warn "No removable profile entry named 'alice' found — continuing with the install."
  fi

  nix profile add "${FLAKE_REF}#alice"

  success "alice installed."
}

# ---------------------------------------------------------------------------
# Post-install instructions
# ---------------------------------------------------------------------------
print_next_steps() {
  cat <<EOF

${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}
${GREEN}${BOLD}  alice-module installed successfully!${RESET}
${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}

Next steps:

  1. Ensure ~/.nix-profile/bin is on your PATH (usually added automatically):
       export PATH="\$HOME/.nix-profile/bin:\$PATH"

  2. Create a workspace config in your project:
       alice init

  3. Provision the workspace:
       alice switch

  Full documentation: ${FLAKE_REF}

EOF
}

# ---------------------------------------------------------------------------
# Uninstall alice from the user's Nix profile
# ---------------------------------------------------------------------------
uninstall_alice() {
  # Source the Nix profile so `nix` is on PATH (macOS non-interactive shells)
  # shellcheck disable=SC1091
  if [ -f '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
    . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
  elif [ -f '/etc/profile.d/nix.sh' ]; then
    . '/etc/profile.d/nix.sh'
  elif [ -f "$HOME/.nix-profile/etc/profile.d/nix.sh" ]; then
    . "$HOME/.nix-profile/etc/profile.d/nix.sh"
  fi

  if ! command -v nix >/dev/null 2>&1; then
    info "Nix is not on PATH — skipping alice profile removal."
    return
  fi

  info "Removing alice from the Nix profile …"
  # `nix profile list` emits label:value blocks; the Name: field is the
  # identifier used by `nix profile remove`.
  local alice_name
  alice_name=$(nix --extra-experimental-features 'nix-command' profile list 2>/dev/null \
    | awk '/^Name:/ { print $2 }' \
    | { grep '^alice' || true; } \
    | head -1)
  if [ -n "$alice_name" ]; then
    nix --extra-experimental-features 'nix-command' profile remove "$alice_name"
    success "alice removed from Nix profile."
  else
    info "alice was not found in the Nix profile — nothing to remove."
  fi
}

# ---------------------------------------------------------------------------
# Uninstall Nix — Linux (multi-user / systemd)
# Ref: https://nix.dev/manual/nix/2.34/installation/uninstall.html#linux
# ---------------------------------------------------------------------------
uninstall_nix_linux() {
  if ! [ -d /nix ]; then
    info "Nix does not appear to be installed (/nix not found). Skipping."
    return
  fi

  info "Uninstalling Nix on Linux …"

  # 1. Stop and disable the daemon
  if command -v systemctl >/dev/null 2>&1; then
    sudo systemctl stop    nix-daemon.service          2>/dev/null || true
    sudo systemctl disable nix-daemon.socket nix-daemon.service 2>/dev/null || true
    sudo systemctl daemon-reload                        2>/dev/null || true
  fi

  # 2. Remove Nix files
  sudo rm -rf \
    /etc/nix \
    /etc/profile.d/nix.sh \
    /etc/tmpfiles.d/nix-daemon.conf \
    /nix \
    "$HOME/.local/share/nix" \
    "$HOME/.local/state/nix" \
    "$HOME/.cache/nix" \
    "$HOME/.nix-defexpr" \
    "$HOME/.nix-profile" \
    "$HOME/.nix-channels" \
    ~root/.nix-channels \
    ~root/.nix-defexpr \
    ~root/.nix-profile \
    ~root/.cache/nix

  # 3. Remove build users and group
  for i in $(seq 1 32); do
    sudo userdel "nixbld$i" 2>/dev/null || true
  done
  sudo groupdel nixbld 2>/dev/null || true

  # 4. Remove Nix stanzas from system-wide shell init files
  for f in /etc/bash.bashrc /etc/bashrc /etc/profile /etc/zsh/zshrc /etc/zshrc; do
    if [ -f "$f" ] && grep -q 'nix-daemon' "$f" 2>/dev/null; then
      warn "You may want to remove the Nix stanza from $f manually."
    fi
  done

  success "Nix uninstalled from Linux."
}

# ---------------------------------------------------------------------------
# Uninstall Nix — macOS (multi-user)
# Ref: https://nix.dev/manual/nix/2.34/installation/uninstall.html#macos
# ---------------------------------------------------------------------------
uninstall_nix_macos() {
  if ! [ -d /nix ] && ! [ -f /Library/LaunchDaemons/org.nixos.nix-daemon.plist ]; then
    info "Nix does not appear to be installed. Skipping."
    return
  fi

  info "Uninstalling Nix on macOS …"

  # 1. Restore shell init file backups (if the backups still exist)
  for shell_file in /etc/zshrc /etc/bashrc /etc/bash.bashrc; do
    if [ -f "${shell_file}.backup-before-nix" ]; then
      sudo mv "${shell_file}.backup-before-nix" "${shell_file}"
      info "Restored ${shell_file} from backup."
    elif [ -f "$shell_file" ] && grep -q 'nix-daemon' "$shell_file" 2>/dev/null; then
      warn "No backup found for ${shell_file}. Removing the Nix stanza manually …"
      sudo sed -i '' '/# Nix$/,/# End Nix$/d' "$shell_file"
    fi
  done

  # 2. Stop and remove the Nix daemon launch daemons
  for plist in \
      /Library/LaunchDaemons/org.nixos.nix-daemon.plist \
      /Library/LaunchDaemons/org.nixos.darwin-store.plist; do
    if [ -f "$plist" ]; then
      sudo launchctl unload "$plist" 2>/dev/null || true
      sudo rm -f "$plist"
    fi
  done

  # 3. Remove the nixbld group and _nixbldN users
  sudo dscl . -delete /Groups/nixbld 2>/dev/null || true
  for u in $(sudo dscl . -list /Users 2>/dev/null | grep _nixbld); do
    sudo dscl . -delete "/Users/$u" 2>/dev/null || true
  done

  # 4. Remove the fstab entry for the Nix Store volume
  if sudo grep -q '[Nn]ix' /etc/fstab 2>/dev/null; then
    warn "There is a Nix entry in /etc/fstab."
    warn "Run 'sudo vifs' and delete the line that mounts the Nix Store volume on /nix."
    warn "  (move the cursor to that line with arrow keys, press 'dd', then ':wq')"
  fi

  # 5. Remove /etc/synthetic.conf entry
  if [ -f /etc/synthetic.conf ]; then
    if [ "$(cat /etc/synthetic.conf)" = "nix" ]; then
      sudo rm /etc/synthetic.conf
    else
      sudo sed -i '' '/^nix$/d' /etc/synthetic.conf
    fi
  fi

  # 6. Remove Nix files (everything except the store volume itself)
  sudo rm -rf \
    /etc/nix \
    /var/root/.nix-profile \
    /var/root/.nix-defexpr \
    /var/root/.nix-channels \
    "$HOME/.nix-profile" \
    "$HOME/.nix-defexpr" \
    "$HOME/.nix-channels" \
    "$HOME/.local/share/nix" \
    "$HOME/.local/state/nix" \
    "$HOME/.cache/nix"

  # 7. Delete the APFS Nix Store volume
  if [ -d /nix ]; then
    info "Removing the Nix Store APFS volume …"
    sudo diskutil apfs deleteVolume /nix 2>/dev/null || {
      warn "Could not delete the Nix Store volume automatically."
      warn "Look for a 'Nix Store' volume in 'diskutil list' and run:"
      warn "  sudo diskutil apfs deleteVolume diskXsY"
    }
  fi

  success "Nix uninstalled from macOS."
  info "An empty /nix directory may remain — it will disappear after a reboot (this is expected)."
}

# ---------------------------------------------------------------------------
# Confirmation prompt for uninstall
# ---------------------------------------------------------------------------
confirm_uninstall() {
  printf "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}\n"
  printf "${BOLD}${RED}  WARNING: This will uninstall alice and Nix from your system.${RESET}\n"
  printf "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}\n"
  printf "\n"
  printf "This will:\n"
  printf "  • Remove alice from your Nix profile\n"
  printf "  • Stop and disable the Nix daemon\n"
  printf "  • Delete /nix and all cached Nix data\n"
  printf "  • Remove Nix build users and configuration files\n"
  printf "\n"
  printf "Are you sure you want to continue? [y/N] "

  local answer
  read -r answer </dev/tty
  case "$answer" in
    [yY]|[yY][eE][sS]) ;;
    *) die "Uninstall cancelled." ;;
  esac
  printf "\n"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  # Parse flags
  local do_uninstall=0
  local do_uninstall_wsl=0
  for arg in "$@"; do
    case "$arg" in
      --uninstall)     do_uninstall=1 ;;
      --uninstall-wsl) do_uninstall_wsl=1 ;;
      -y|--yes)        ASSUME_YES=1 ;;
      *) die "Unknown argument: $arg\nUsage: $0 [--uninstall] [--uninstall-wsl] [-y|--yes]" ;;
    esac
  done

  # --uninstall-wsl answers the Ubuntu-distribution removal prompt
  # affirmatively; it makes no sense without --uninstall.
  if [ "$do_uninstall_wsl" -eq 1 ] && [ "$do_uninstall" -ne 1 ]; then
    die "--uninstall-wsl is only valid together with --uninstall.\n\
Usage: $0 [--uninstall] [--uninstall-wsl] [-y|--yes]"
  fi

  local os
  os="$(detect_os)"
  info "Detected platform: ${os}"

  if [ "$do_uninstall" -eq 1 ]; then
    # --uninstall-wsl unregisters the Ubuntu WSL distribution — only
    # possible from the Windows side, not from inside WSL itself.
    if [ "$do_uninstall_wsl" -eq 1 ] && [ "$os" != "windows" ]; then
      die "--uninstall-wsl can only be used from native Windows (Git Bash),\n\
where the Ubuntu WSL distribution is unregistered from the Windows side."
    fi

    if [ "$os" != "windows" ]; then
      confirm_uninstall
      uninstall_alice
      case "$os" in
        linux|wsl) uninstall_nix_linux  ;;
        macos)     uninstall_nix_macos  ;;
      esac
      success "Uninstall complete."
      return
    fi

    uninstall_windows "$do_uninstall_wsl"
    return
  fi

  case "$os" in
    linux|wsl)
      install_nix_linux
      ;;
    windows)
      install_wsl_ubuntu
      install_nix_windows
      ensure_flakes_enabled_wsl
      install_alice_windows
      print_next_steps_windows
      return
      ;;
    macos)
      install_nix_macos
      ;;
  esac

  ensure_flakes_enabled
  install_alice
  print_next_steps
}

main "$@"
