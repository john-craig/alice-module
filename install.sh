#!/usr/bin/env bash
# install.sh — Bootstrap Nix and install the alice-module CLI
#
# Supported platforms
# -------------------
#   Linux   — multi-user Nix installation via https://nixos.org/download/
#   macOS   — nix-darwin via https://github.com/nix-darwin/nix-darwin
#   Windows — NixOS-WSL via https://github.com/nix-community/NixOS-WSL
#             (must be run inside an existing WSL 2 shell)
#
# Usage
# -----
#   curl -fsSL https://raw.githubusercontent.com/john-craig/alice-module/main/install.sh | bash
#   # — or —
#   bash install.sh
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
# When running from a local clone we use the repo dir; otherwise the public URL.
if [ -f "$REPO_DIR/flake.nix" ]; then
  FLAKE_REF="$REPO_DIR"
else
  FLAKE_REF="github:john-craig/alice-module"
fi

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
    CYGWIN*|MINGW*|MSYS*)
      die "Please run this script inside a WSL 2 shell, not native Windows. \
See https://github.com/nix-community/NixOS-WSL for setup instructions."
      ;;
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
# Linux — multi-user Nix installation
# ---------------------------------------------------------------------------
install_nix_linux() {
  if nix_is_installed; then
    info "Nix is already installed ($(nix --version)). Skipping."
    return
  fi

  info "Installing Nix (multi-user) on Linux …"

  # Require curl
  if ! command -v curl >/dev/null 2>&1; then
    die "curl is required but not found. Install it with your package manager, e.g.:\n  sudo apt-get install -y curl"
  fi

  # The official Nix installer — multi-user mode requires sudo
  if [ "$(id -u)" -ne 0 ] && ! command -v sudo >/dev/null 2>&1; then
    die "sudo is required for multi-user Nix installation but was not found."
  fi

  curl -fsSL https://nixos.org/nix/install | sh -s -- --daemon --extra-conf "experimental-features = nix-command flakes"

  # Source the daemon profile so `nix` is on PATH for the rest of this script
  # shellcheck disable=SC1091
  if [ -f /etc/profile.d/nix.sh ]; then
    # shellcheck disable=SC1091
    . /etc/profile.d/nix.sh
  elif [ -f "$HOME/.nix-profile/etc/profile.d/nix.sh" ]; then
    # shellcheck disable=SC1091
    . "$HOME/.nix-profile/etc/profile.d/nix.sh"
  fi

  if ! nix_is_installed; then
    die "Nix installation completed but 'nix' is still not on PATH.\n\
Please open a new shell and re-run this script, or source the Nix profile manually:\n\
  source /etc/profile.d/nix.sh"
  fi

  success "Nix installed successfully ($(nix --version))."
}

# ---------------------------------------------------------------------------
# WSL 2 — NixOS-WSL
#
# NixOS-WSL provides a full NixOS distribution running under WSL 2.  It is
# set up by importing a tarball into WSL, so this function guides the user
# through the steps rather than attempting fully unattended automation (which
# would require Windows-side PowerShell / wsl.exe commands that cannot be
# issued from within a Linux shell).
# ---------------------------------------------------------------------------
install_nix_wsl() {
  if nix_is_installed; then
    info "Nix is already installed ($(nix --version)). Skipping."
    return
  fi

  # Detect whether we are already inside NixOS-WSL (nixos-version will exist)
  if command -v nixos-version >/dev/null 2>&1; then
    info "Already running inside NixOS-WSL. Skipping Nix setup."
    return
  fi

  warn "Nix is not yet installed in this WSL environment."
  cat <<'INSTRUCTIONS'

╔══════════════════════════════════════════════════════════════════════════════╗
║  NixOS-WSL setup required                                                   ║
╟──────────────────────────────────────────────────────────────────────────────╢
║  NixOS-WSL requires a one-time manual setup from the Windows side:          ║
║                                                                              ║
║  1. Download the latest NixOS-WSL release tarball from:                     ║
║       https://github.com/nix-community/NixOS-WSL/releases/latest            ║
║     (file: nixos-wsl.tar.gz)                                                 ║
║                                                                              ║
║  2. Open PowerShell (or Windows Terminal) as a normal user and run:         ║
║       wsl --import NixOS %USERPROFILE%\NixOS \path\to\nixos-wsl.tar.gz      ║
║                                                                              ║
║  3. Start the NixOS distribution:                                            ║
║       wsl -d NixOS                                                           ║
║                                                                              ║
║  4. Inside the NixOS shell, re-run this installer:                          ║
║       bash /path/to/install.sh                                               ║
║                                                                              ║
║  Full documentation: https://github.com/nix-community/NixOS-WSL            ║
╚══════════════════════════════════════════════════════════════════════════════╝

INSTRUCTIONS

  die "Please complete the NixOS-WSL setup above and then re-run this script."
}

