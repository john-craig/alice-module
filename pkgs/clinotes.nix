# pkgs/clinotes.nix
#
# Hermetic build of the clinotes MCP server (https://github.com/karthyick/clinotes).
#
# Built from the PyPI sdist; runtime dependencies (fastmcp, pydantic,
# python-frontmatter, pyyaml, typer) come from nixpkgs.  Provides the
# `clinotes` CLI and the `clinotes-mcp` stdio MCP server (tools:
# recall_index, recall_detail, note_decision, note_learned).  Shared by the
# flake outputs (flake.nix) and the alice workspace (.alice/workspace.nix).
#
# Update procedure:
#   1. Bump `version`.
#   2. Refresh the fetchPypi hash (nix build reports the correct one).
#   3. Re-run `nix build .#clinotes` and the workspace-clinotes-wiring check.
{ pkgs }:

let
  lib = pkgs.lib;

  # Pinned to python313 for consistency across nixpkgs revisions.
  py = pkgs.python313Packages;

  # fastmcp requires mcp < 2.  Newer nixpkgs revisions default `mcp` to 2.x
  # and mark their fastmcp broken; where that is the case, pair fastmcp with
  # the packaged mcp 1.x line instead.  Older revisions (e.g. the nixos-25.11
  # this flake pins, or nixos-26.05) ship a fastmcp built against mcp 1.x
  # already and are used as-is.
  fastmcp =
    if lib.versionAtLeast py.mcp.version "2" then
      py.fastmcp.override {
        fastmcp-slim = py.fastmcp-slim.override { mcp = py.mcp_1; };
      }
    else
      py.fastmcp;
in
py.buildPythonApplication rec {
  pname = "clinotes";
  version = "0.1.1";
  format = "pyproject";

  src = pkgs.fetchPypi {
    inherit pname version;
    hash = "sha256-mtrGPjOnn5cwpTiTkLOfGBi/EElQhwaR3h/lRzttS88=";
  };

  nativeBuildInputs = [ py.hatchling ];

  propagatedBuildInputs = [
    fastmcp
    py.pydantic
    py.python-frontmatter
    py.pyyaml
    py.typer
  ];

  # clinotes 0.1.1 declares `fastmcp>=3.0`, but its actual fastmcp surface
  # is minimal (FastMCP(name, version=...), @app.tool(), app.run()) and
  # runs fine on the 2.x line as well — verified against the locked
  # nixos-25.11's fastmcp 2.12.5 with a clean-environment import, and
  # continuously by the mcp-clinotes-smoke flake check, which drives the
  # packaged server through a full MCP handshake and tool call.  Strip the
  # bound so pythonRuntimeDepsCheck does not reject the older fastmcp
  # shipped by nixpkgs revisions this package is built against; the
  # runtime dependency itself stays pinned via propagatedBuildInputs.
  pythonRemoveDeps = [ "fastmcp" ];

  # Upstream's test suite is not run here; the flake checks smoke-test the
  # actual MCP behavior we depend on (handshake, tool listing, note writing).
  doCheck = false;

  meta = {
    description = "Project memory for AI coding agents - git-native, MCP-ready";
    homepage = "https://github.com/karthyick/clinotes";
    license = lib.licenses.mit;
    mainProgram = "clinotes";
    platforms = lib.platforms.unix;
  };
}
