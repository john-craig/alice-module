# examples/sample-workspace/default.nix
#
# Sample upstream workspace definition — demonstrates every supported field.
#
# This file is imported directly by mkWorkspace and also by the extending
# workspace in examples/workspace.nix, which overrides and adds to the
# config defined here.

{ pkgs, workspaces, utils }:

{
  workspaces."sample-workspace" = {

    # -------------------------------------------------------------------------
    # extraModules
    #
    # Additional NixOS-style modules that extend the workspace option schema.
    # Each entry may be a path to a module file or an inline module function.
    # Modules declared here are injected into lib.evalModules alongside the
    # built-in workspaceOptions, making their option namespaces available in
    # this config block.
    # -------------------------------------------------------------------------
    extraModules = [ ../modules/git-tools.nix ];

    # -------------------------------------------------------------------------
    # workspace.gitTools
    #
    # Options declared by the injected git-tools NixOS module.  The module
    # contributes rules, a skill, and packages only when enable = true.
    # Individual features can be turned off independently.
    # -------------------------------------------------------------------------
    workspace.gitTools.enable = true;
    # workspace.gitTools.rules    = false;  # uncomment to suppress git-rules.md
    # workspace.gitTools.skill    = false;  # uncomment to suppress GitWorkflow.md
    # workspace.gitTools.packages = false;  # uncomment to skip git + delta

    # -------------------------------------------------------------------------
    # workspace.file
    #
    # Arbitrary files written into the root of the target directory.
    # Values are either plain strings (coerced to { text = …; }) or
    # { text = …; } / { source = …; } submodules.
    # Set dontIgnore = true to exclude a file from the auto-.gitignore.
    # -------------------------------------------------------------------------
    workspace.file."README.md" = {
      dontIgnore = true;   # project README should stay tracked in git
      text = ''
        # sample-workspace

        This directory was provisioned by the sample-workspace alice-module example.
      '';
    };

    workspace.file."config/settings.json" = builtins.toJSON {
      theme   = "dark";
      autosave = true;
    };

    # -------------------------------------------------------------------------
    # workspace.bob.rules
    #
    # Markdown rule files written under .bob/rules/ in the target directory.
    # -------------------------------------------------------------------------
    workspace.bob.rules."sample-rules.md" = ''
      # Sample rules

      - Always write tests.
      - Prefer explicit over implicit.
    '';

    # -------------------------------------------------------------------------
    # workspace.bob.skills
    #
    # Skill files written under .bob/skills/ in the target directory.
    # -------------------------------------------------------------------------
    workspace.bob.skills."SampleSkill.md" = ''
      ---
      name: sample-skill
      description: A placeholder skill installed by the sample workspace.
      ---

      This skill does nothing yet — replace with real content.
    '';

    # -------------------------------------------------------------------------
    # workspace.bob.mcpServers
    #
    # MCP server registrations written into .bob/mcp.json.
    # Use `type`/`url`/`headers` for HTTP servers; `command`/`args`/`env` for
    # stdio servers.
    # -------------------------------------------------------------------------
    workspace.bob.mcpServers."sample-stdio-server" = {
      command     = "${pkgs.nodejs}/bin/node";
      args        = [ "/path/to/server.js" ];
      env         = { LOG_LEVEL = "info"; };
      alwaysAllow = [ "read" ];
    };

    workspace.bob.mcpServers."sample-http-server" = {
      type    = "http";
      url     = "https://mcp.example.com/";
      headers = { Authorization = "Bearer \${env:EXAMPLE_TOKEN}"; };
    };

    # -------------------------------------------------------------------------
    # workspace.packages
    #
    # Nix packages whose binaries are symlinked into .local/bin/.
    # -------------------------------------------------------------------------
    workspace.packages = [ pkgs.ripgrep pkgs.jq ];

    # -------------------------------------------------------------------------
    # workspace.claude.rules / skills / mcpServers
    #
    # Claude Code: rules under .claude/rules/, skills under .claude/skills/
    # (each skill is a directory containing SKILL.md), MCP servers in the
    # root .mcp.json.
    # -------------------------------------------------------------------------
    workspace.claude.rules."sample-claude-rules.md" = ''
      # Claude Code rules

      - Follow the repository conventions in AGENTS.md.
    '';

    workspace.claude.skills."sample-claude-skill".source =
      ./skills/sample-claude-skill;

    workspace.claude.mcpServers."sample-claude-server" = {
      command = "${pkgs.nodejs}/bin/node";
      args    = [ "/path/to/claude-server.js" ];
    };

    workspace.claude.mcpServers."sample-claude-http-server" = {
      url     = "https://mcp.claude-example.com/";
      headers = { Authorization = "Bearer \${env:CLAUDE_TOKEN}"; };
    };

    # -------------------------------------------------------------------------
    # workspace.opencode.rules / skills / mcpServers
    #
    # OpenCode: rules under .opencode/rule/, skills under .opencode/skills/,
    # MCP servers in the root opencode.json.
    # -------------------------------------------------------------------------
    workspace.opencode.rules."sample-opencode-rules.md" = ''
      # OpenCode rules

      - Prefer small, focused commands.
    '';

    workspace.opencode.skills."sample-opencode-skill/SKILL.md" = ''
      ---
      name: sample-opencode-skill
      description: A placeholder OpenCode skill installed by the sample workspace.
      ---

      This skill does nothing yet — replace with real content.
    '';

    workspace.opencode.mcpServers."sample-opencode-server" = {
      command = "npx";
      args    = [ "-y" "sample-opencode-server" ];
      env     = { LOG_LEVEL = "info"; };
    };

    # -------------------------------------------------------------------------
    # workspace.codex.rules / skills / mcpServers
    #
    # Codex: rule fragments are concatenated (with markers) into the root
    # AGENTS.md, skills live under .codex/skills/, and MCP servers are
    # written to .codex/config.toml as [mcp_servers.<name>] tables (stdio
    # only — url-based servers are rejected at evaluation time).
    # -------------------------------------------------------------------------
    workspace.codex.rules."sample-codex-rules.md" = ''
      # Codex rules

      - Keep the build green.
    '';

    workspace.codex.skills."sample-codex-skill/SKILL.md" = ''
      ---
      name: sample-codex-skill
      description: A placeholder Codex skill installed by the sample workspace.
      ---

      This skill does nothing yet — replace with real content.
    '';

    workspace.codex.mcpServers."sample-codex-server" = {
      command = "npx";
      args    = [ "-y" "sample-codex-server" ];
    };

    # -------------------------------------------------------------------------
    # workspace.piagent.rules / skills / mcpServers
    #
    # Pi (pi.dev): rule fragments are concatenated into the root AGENTS.md
    # (after any codex fragments), skills live under .pi/skills/, and MCP
    # servers are written to .pi/mcp.json.
    # -------------------------------------------------------------------------
    workspace.piagent.rules."sample-pi-rules.md" = ''
      # Pi rules

      - Ask before deleting anything.
    '';

    workspace.piagent.skills."sample-pi-skill/SKILL.md" = ''
      ---
      name: sample-pi-skill
      description: A placeholder Pi skill installed by the sample workspace.
      ---

      This skill does nothing yet — replace with real content.
    '';

    workspace.piagent.mcpServers."sample-pi-server" = {
      command = "npx";
      args    = [ "-y" "sample-pi-server" ];
    };

    # -------------------------------------------------------------------------
    # workspace.hermes.rules / skills / mcpServers
    #
    # Hermes: rule fragments are concatenated into the root .hermes.md (the
    # highest-priority Hermes context file), skills live under
    # .hermes/skills/, and MCP servers are written to
    # .hermes/mcp-servers.yaml — a fragment that must be merged into
    # ~/.hermes/config.yaml, because Hermes has no project-level MCP config.
    # -------------------------------------------------------------------------
    workspace.hermes.rules."sample-hermes-rules.md" = ''
      # Hermes rules

      - Report what you did after each task.
    '';

    workspace.hermes.skills."sample-hermes-skill/SKILL.md" = ''
      ---
      name: sample-hermes-skill
      description: A placeholder Hermes skill installed by the sample workspace.
      ---

      This skill does nothing yet — replace with real content.
    '';

    workspace.hermes.mcpServers."sample-hermes-server" = {
      command = "npx";
      args    = [ "-y" "sample-hermes-server" ];
    };

  };
}
