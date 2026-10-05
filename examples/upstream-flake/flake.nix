{
  description = "Upstream flake example — publishes a reusable workspace module via workspaceModules";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    {
      # -----------------------------------------------------------------------
      # workspaceModules
      #
      # System-independent module file paths that downstream workspaces can
      # import via extraModules.  Each value is a path to a NixOS-style module
      # that extends the alice workspace option schema.
      #
      # Usage in a downstream workspace.nix:
      #
      #   let
      #     upstream = builtins.getFlake "path:/path/to/upstream-flake";
      #   in
      #   engine.mkWorkspaceConfig "my-ws" ./workspace.nix
      #     { extraModules = [ upstream.workspaceModules.sample ]; }
      # -----------------------------------------------------------------------
      workspaceModules = {
        sample = ./modules/sample.nix;
      };
    };
}
