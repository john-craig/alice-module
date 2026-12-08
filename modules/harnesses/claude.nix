# modules/harnesses/claude.nix
#
# Claude Code — harness module extracted from the engine's inline table.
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
#                      list on MCP servers (Claude Code does not).
#   optionExamples     claude-specific `example` fragments merged into the
#                      generated option declarations for this namespace.
#
# Harness modules are also the fan-out targets for `workspace.agent.*`:
# the `workspace.harnesses` enum is exactly the attribute names here, so
# migrating a harness into this directory is what widens the enum.
#
# Claude Code's on-disk layout:  .claude/rules/ (directory mode),
# .claude/skills/, .mcp.json at the workspace root
#
{ lib }:

let
  # Render one MCP server entry to Claude Code's JSON-ready attrset, keyed
  # on `url` (HTTP form) vs `command` (stdio form): HTTP entries carry
  # `type = "http"`; stdio entries carry command/args/env with no type
  # marker (`claude mcp add` writes a redundant `"type": "stdio"` that
  # this renderer omits).  Empty fields are omitted.
  mcpRenderer = srv:
    if srv.url != null then
      { type = "http"; url = srv.url; }
      // lib.optionalAttrs (srv.headers != {}) { headers = srv.headers; }
    else
      { command = srv.command; }
      // lib.optionalAttrs (srv.args != []) { args = srv.args; }
      // lib.optionalAttrs (srv.env  != {}) { env  = srv.env; };
in
{
  harness = {
    title        = "Claude Code";
    supports     = { rules = true; };
    rulesMode    = "directory";
    rulesTarget  = ".claude/rules/";
    skillsTarget = ".claude/skills/";
    mcpTarget    = ".mcp.json";
    renderer     = "claude";
  };

  inherit mcpRenderer;

  # No renderConfigDoc: Claude Code loads .mcp.json natively, so the
  # engine's default writer (`{ mcpServers = … }`, servers-only) applies.
  #
  # Claude Code rejects auto-approved tool lists on MCP servers
  # (supportsAlwaysAllow defaults to false when absent).
}