# ---------------------------------------------------------------------------
# macOS — step 1: install Nix itself
# ---------------------------------------------------------------------------
install_nix_macos() {
  if nix_is_installed; then
    info "Nix is already installed ($(nix --version)). Skipping Nix install."
    return
  fi

  info "Installing Nix on macOS …"

  if ! command -v curl >/dev/null 2>&1; then
    die "curl is required but not found."
  fi

  curl -fsSL https://nixos.org/nix/install | sh -s -- --daemon --extra-conf "experimental-features = nix-command flakes"

  # shellcheck disable=SC1091
  if [ -f '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
    # shellcheck disable=SC1091
    . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
  fi

  if ! nix_is_installed; then
    die "Nix installation completed but 'nix' is still not on PATH.\n\
Please open a new shell and re-run this script."
  fi

  success "Nix installed successfully ($(nix --version))."
}

# ---------------------------------------------------------------------------
# macOS — step 2: install nix-darwin (requires nix-command flake enabled)
# ---------------------------------------------------------------------------
install_nix_darwin() {
  if command -v darwin-rebuild >/dev/null 2>&1; then
    info "nix-darwin is already installed. Skipping."
    return
  fi

  info "Installing nix-darwin …"

  nix registry add darwin github:nix-darwin/nix-darwin 2>/dev/null || true

  nix run nix-darwin -- installer

  if ! command -v darwin-rebuild >/dev/null 2>&1; then
    warn "nix-darwin was installed but 'darwin-rebuild' is not yet on PATH."
    warn "Open a new shell and continue, or source your shell profile."
  else
    success "nix-darwin installed successfully."
  fi
}

# ---------------------------------------------------------------------------
# Enable the 'nix-command' and 'flakes' experimental features if needed.
# These are required for `nix run`, `nix profile`, and `nix build`.
# ---------------------------------------------------------------------------
ensure_flakes_enabled() {
  # Quick check — if `nix flake` already works we are done
  if nix flake --help >/dev/null 2>&1; then
    return
  fi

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
install_alice() {
  info "Installing alice into the user Nix profile …"
  info "Flake reference: ${FLAKE_REF}#alice"

  # `nix profile install` is idempotent for the same flake output:
  # re-running it when the package is already present upgrades to the latest
  # version rather than duplicating the entry.
  nix profile install "${FLAKE_REF}#alice"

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
# Main
# ---------------------------------------------------------------------------
main() {
  confirm_approval

  local os
  os="$(detect_os)"
  info "Detected platform: ${os}"

  case "$os" in
    linux)
      install_nix_linux
      ;;
    wsl)
      install_nix_wsl
      ;;
    macos)
      install_nix_macos
      ;;
  esac

  ensure_flakes_enabled

  if [ "$os" = "macos" ]; then
    install_nix_darwin
  fi

  install_alice
  print_next_steps
}

confirm_approval() {
  printf "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}\n"
  printf "${BOLD}  Important: Open Source Software Notice${RESET}\n"
  printf "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}\n"
  printf "\n"
  printf "This installer will install Nix (https://nixos.org), an open source\n"
  printf "package manager, onto your system.\n"
  printf "\n"
  printf "Installing open source software may require prior approval from your\n"
  printf "manager depending on your organization's policies.\n"
  printf "\n"
  printf "Have you obtained approval from your manager to install Nix? [y/N] "

  local answer
  read -r answer </dev/tty
  case "$answer" in
    [yY]|[yY][eE][sS]) ;;
    *) die "Installation cancelled. Please obtain manager approval before re-running this script." ;;
  esac
  printf "\n"
}

main "$@"
