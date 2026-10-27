# .alice/workspace.nix
#
# Alice workspace configuration for this repository.
#
# Run `alice switch` from this directory to provision the workspace.
#
# The workspace registers the clinotes MCP server (project memory for coding
# agents: note_learned / note_decision / recall_index / recall_detail) for
# OpenCode sessions in this repo.  The server is built hermetically from
# ../pkgs/clinotes.nix — the same definition the flake exposes as
# packages.clinotes — and launched from its nix store path, so no
# interpreter or package manager is needed on $PATH.

{ pkgs, ... }:

let
  # Hermetic clinotes build, shared with the flake outputs (flake.nix).
  clinotes = import ../pkgs/clinotes.nix { inherit pkgs; };

  # OpenCode project configuration, generated into .opencode/opencode.json
  # on every `alice switch`.  OpenCode merges it with the user's global
  # config (project wins) and starts the server from the absolute nix
  # store path below.  The provisioned file is derived state: the whole
  # .opencode/ directory is git-ignored in this repository.
  opencode-mcp-config = builtins.toJSON {
    "$schema" = "https://opencode.ai/config.json";
    mcp.clinotes = {
      type = "local";
      command = [ "${clinotes}/bin/clinotes-mcp" ];
      # fastmcp's import is CPU-bound (~0.7s unloaded); under heavy system
      # load it can exceed opencode's 30s default connect timeout and the
      # server is then reported as "Request timed out".  Allow a generous
      # connect window so load spikes do not fail the session startup.
      timeout = 120000;
      enabled = true;
    };
  };
in
{
  workspaces."alice-module" = {
    workspace.file.".opencode/opencode.json".text = opencode-mcp-config;
  };
}
