# examples/upstream-flake/modules/sample.nix
#
# NixOS-style workspace module published by the upstream-flake example.
#
# Declares options under the workspace.upstreamSample.* namespace.
# When enable = true, contributes an upstream-sample.md rule file under
# .bob/rules/ in the provisioned workspace.
#
# Options declared:
#
#   workspace.upstreamSample.enable  (bool, default: false)
#     When true, write upstream-sample.md to .bob/rules/ in the workspace.
#
# Usage (in a downstream workspace.nix):
#
#   let
#     upstream = builtins.getFlake "path:/path/to/upstream-flake";
#   in
#   engine.mkWorkspaceConfig "my-ws" ./workspace.nix
#     { extraModules = [ upstream.workspaceModules.sample ]; }

{ lib, config, ... }:

{
  options.workspace.upstreamSample = {

    enable = lib.mkOption {
      type        = lib.types.bool;
      default     = false;
      description = ''
        When true, write an upstream-sample.md rule file to .bob/rules/
        in the provisioned workspace directory.
      '';
    };

  };

  config = lib.mkIf config.workspace.upstreamSample.enable {

    workspace.bob.rules."upstream-sample.md" = ''
      # Upstream sample rules

      This rule file was contributed by the upstream-flake sample module.

      - Follow all project conventions.
      - Keep changes small and reviewable.
    '';

  };
}
