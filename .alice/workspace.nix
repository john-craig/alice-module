# .alice/workspace.nix — Alice workspace configuration for this repository
#
# This file shows two ways to configure a workspace:
#
# ── Option A: pull a shared workspace from nixpkgs-alice (recommended) ────────
#
#   Use this when a named workspace already exists in nixpkgs-alice that
#   matches your project's needs.  The workspace definition is fetched from
#   the shared repo at a pinned revision so it is reproducible.
#
# ── Option B: define your own workspace inline ────────────────────────────────
#
#   Use this for project-specific configuration that does not belong in the
#   shared nixpkgs-alice repo.
#
# ─────────────────────────────────────────────────────────────────────────────

{ pkgs, utils, ... }:

let
  # ---------------------------------------------------------------------------
  # Pin the nixpkgs-alice repository at a specific revision.
  # Update `rev` whenever you want to pick up new shared workspace definitions.
  # ---------------------------------------------------------------------------
  nixpkgs-alice = builtins.fetchGit {
    url = "ssh://git@github.ibm.com/alice-workspaces/nixpkgs-alice.git";
    ref = "main";
  };

in

# ---------------------------------------------------------------------------
# Option A — use the shared "blank" workspace from nixpkgs-alice
#
# Switch "blank" to any other workspace name defined in your nixpkgs-alice
# repo to get that workspace's full set of skills, rules, and MCP servers.
# ---------------------------------------------------------------------------
(import "${nixpkgs-alice}/workspaces/blank/default.nix")
  { inherit pkgs utils; workspaces = {}; }

# ---------------------------------------------------------------------------
# Option B — define your own workspace inline (comment out Option A above
# and uncomment this block instead)
# ---------------------------------------------------------------------------
# {
#   name = "alice-module-sample";
#
#   workspace.file."README-alice.txt".text = ''
#     This workspace was provisioned by Alice.
#   '';
#
#   workspace.packages = [ pkgs.git pkgs.curl ];
# }
