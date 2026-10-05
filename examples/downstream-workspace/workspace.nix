# examples/downstream-workspace/workspace.nix
#
# Downstream workspace example — demonstrates pulling extraModules from an
# upstream flake's workspaceModules output, declared inside the workspace
# closure itself.
#
# The upstream flake (examples/upstream-flake) publishes a reusable workspace
# module under its workspaceModules.sample output.  This workspace fetches
# that flake via builtins.getFlake and places the module path directly in the
# extraModules list inside the workspaces."downstream-workspace" attrset.
#
# The engine (mkWorkspaceConfig) splices out extraModules before passing the
# rest of the attrset as the config block to lib.evalModules, so options
# declared by the upstream module (workspace.upstreamSample.*) are available
# within the same closure.
#
# NOTE: builtins.getFlake requires --impure (or the reference to be locked
# in the caller's flake.lock).  When consuming from within a flake, obtain
# the module path via a flake input instead of builtins.getFlake to keep
# evaluation pure — see the downstream-workspace-evaluates check in flake.nix.

{ pkgs, workspaces, utils }:

let
  upstreamFlake = builtins.getFlake
    "path:${builtins.dirOf (builtins.toString ./workspace.nix)}/../upstream-flake";
in
{
  workspaces."downstream-workspace" = {

    # -------------------------------------------------------------------------
    # extraModules — sourced from the upstream flake's workspaceModules output.
    #
    # The engine splices this key out before eval, so workspace.upstreamSample.*
    # options are available in this same config block.
    # -------------------------------------------------------------------------
    extraModules = [ upstreamFlake.workspaceModules.sample ];

    # -------------------------------------------------------------------------
    # workspace.upstreamSample
    #
    # Options declared by the upstream-flake sample module.  Enabling this
    # causes upstream-sample.md to be written to .bob/rules/ when the
    # workspace is provisioned.
    # -------------------------------------------------------------------------
    workspace.upstreamSample.enable = true;

    # -------------------------------------------------------------------------
    # workspace.file
    # -------------------------------------------------------------------------
    workspace.file."README.md" = {
      dontIgnore = true;
      text = ''
        # downstream-workspace

        This workspace pulls its extra module from an upstream flake.
        The upstream-flake example publishes workspace modules via its
        `workspaceModules` output; this workspace consumes them by declaring
        the module path in `extraModules` inside the workspace closure.
      '';
    };

  };
}
