# modules/harnesses/bob.nix
#
# Bob — the first extracted harness module.
#
# Each file in modules/harnesses/ defines one agent harness for the workspace
# engine.  A harness module is called with `lib` and returns:
#
#   harness            layout record merged into the engine's harness table
#                      (title, supports, rulesMode, rulesTarget,
#                      skillsTarget, mcpTarget, renderer key).
#   mcpRenderer        srv -> rendered attrset for this harness's native MCP
#                      configuration format.
#   supportsAlwaysAllow  whether the harness accepts the alwaysAllow tool
#                      list on MCP servers (Bob does).
#   optionExamples     bob-specific `example` fragments merged into the
#                      generated option declarations for this namespace.
#
# Harness modules are also the fan-out targets for `workspace.agent.*`:
# the `workspace.harnesses` enum is exactly the attribute names here, so
# migrating a harness into this directory is what widens the enum.
#
# Bob's on-disk layout:  .bob/rules/, .bob/skills/, .bob/mcp.json
#
{ lib }:

{
  harness = {
    title        = "Bob";
    supports     = { rules = true; };
    rulesMode    = "directory";
    rulesTarget  = ".bob/rules/";
    skillsTarget = ".bob/skills/";
    mcpTarget    = ".bob/mcp.json";
    renderer     = "bob";
  };

  # Render one MCP server entry to Bob's JSON-ready attrset, keyed on
  # `type` (HTTP form) vs `command` (stdio form).  Empty fields are omitted.
  mcpRenderer = srv:
    if srv.type != null then
      { type = srv.type; url = srv.url; }
      // lib.optionalAttrs (srv.headers     != {}) { headers     = srv.headers; }
      // lib.optionalAttrs (srv.alwaysAllow != []) { alwaysAllow = srv.alwaysAllow; }
    else
      { command = srv.command; }
      // lib.optionalAttrs (srv.args        != []) { args        = srv.args; }
      // lib.optionalAttrs (srv.env         != {}) { env         = srv.env; }
      // lib.optionalAttrs (srv.alwaysAllow != []) { alwaysAllow = srv.alwaysAllow; };

  # Bob accepts auto-approved tool lists on MCP servers.
  supportsAlwaysAllow = true;

  # Option examples merged into the generated workspace.bob.* declarations.
  optionExamples = {
    rules = {
      "dev-rules/myrules.md" = "# My rule\n";
      "dev-rules/extra.md"   = { source = ../rules/extra.md; };
    };

    mcpServers = {
      open-websearch = {
        command     = "/nix/store/.../bin/npx";
        args        = [ "-y" "open-websearch@latest" ];
        env         = { MODE = "stdio"; };
        alwaysAllow = [ "search" "fetchWebContent" ];
      };
    };
  };
}
