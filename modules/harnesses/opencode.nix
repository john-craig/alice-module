# modules/harnesses/opencode.nix
#
# OpenCode — harness module extracted from the engine's inline table.
#
# Each file in modules/harnesses/ defines one agent harness for the workspace
# engine.  A harness module is called with `lib` and returns:
#
#   harness            layout record merged into the engine's harness table
#                      (title, supports, rulesMode, rulesTarget,
#                      skillsTarget, mcpTarget, renderer key).
#   mcpRenderer        srv -> rendered attrset for this harness's native MCP
#                      configuration format.
#   renderConfigDoc    (optional) servers -> rulePaths -> the whole generated
#                      config file's text (or null when nothing should be
#                      written).  When present the module owns the entire
#                      document and the file is written for rules as well
#                      as servers; when absent the engine's default writer
#                      (`{ mcpServers = … }`, servers-only) applies.
#   supportsAlwaysAllow  whether the harness accepts the alwaysAllow tool
#                      list on MCP servers (OpenCode does not).
#   optionExamples     opencode-specific `example` fragments merged into the
#                      generated option declarations for this namespace.
#
# Harness modules are also the fan-out targets for `workspace.agent.*`:
# the `workspace.harnesses` enum is exactly the attribute names here, so
# migrating a harness into this directory is what widens the enum.
#
# OpenCode's on-disk layout:  .opencode/rule/, .opencode/skills/,
# .opencode/opencode.json
#
{ lib }:

let
  # Render one MCP server entry to OpenCode's JSON-ready attrset, keyed on
  # `url` (HTTP form) vs `command` (stdio form): stdio uses
  # `type = "local"` with an argv array named `command` and `environment`
  # for env vars; HTTP uses `type = "remote"`.  Empty fields are omitted.
  mcpRenderer = srv:
    if srv.url != null then
      { type = "remote"; url = srv.url; }
      // lib.optionalAttrs (srv.headers != {}) { headers = srv.headers; }
    else
      { type = "local"; command = [ srv.command ] ++ srv.args; }
      // lib.optionalAttrs (srv.env != {}) { environment = srv.env; };
in
{
  harness = {
    title        = "OpenCode";
    supports     = { rules = true; };
    rulesMode    = "directory";
    rulesTarget  = ".opencode/rule/";
    skillsTarget = ".opencode/skills/";
    mcpTarget    = ".opencode/opencode.json";
    renderer     = "opencode";
  };

  inherit mcpRenderer;

  # Whole-document builder for the generated config file — this module
  # owns the entire document, not just the server entries.  Takes the
  # effective MCP servers (own ∪ agent-fanned) and the sorted target
  # paths of the effective rules; returns the compact JSON document, or
  # null when neither is present (nothing is written).  Keys are omitted
  # when empty, and Nix attrsets serialise in sorted key order, so the
  # document shape is:
  #
  #   { "$schema": …, "instructions": [ … ], "mcp": { … } }
  #
  # `mcp` is the key real OpenCode reads (not `mcpServers`); the
  # `instructions` array is what makes the deployed rule files loadable
  # (OpenCode has no `.opencode/rule/` convention of its own).
  renderConfigDoc = servers: rulePaths:
    if servers == {} && rulePaths == [] then null
    else builtins.toJSON (
      { "$schema" = "https://opencode.ai/config.json"; }
      // lib.optionalAttrs (rulePaths != []) { instructions = rulePaths; }
      // lib.optionalAttrs (servers != {}) { mcp = lib.mapAttrs (_: mcpRenderer) servers; }
    );

  # OpenCode rejects auto-approved tool lists on MCP servers
  # (supportsAlwaysAllow defaults to false when absent).
}
