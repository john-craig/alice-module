# modules/workspaces.nix
#
# Core workspace-building machinery.
#
# ─────────────────────────────────────────────────────────────────────────────
# PUBLIC API — two entry points
# ─────────────────────────────────────────────────────────────────────────────
#
# 1. mkWorkspaceConfig  name moduleFile { extraModules? }
#    ────────────────────────────────────────────────────────────
#    System-independent.  Returns a workspace configuration object:
#
#      wsCfg.configBlock            – the raw config block passed in
#      wsCfg.config                 – evaluated workspace.* options attrset
#      wsCfg.override  overrideFn   – new wsCfg with config transformed by overrideFn
#      wsCfg.provision pkgs         – writeShellApplication that provisions a directory
#
#    Intended for use in `workspaceConfigurations` flake outputs:
#
#      workspaceConfigurations."my-workspace" =
#        alice.lib.mkWorkspaceConfig "my-workspace" ./workspace.nix {};
#
#    To get a runnable derivation for a specific system:
#
#      wsCfg.provision (import nixpkgs { system = "x86_64-linux"; })
#
# 2. mkWorkspace  name moduleFile          (legacy / convenience)
#    ─────────────────────────────────────
#    System-bound.  Returns a writeShellApplication derivation (the provisioning
#    script) with .override attached.  Maintained for backwards compatibility
#    and convenience when the consumer already has a pkgs in scope.
#
#      drv              – the workspace-<name> provisioning script
#      drv.override fn  – new drv with config transformed by fn
#
# ─────────────────────────────────────────────────────────────────────────────
# WORKSPACE MODULE FORMAT
# ─────────────────────────────────────────────────────────────────────────────
#
#   { pkgs, workspaces, utils }:
#   {
#     workspaces."my-workspace" = {
#       workspace.file."hello.txt" = "Hello, world!\n";
#
#       # Bob — .bob/rules/, .bob/skills/, .bob/mcp.json
#       workspace.bob.rules."my-rule.md" = { source = utils.root "rules/my-rule.md"; };
#       workspace.bob.skills."MySkill.md" = { source = utils.root "skills/MySkill.md"; };
#       workspace.bob.mcpServers.my-server.command = "npx";
#
#       # Claude Code — .claude/rules/, .claude/skills/, .mcp.json
#       workspace.claude.rules."my-rule.md" = "…";
#       workspace.claude.skills."MySkill/SKILL.md" = { … };
#       workspace.claude.mcpServers.my-server.command = "npx";
#
#       # OpenCode — .opencode/rule/, .opencode/skills/, opencode.json
#       workspace.opencode.rules."my-rule.md" = "…";
#       workspace.opencode.skills."MySkill/SKILL.md" = { … };
#       workspace.opencode.mcpServers.my-server.command = "npx";
#
#       # Codex — AGENTS.md (concatenated), .codex/skills/, .codex/config.toml
#       workspace.codex.rules."fragment.md" = "…";
#       workspace.codex.skills."MySkill/SKILL.md" = { … };
#       workspace.codex.mcpServers.my-server.command = "npx";
#
#       # Pi (piagent) — AGENTS.md (concatenated), .pi/skills/, .pi/mcp.json
#       workspace.piagent.rules."fragment.md" = "…";
#       workspace.piagent.skills."MySkill/SKILL.md" = { … };
#       workspace.piagent.mcpServers.my-server.command = "npx";
#
#       # Hermes — .hermes.md (concatenated), .hermes/skills/,
#       #           .hermes/mcp-servers.yaml (merge fragment)
#       workspace.hermes.rules."fragment.md" = "…";
#       workspace.hermes.skills."MySkill/SKILL.md" = { … };
#       workspace.hermes.mcpServers.my-server.command = "npx";
#
#       workspace.packages = [ pkgs.ripgrep ];
#     };
#   }
#
# `utils.root relPath`       resolves a path relative to the flake root.
# `utils.repo repo relPath`  resolves a path inside an externally fetched repo.
#
{ pkgs, flakeRoot, nativeOverride ? null }:

let
  lib = pkgs.lib;

  # ---------------------------------------------------------------------------
  # fileEntry — submodule for a single file declaration
  # ---------------------------------------------------------------------------
  fileEntryType = lib.types.submodule {
    options = {
      text = lib.mkOption {
        type        = lib.types.nullOr lib.types.lines;
        default     = null;
        description = "Inline text content for the file.";
      };
      source = lib.mkOption {
        type        = lib.types.nullOr lib.types.path;
        default     = null;
        description = "Nix path to copy verbatim into the target directory.";
      };
      dontIgnore = lib.mkOption {
        type        = lib.types.bool;
        default     = false;
        description = ''
          When true, this file is not added to the workspace `.gitignore`.
          By default every file written by the module is appended to `.gitignore`.
        '';
      };
    };
  };

  # Coerce a plain string into { text = s; } so the shorthand still works.
  coercedFileEntry =
    lib.types.coercedTo lib.types.lines (s: { text = s; }) fileEntryType;

  # ---------------------------------------------------------------------------
  # mcpServerType — submodule for a single MCP server declaration.
  # Shared by every harness namespace (bob, claude, opencode, codex, piagent,
  # hermes); each harness renders the entry into its own native format.
  # ---------------------------------------------------------------------------
  mcpServerType = lib.types.submodule {
    options = {
      type = lib.mkOption {
        type        = lib.types.nullOr lib.types.str;
        default     = null;
        description = ''
          Transport type (e.g. "streamable-http").
          Set for HTTP-based servers; omit for stdio servers.
          (Only interpreted by workspace.bob.mcpServers; other harnesses
          derive the transport from url/command.)
        '';
      };
      url = lib.mkOption {
        type        = lib.types.nullOr lib.types.str;
        default     = null;
        description = "URL for HTTP-based MCP servers.";
      };
      headers = lib.mkOption {
        type        = lib.types.attrsOf lib.types.str;
        default     = {};
        description = ''
          HTTP headers sent with every request to an
          HTTP-based MCP server (e.g. Authorization).
          Only applicable for HTTP servers.
        '';
      };
      command = lib.mkOption {
        type        = lib.types.nullOr lib.types.str;
        default     = null;
        description = "Executable to run for stdio MCP servers.";
      };
      args = lib.mkOption {
        type        = lib.types.listOf lib.types.str;
        default     = [];
        description = "Command-line arguments passed to the server executable.";
      };
      env = lib.mkOption {
        type        = lib.types.attrsOf lib.types.str;
        default     = {};
        description = "Environment variables set when the server process starts.";
      };
      alwaysAllow = lib.mkOption {
        type        = lib.types.listOf lib.types.str;
        default     = [];
        description = ''
          Tool names that are auto-approved without user confirmation.
          Only supported by workspace.bob.mcpServers; setting it under any
          other harness namespace fails evaluation.
        '';
      };
    };
  };

  # ---------------------------------------------------------------------------
  # Harness layout table — the single source of truth for every harness
  # namespace.  Option declaration, provisioning, non-native checks, and print
  # serialisation all iterate this table.
  #
  #   rulesMode   "directory" — each rules entry maps to
  #                `<rulesTarget>/<attr name>` (a rule file).
  #               "concat"    — rule fragments from every harness targeting
  #                the same `rulesTarget` are concatenated into one file.
  #   skillsTarget  directory every skills entry maps into.
  #   mcpTarget     MCP configuration file rendered from mcpServers.
  #   renderer      entry in mcpRenderers used for this harness.
  # ---------------------------------------------------------------------------
  harnesses = {
    bob = {
      title       = "Bob";
      rulesMode   = "directory";
      rulesTarget = ".bob/rules/";
      skillsTarget = ".bob/skills/";
      mcpTarget   = ".bob/mcp.json";
      renderer    = "bob";
    };
    claude = {
      title       = "Claude Code";
      rulesMode   = "directory";
      rulesTarget = ".claude/rules/";
      skillsTarget = ".claude/skills/";
      mcpTarget   = ".mcp.json";
      renderer    = "claude";
    };
    opencode = {
      title       = "OpenCode";
      rulesMode   = "directory";
      rulesTarget = ".opencode/rule/";
      skillsTarget = ".opencode/skills/";
      mcpTarget   = "opencode.json";
      renderer    = "opencode";
    };
    codex = {
      title       = "Codex";
      rulesMode   = "concat";
      rulesTarget = "AGENTS.md";
      skillsTarget = ".codex/skills/";
      mcpTarget   = ".codex/config.toml";
      renderer    = "codex";
    };
    piagent = {
      title       = "Pi";
      rulesMode   = "concat";
      rulesTarget = "AGENTS.md";
      skillsTarget = ".pi/skills/";
      mcpTarget   = ".pi/mcp.json";
      renderer    = "pi";
    };
    hermes = {
      title       = "Hermes";
      rulesMode   = "concat";
      rulesTarget = ".hermes.md";
      skillsTarget = ".hermes/skills/";
      mcpTarget   = ".hermes/mcp-servers.yaml";
      renderer    = "hermes";
    };
  };

  # lib.attrNames returns sorted keys, giving a deterministic harness order:
  # bob, claude, codex, hermes, opencode, piagent.
  harnessNames = lib.attrNames harnesses;

  # ---------------------------------------------------------------------------
  # mkHarnessOptions — option block for one harness namespace.
  # ---------------------------------------------------------------------------
  mkHarnessOptions = name: h: {
    rules = lib.mkOption {
      type        = lib.types.attrsOf coercedFileEntry;
      default     = {};
      description =
        if h.rulesMode == "concat" then ''
          ${h.title} rule fragments concatenated into `${h.rulesTarget}` in the
          target directory.  The attribute name identifies the fragment.
          Fragments are emitted in sorted order — after any fragments from
          other harnesses targeting the same file — each preceded by an
          `<!-- alice-workspace: … -->` marker line.
        ''
        else ''
          ${h.title} rule files written under `${h.rulesTarget}` in the target
          directory.  The attribute name is the relative path beneath
          `${h.rulesTarget}`.
        '';
      example =
        if name == "bob" then {
          "dev-rules/myrules.md" = "# My rule\n";
          "dev-rules/extra.md"   = { source = ../rules/extra.md; };
        }
        else {
          "my-rules.md" = "# My rule\n";
        };
    };

    skills = lib.mkOption {
      type        = lib.types.attrsOf coercedFileEntry;
      default     = {};
      description = ''
        ${h.title} skill files written under `${h.skillsTarget}` in the target
        directory.  The attribute name is the relative path beneath
        `${h.skillsTarget}`.
      '';
      example = {
        "MySkill.md"       = "# My skill\n";
        "extra/MySkill.md" = { source = ../skills/MySkill.md; };
      };
    };

    mcpServers = lib.mkOption {
      default     = {};
      description = ''
        MCP servers to register in `${h.mcpTarget}` in the target directory.
        The attribute name is the server identifier; the value is a submodule
        describing the server's transport, command, arguments, environment
        variables, and auto-allowed tools.
      '';
      example =
        if name == "bob" then {
          open-websearch = {
            command     = "/nix/store/.../bin/npx";
            args        = [ "-y" "open-websearch@latest" ];
            env         = { MODE = "stdio"; };
            alwaysAllow = [ "search" "fetchWebContent" ];
          };
        }
        else {
          my-server = {
            command = "npx";
            args    = [ "-y" "my-server@latest" ];
          };
        };
      type = lib.types.attrsOf mcpServerType;
    };
  };

  # ---------------------------------------------------------------------------
  # workspaceOptions — the full NixOS-style module options accepted by every
  # workspace's config block.  Harness namespaces are generated from the
  # harness table; bob's options are byte-identical to the pre-table form.
  # ---------------------------------------------------------------------------
  workspaceOptions = {
    options.workspace =
      {
        file = lib.mkOption {
          type        = lib.types.attrsOf coercedFileEntry;
          default     = {};
          description = ''
            Files to create inside the target directory.
            The attribute name is the relative file path; the value is either
            a string (inline text) or a submodule with `text` or `source`.
          '';
          example = {
            "hello.txt"   = "Hello, world!\n";
            "config.yaml" = { source = ./config.yaml; };
          };
        };

        packages = lib.mkOption {
          type        = lib.types.listOf lib.types.package;
          default     = [];
          description = ''
            Packages whose binaries are symlinked into `.local/bin/` in the
            target directory.
          '';
          example = lib.literalExpression "[ pkgs.ripgrep pkgs.jq ]";
        };

        native = lib.mkOption {
          type        = lib.types.bool;
          default     = true;
          description = ''
            When `true` (the default), the workspace assumes that the Nix store
            and host-native tooling are available on the target host.  Set to
            `false` to declare that the Nix store must not be assumed present
            (e.g. containers or restricted environments).  In non-native mode
            the engine rejects any option that requires a permanent Nix store
            path: `workspace.packages`, `source`-based file entries, and MCP
            server commands that start with `/nix/store/`.
          '';
        };

        assertHostBinaries = lib.mkOption {
          type        = lib.types.listOf lib.types.str;
          default     = [];
          description = ''
            Short executable names (e.g. `"node"`, `"npx"`) that the workspace
            depends on being present on the target host.  At provision time
            (`alice switch`) each name is checked against a host binaries
            manifest file (default: `.alice/host-binaries` in the target
            directory).  Any name absent from the manifest causes provisioning
            to abort with a hard error before any file is written.

            This option is meaningful only when `workspace.native = false`.
            When `native = true`, a non-empty list produces a warning but is
            otherwise ignored.
          '';
          example = [ "node" "npx" ];
        };
      }
      // lib.mapAttrs (name: h: mkHarnessOptions name h) harnesses;
  };

  # ---------------------------------------------------------------------------
  # utils — helpers passed into every workspace module.
  #
  # `utils.root relPath`       →  <flakeRoot>/<relPath>   (a Nix path)
  # `utils.repo fetched path`  →  <fetched>/<path>        (a Nix path)
  # ---------------------------------------------------------------------------
  utils = {
    root  = relPath:        flakeRoot + "/${relPath}";
    repo  = repo: relPath: repo + "/${relPath}";
  };

  # ---------------------------------------------------------------------------
  # mkMcpServerJson — render a single Bob MCP server entry to its JSON-ready
  # attrset.  Keyed on `type`, exactly as before the harness-table refactor.
  # ---------------------------------------------------------------------------
  mkMcpServerJson = srv:
    if srv.type != null then
      { type = srv.type; url = srv.url; }
      // lib.optionalAttrs (srv.headers     != {}) { headers     = srv.headers; }
      // lib.optionalAttrs (srv.alwaysAllow != []) { alwaysAllow = srv.alwaysAllow; }
    else
      { command = srv.command; }
      // lib.optionalAttrs (srv.args        != []) { args        = srv.args; }
      // lib.optionalAttrs (srv.env         != {}) { env         = srv.env; }
      // lib.optionalAttrs (srv.alwaysAllow != []) { alwaysAllow = srv.alwaysAllow; };

  # ---------------------------------------------------------------------------
  # mcpRenderers — per-harness entry renderers.
  #
  # For the non-bob harnesses the entry kind is derived from the entry itself:
  # `url` set → HTTP form, `command` set → stdio form (validateMcpServer
  # guarantees exactly one is set).  Fields that are empty or null are omitted.
  # `alwaysAllow` is Bob-only and rejected elsewhere at evaluation time.
  # ---------------------------------------------------------------------------
  mcpRenderers = {
    # Bob — unchanged, keyed on `type`.
    bob = mkMcpServerJson;

    claude = srv:
      if srv.url != null then
        { type = "http"; url = srv.url; }
        // lib.optionalAttrs (srv.headers != {}) { headers = srv.headers; }
      else
        { command = srv.command; }
        // lib.optionalAttrs (srv.args != []) { args = srv.args; }
        // lib.optionalAttrs (srv.env  != {}) { env  = srv.env; };

    # OpenCode — stdio uses `type = "local"` with an argv array named
    # `command` and `environment` for env vars; HTTP uses `type = "remote"`.
    opencode = srv:
      if srv.url != null then
        { type = "remote"; url = srv.url; }
        // lib.optionalAttrs (srv.headers != {}) { headers = srv.headers; }
      else
        { type = "local"; command = [ srv.command ] ++ srv.args; }
        // lib.optionalAttrs (srv.env != {}) { environment = srv.env; };

    # Codex — stdio only (TOML tables; HTTP entries are rejected at
    # evaluation time by validateMcpServer).
    codex = srv:
      { command = srv.command; }
      // lib.optionalAttrs (srv.args != []) { args = srv.args; }
      // lib.optionalAttrs (srv.env  != {}) { env  = srv.env; };

    # Pi — "matches other MCP clients": stdio command/args/env, HTTP url/headers.
    pi = srv:
      if srv.url != null then
        { url = srv.url; }
        // lib.optionalAttrs (srv.headers != {}) { headers = srv.headers; }
      else
        { command = srv.command; }
        // lib.optionalAttrs (srv.args != []) { args = srv.args; }
        // lib.optionalAttrs (srv.env  != {}) { env  = srv.env; };

    # Hermes — YAML fragment under `mcp_servers`.
    hermes = srv:
      if srv.url != null then
        { url = srv.url; }
        // lib.optionalAttrs (srv.headers != {}) { headers = srv.headers; }
      else
        { command = srv.command; }
        // lib.optionalAttrs (srv.args != []) { args = srv.args; }
        // lib.optionalAttrs (srv.env  != {}) { env  = srv.env; };
  };

  # ---------------------------------------------------------------------------
  # validateMcpServer — evaluation-time validation for non-bob harnesses.
  # Returns an attrset of nulls, or throws with a message naming the entry.
  # ---------------------------------------------------------------------------
  validateMcpServer = wsName: harnessName: serverName: srv:
    if harnessName == "bob" then null
    else
      let
        optionPath = "workspace.${harnessName}.mcpServers.\"${serverName}\"";
        fail = condition: message:
          if condition
          then throw "alice workspace '${wsName}': ${message}"
          else null;

        _checkExclusive = fail (srv.url != null && srv.command != null)
          "${optionPath} sets both url and command. \
           Set exactly one: url for an HTTP server, command for a stdio server.";

        _checkRequired = fail (srv.url == null && srv.command == null)
          "${optionPath} sets neither url nor command. \
           Set exactly one: url for an HTTP server, command for a stdio server.";

        _checkAlwaysAllow = fail (srv.alwaysAllow != [])
          "${optionPath} sets alwaysAllow, which is only supported by \
           workspace.bob.mcpServers. Remove alwaysAllow from this entry.";

        _checkCodexHttp = fail (harnessName == "codex" && srv.url != null)
          "${optionPath} sets url, but the Codex TOML configuration \
           supports stdio MCP servers only.";
      in
      { inherit _checkExclusive _checkRequired _checkAlwaysAllow _checkCodexHttp; };

  # ---------------------------------------------------------------------------
  # Small scalar/serialisation helpers for the Codex TOML and Hermes YAML
  # renderers.  Both formats accept JSON-style double-quoted strings, so
  # builtins.toJSONString gives correct escaping for free.
  # ---------------------------------------------------------------------------
  scalar = s: builtins.toJSON s;

  # Bare key when it is a safe identifier, quoted otherwise.
  safeKey = k:
    if builtins.match "[A-Za-z0-9_-]+" k != null then k else scalar k;

  # Render already-rendered MCP entries as Codex TOML:
  #
  #   [mcp_servers.<name>]
  #   command = "npx"
  #   args = [ "-y", "server-fs" ]
  #   env = { LOG = "info" }
  #
  renderCodexToml = renderedServers:
    lib.concatStrings (lib.mapAttrsToList (name: entry:
      let
        fields = lib.mapAttrsToList (k: v:
          if builtins.isList v
          then "${safeKey k} = [ ${lib.concatStringsSep ", " (map scalar v)} ]"
          else if builtins.isAttrs v
          then "${safeKey k} = { ${lib.concatStringsSep ", " (lib.mapAttrsToList (ek: ev: "${safeKey ek} = ${scalar ev}") v)} }"
          else "${safeKey k} = ${scalar v}"
        ) entry;
      in
      "[mcp_servers.${safeKey name}]\n${lib.concatStringsSep "\n" fields}\n\n"
    ) renderedServers);

  # Render a value tree as block-style YAML.  Scalars are JSON-quoted strings
  # (valid YAML double-quoted scalars); lists and attrsets render as blocks.
  renderYamlNode = indent: v:
    if builtins.isString v then scalar v
    else if builtins.isList v then
      if v == [] then "[]"
      else lib.concatStringsSep "\n"
        (map (item: "${indent}- ${renderYamlNode "${indent}  " item}") v)
    else if v == {} then "{}"
    else lib.concatStringsSep "\n" (lib.mapAttrsToList (k: val:
      if builtins.isString val
      then "${indent}${safeKey k}: ${scalar val}"
      else "${indent}${safeKey k}:\n${renderYamlNode "${indent}  " val}"
    ) v);

  # Header comment for the Hermes MCP fragment.  Hermes reads MCP server
  # configuration only from the user-level ~/.hermes/config.yaml under
  # `mcp_servers`; there is no project-level discovery, so the fragment must
  # be merged manually.
  hermesMcpMergeNotice = ''
    # ---------------------------------------------------------------------------
    # Hermes MCP server fragment — generated by alice.
    #
    # Hermes reads MCP server configuration only from the user-level
    # ~/.hermes/config.yaml under `mcp_servers`; it does not discover
    # project-level MCP configuration.  Merge the entries below into your
    # ~/.hermes/config.yaml to activate them.
    # ---------------------------------------------------------------------------'';

  # ---------------------------------------------------------------------------
  # renderMcpConfig — render one harness's mcpServers option into its native
  # configuration document.  Bob's output is byte-identical to the pre-table
  # implementation (compact JSON via builtins.toJSON).
  # ---------------------------------------------------------------------------
  renderMcpConfig = harnessName: servers:
    let
      h = harnesses.${harnessName};
      rendered = lib.mapAttrs (_: mcpRenderers.${h.renderer}) servers;
    in
    if h.renderer == "codex" then
      renderCodexToml rendered
    else if h.renderer == "hermes" then
      hermesMcpMergeNotice + "\n\n" + renderYamlNode "" { mcp_servers = rendered; } + "\n"
    else
      builtins.toJSON { mcpServers = rendered; };

  # ---------------------------------------------------------------------------
  # assembleFiles — compute the complete target-path → fileEntry mapping from
  # the evaluated config, plus the multi-harness validation results.
  #
  # Returns { files, validation } where `validation` is forced (via deepSeq)
  # by both buildProvisionDrv and buildPrintDrv:
  #
  #   validation.duplicateCheck — null, or a throw naming duplicate targets
  #   validation.mcpServers     — list of per-server validation attrsets
  # ---------------------------------------------------------------------------
  assembleFiles = wsName: cfg:
    let
      # -----------------------------------------------------------------
      # Concat-mode rule fragments.
      # -----------------------------------------------------------------
      # Harnesses with concat-mode rules and at least one fragment, in sorted
      # harness order (codex before piagent for the shared AGENTS.md).
      concatHarnessNames = lib.filter (hName:
        harnesses.${hName}.rulesMode == "concat" && cfg.${hName}.rules != {}
      ) harnessNames;

      concatTargets =
        lib.unique (map (hName: harnesses.${hName}.rulesTarget) concatHarnessNames);

      # -----------------------------------------------------------------
      # Duplicate-target detection: every (target path, originating option
      # path) claim across all sources.  Harnesses sharing a concat target
      # emit one grouped claim — sharing is the intended behavior there.
      # -----------------------------------------------------------------
      fileClaims = lib.mapAttrsToList
        (k: _: { path = k; origin = "workspace.file.\"${k}\""; })
        cfg.file;

      concatClaims = map (target: {
        path   = target;
        origin = "${lib.concatStringsSep ", "
                   (map (hName: "workspace.${hName}.rules")
                     (lib.filter (hName: harnesses.${hName}.rulesTarget == target)
                       concatHarnessNames))} (concatenated)";
      }) concatTargets;

      harnessClaims = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        (if h.rulesMode == "directory" then
           lib.mapAttrsToList (k: _:
             { path = "${h.rulesTarget}${k}"; origin = "workspace.${hName}.rules.\"${k}\""; })
             cfg.${hName}.rules
         else [])
        ++ lib.mapAttrsToList (k: _:
             { path = "${h.skillsTarget}${k}"; origin = "workspace.${hName}.skills.\"${k}\""; })
             cfg.${hName}.skills
        ++ lib.optionals (cfg.${hName}.mcpServers != {})
             [ { path = h.mcpTarget; origin = "workspace.${hName}.mcpServers"; } ]
      ) harnessNames;

      claimsByPath = lib.foldl'
        (acc: c: acc // { ${c.path} = (acc.${c.path} or []) ++ [ c.origin ]; })
        {}
        (fileClaims ++ harnessClaims ++ concatClaims);

      duplicateTargets =
        lib.filterAttrs (path: origins: builtins.length origins > 1) claimsByPath;

      duplicateCheck =
        if duplicateTargets == {} then null
        else throw (lib.concatStringsSep "\n" (
          [ "alice workspace '${wsName}': duplicate provisioning target(s):" ]
          ++ lib.mapAttrsToList (path: origins:
               "  ${path} is declared by more than one option: ${lib.concatStringsSep ", " origins}")
               duplicateTargets
        ));

      # -----------------------------------------------------------------
      # Concat fragment rendering.
      # -----------------------------------------------------------------
      # Strip trailing newlines so fragment separation is exactly one blank
      # line regardless of how the user wrote the text.
      chomp = s: if lib.hasSuffix "\n" s then chomp (lib.removeSuffix "\n" s) else s;

      fragmentText = hName: key: entry:
        if entry.text != null then chomp entry.text
        else if entry.source == null then
          throw "alice workspace '${wsName}': workspace.${hName}.rules.\"${key}\" \
                sets neither text nor source."
        else if lib.pathIsDirectory entry.source then
          throw "alice workspace '${wsName}': workspace.${hName}.rules.\"${key}\" \
                uses source = …, which is a directory.  Concatenated rule fragments \
                must use text, or a source pointing at a single file."
        else chomp (builtins.readFile entry.source);

      concatEntries = lib.listToAttrs (map (target:
        let
          hNames = lib.filter (hName: harnesses.${hName}.rulesTarget == target)
                    concatHarnessNames;
          fragments = lib.concatMap (hName:
            lib.mapAttrsToList (key: entry: {
              marker     = "<!-- alice-workspace: workspace.${hName}.rules.\"${key}\" -->";
              text       = fragmentText hName key entry;
              dontIgnore = entry.dontIgnore;
            }) cfg.${hName}.rules
          ) hNames;
        in
        {
          name  = target;
          value = {
            text       = lib.concatStringsSep "\n\n"
                           (map (f: f.marker + "\n" + f.text) fragments) + "\n";
            source     = null;
            dontIgnore = lib.any (f: f.dontIgnore) fragments;
          };
        }
      ) concatTargets);

      # -----------------------------------------------------------------
      # Directory-mode rules, skills, and MCP config files.
      # -----------------------------------------------------------------
      directoryEntries = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        lib.optionals (h.rulesMode == "directory")
          (lib.mapAttrsToList (k: v: lib.nameValuePair "${h.rulesTarget}${k}" v)
            cfg.${hName}.rules)
      ) harnessNames;

      skillEntries = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        lib.mapAttrsToList (k: v: lib.nameValuePair "${h.skillsTarget}${k}" v)
          cfg.${hName}.skills
      ) harnessNames;

      mcpEntries = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        lib.optionals (cfg.${hName}.mcpServers != {})
          [{
            name  = h.mcpTarget;
            value = {
              text       = renderMcpConfig hName cfg.${hName}.mcpServers;
              source     = null;
              dontIgnore = false;
            };
          }]
      ) harnessNames;

      allFiles =
        cfg.file
        // builtins.listToAttrs directoryEntries
        // builtins.listToAttrs skillEntries
        // concatEntries
        // builtins.listToAttrs mcpEntries;

      # -----------------------------------------------------------------
      # Per-server MCP validation for the non-bob harnesses.
      # -----------------------------------------------------------------
      mcpServerValidations = lib.concatLists (lib.mapAttrsToList (hName: _:
        let servers = cfg.${hName}.mcpServers; in
        if servers == {} then []
        else lib.attrValues
          (lib.mapAttrs (sName: srv: validateMcpServer wsName hName sName srv) servers)
      ) harnesses);
    in
    {
      files = allFiles;
      validation = {
        inherit duplicateCheck;
        mcpServers = mcpServerValidations;
      };
    };

  # ---------------------------------------------------------------------------
  # mkNonNativeChecks — evaluate all non-native enforcement rules against cfg.
  # Returns null (native mode) or an attrset of check results.
  # Used with builtins.deepSeq to force evaluation before building a derivation.
  # ---------------------------------------------------------------------------
  mkNonNativeChecks = name: cfg:
    if cfg.native then null
    else
      let
        requireNative = condition: message:
          if !condition
          then throw "alice workspace '${name}': ${message}"
          else null;

        _checkPackages = requireNative
          (cfg.packages == [])
          "workspace.native = false but workspace.packages is non-empty. \
           Packages require Nix store paths and cannot be used in non-native mode. \
           Remove all entries from workspace.packages.";

        checkSourceEntry = optionPath: entries:
          lib.mapAttrsToList (key: entry:
            requireNative
              (entry.source == null)
              "${optionPath}.\"${key}\" uses source = …, which requires a Nix store path. \
               Use text = … instead, or remove the entry, when workspace.native = false."
          ) entries;

        _checkFileSources    = checkSourceEntry "workspace.file" cfg.file;
        _checkHarnessSources = lib.concatMap (hName:
          checkSourceEntry "workspace.${hName}.rules"  cfg.${hName}.rules
          ++ checkSourceEntry "workspace.${hName}.skills" cfg.${hName}.skills
        ) harnessNames;

        checkMcpCommands = optionPath: servers:
          lib.mapAttrsToList (serverName: srv:
            if srv.command == null then null
            else if lib.hasPrefix "/nix/store/" srv.command then
              requireNative false
                "${optionPath}.\"${serverName}\" has command = \"${srv.command}\", \
                 which is a Nix store path. Nix store paths are not permitted when \
                 workspace.native = false. Use a host binary name instead, or remove this server."
            else
              let binName = builtins.baseNameOf srv.command; in
              requireNative
                (builtins.elem binName cfg.assertHostBinaries)
                "${optionPath}.\"${serverName}\" uses command = \"${srv.command}\" \
                 (resolved name: \"${binName}\"), but \"${binName}\" is not listed in \
                 workspace.assertHostBinaries. Add \"${binName}\" to assertHostBinaries so \
                 alice can verify it is present on the target host at provision time."
          ) servers;

        _checkMcpCommands = lib.concatMap (hName:
          checkMcpCommands "workspace.${hName}.mcpServers" cfg.${hName}.mcpServers
        ) harnessNames;
      in
      {
        inherit _checkPackages _checkFileSources _checkHarnessSources
                _checkMcpCommands;
      };

  # ---------------------------------------------------------------------------
  # buildProvisionDrv — produce the workspace-<name> provisioning shell script.
  #
  # `provisionPkgs` is used for the build environment (writeShellApplication,
  # writeText, coreutils).  It may differ from the module-level `pkgs` used
  # for option type evaluation.
  # ---------------------------------------------------------------------------
  buildProvisionDrv = name: cfg: provisionPkgs:
    let
      assembled = assembleFiles name cfg;
      allFiles  = assembled.files;

      toStorePath = destName: entry:
        if entry.source != null then entry.source
        else provisionPkgs.writeText destName entry.text;

      gitignorePaths = lib.filter (p: !(allFiles.${p}.dontIgnore or false))
                         (lib.attrNames allFiles);

      gitignoreStatement =
        if gitignorePaths == [] then ""
        else
          let
            addLines = lib.concatStringsSep "\n" (
              map (p: ''grep -qxF ${lib.escapeShellArg p} "$GITIGNORE" || echo ${lib.escapeShellArg p} >> "$GITIGNORE"'')
                gitignorePaths
            );
          in
          ''
            GITIGNORE="$TARGET_DIR/.gitignore"
            touch "$GITIGNORE"
            ${addLines}
            echo "  updated .gitignore"
          '';

      writeStatements = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (filePath: entry:
          let stored = toStorePath filePath entry; in
          ''
            if [ -d "${stored}" ]; then
              mkdir -p "$TARGET_DIR/${filePath}"
              cp -r --no-preserve=mode "${stored}/." "$TARGET_DIR/${filePath}/"
              echo "  copied directory ${filePath}"
            else
              install -D --mode=0644 "${stored}" "$TARGET_DIR/${filePath}"
              echo "  wrote ${filePath}"
            fi
          ''
        ) allFiles
      );

      linkStatements = lib.concatStringsSep "\n" (
        map (pkg:
          let binDir = "${lib.getBin pkg}/bin"; in
          ''
            if [ -d "${binDir}" ]; then
              mkdir -p "$TARGET_DIR/.local/bin"
              for bin in "${binDir}"/*; do
                [ -e "$bin" ] || continue
                ln -sf "$bin" "$TARGET_DIR/.local/bin/$(basename "$bin")"
                echo "  linked $(basename "$bin")"
              done
            fi
          ''
        ) cfg.packages
      );

      nonNativeChecks = mkNonNativeChecks name cfg;

      # Force all validation (non-native rules, duplicate targets, MCP entry
      # shape) before building the derivation.
      checks = {
        nonNative = nonNativeChecks;
        harnesses = assembled.validation;
      };
    in
    builtins.deepSeq checks
    provisionPkgs.writeShellApplication {
      name          = "workspace-${name}";
      runtimeInputs = [ provisionPkgs.coreutils ];

      text = ''
        set -euo pipefail

        usage() {
          cat <<'USAGE'
        Usage: workspace-${name} <directory>

        Sets up the "${name}" workspace in the given directory.

        Arguments:
          directory   Path to the target directory (must already exist)
        USAGE
        }

        if [ "$#" -ne 1 ]; then
          echo "Error: exactly one argument (directory) is required." >&2
          usage >&2
          exit 1
        fi

        TARGET_DIR="$1"

        if [ ! -d "$TARGET_DIR" ]; then
          echo "Error: directory does not exist: $TARGET_DIR" >&2
          exit 1
        fi

        echo "Setting up workspace '${name}' in $TARGET_DIR ..."
        ${writeStatements}
        ${linkStatements}
        ${gitignoreStatement}
        echo "Done."
      '';
    };

  # ---------------------------------------------------------------------------
  # buildPrintDrv — produce the workspace-<name>-print config-inspection script.
  #
  # The evaluated config is serialised to a Nix expression at build time via
  # lib.generators.toPretty and baked into the store.  The shell script
  # simply installs that store path to the caller-supplied output file — no
  # runtime Nix evaluation is required.
  # ---------------------------------------------------------------------------
  buildPrintDrv = name: cfg: printPkgs:
    let
      serializeEntry = entry: {
        inherit (entry) dontIgnore;
        text   = entry.text;
        source = if entry.source != null then builtins.toString entry.source else null;
      };

      harnessSections = lib.mapAttrs (hName: h: {
        rules      = lib.mapAttrs (_: serializeEntry) cfg.${hName}.rules;
        skills     = lib.mapAttrs (_: serializeEntry) cfg.${hName}.skills;
        mcpServers = lib.mapAttrs (_: mcpRenderers.${h.renderer}) cfg.${hName}.mcpServers;
      }) harnesses;

      assembled = assembleFiles name cfg;

      configNix = printPkgs.writeText "workspace-${name}-config.nix"
        (lib.generators.toPretty {} ({
          inherit name;
          file     = lib.mapAttrs (_: serializeEntry) cfg.file;
          packages = map (p: builtins.toString (lib.getBin p)) cfg.packages;
        } // harnessSections));
    in
    # Force the same validation as provisioning so an invalid workspace
    # cannot be printed as if it were valid.
    builtins.deepSeq assembled.validation
    printPkgs.writeShellApplication {
      name          = "workspace-${name}-print";
      runtimeInputs = [ printPkgs.coreutils ];

      text = ''
        set -euo pipefail

        usage() {
          cat <<'USAGE'
        Usage: workspace-${name}-print <output-file>

        Prints the "${name}" workspace configuration as a Nix expression to
        the given file.

        Arguments:
          output-file   Destination file path (parent directory must exist).
        USAGE
        }

        if [ "$#" -ne 1 ]; then
          echo "Error: exactly one argument (output-file) is required." >&2
          usage >&2
          exit 1
        fi

        OUTPUT_FILE="$1"

        install -D --mode=0644 "${configNix}" "$OUTPUT_FILE"
        echo "Workspace '${name}' configuration written to $OUTPUT_FILE"
      '';
    };

  # ---------------------------------------------------------------------------
  # buildWorkspaceConfig — system-independent core builder.
  #
  # Returns:
  #   wsCfg.configBlock    – the raw config block passed in
  #   wsCfg.config         – evaluated workspace.* options attrset
  #   wsCfg.override fn    – new wsCfg with configBlock transformed by fn
  #   wsCfg.provision pkgs – workspace-<name> provisioning derivation
  #   wsCfg.print     pkgs – workspace-<name>-print config-inspection derivation
  #
  # `extraModules` – additional NixOS-style modules injected into evalModules.
  #   Modules receive `pkgs` (the closure-level one) via `_module.args`.
  # ---------------------------------------------------------------------------
  buildWorkspaceConfig = name: configBlock: extraModules:
    let
      evaluated = lib.evalModules {
        modules =
          [ workspaceOptions ]
          ++ extraModules
          ++ [
            { config = configBlock; }
            # Inject pkgs so extra modules can reference e.g. pkgs.git.
            { _module.args = { inherit pkgs; }; }
          ]
          ++ lib.optional (nativeOverride != null) {
            config.workspace.native = lib.mkForce nativeOverride;
          };
      };

      cfg = evaluated.config.workspace;
    in
    {
      # The raw config block attrset (pre-evaluation).
      # Re-export this from a workspace module file to let mkWorkspace/
      # mkWorkspaceConfig import the result under a new name.
      inherit configBlock;

      # The effective extra-modules list (inline + call-time) used for this
      # workspace's evaluation. Re-export it alongside configBlock for a
      # faithful recreation under a new name:
      #   workspaces."<name>" =
      #     wsCfg.configBlock // { extraModules = wsCfg.extraModules; };
      inherit extraModules;

      # The fully-evaluated workspace options attrset.
      config = cfg;

      # Return a new wsCfg with the config block transformed by overrideFn.
      # extraModules are preserved across the override.
      override = overrideFn:
        buildWorkspaceConfig name (overrideFn configBlock) extraModules;

      # Return a provisioning writeShellApplication for the given pkgs.
      provision = provisionPkgs: buildProvisionDrv name cfg provisionPkgs;

      # Return a config-inspection writeShellApplication for the given pkgs.
      print = printPkgs: buildPrintDrv name cfg printPkgs;
    };

  # ---------------------------------------------------------------------------
  # bindWorkspaceConfig — legacy compatibility wrapper.
  #
  # Eagerly calls .provision with boundPkgs and attaches .override so the
  # return value is a derivation (not a wsCfg attrset), matching the old API.
  # ---------------------------------------------------------------------------
  bindWorkspaceConfig = name: configBlock: extraModules: boundPkgs:
    let
      wsCfg   = buildWorkspaceConfig name configBlock extraModules;
      provDrv = wsCfg.provision boundPkgs;
    in
    provDrv // {
      override = overrideFn:
        bindWorkspaceConfig name (overrideFn configBlock) extraModules boundPkgs;
      print = wsCfg.print boundPkgs;
    };

in
{
  # ---------------------------------------------------------------------------
  # mkWorkspaceConfig — system-independent public entry point.
  #
  # Returns a workspace configuration object (see buildWorkspaceConfig above).
  # Use this to populate `workspaceConfigurations` flake outputs.
  #
  # `extraModules` may be supplied in two ways (both are merged):
  #
  #   1. Inside the workspace closure:
  #        workspaces."my-ws" = {
  #          extraModules = [ ./my-module.nix ];
  #          workspace.file."hello.txt" = "hello";
  #        };
  #
  #   2. At call time (legacy / external injection):
  #        engine.mkWorkspaceConfig "my-ws" ./workspace.nix
  #          { extraModules = [ ./my-module.nix ]; }
  #
  # Both lists are concatenated; either may be empty.
  # ---------------------------------------------------------------------------
  mkWorkspaceConfig = name: moduleFile:
    { extraModules ? [] }:
    let
      returned = (import moduleFile) { inherit pkgs utils; workspaces = {}; };
      raw      = returned.workspaces.${name};

      inlineModules = raw.extraModules or [];
      configBlock   = builtins.removeAttrs raw [ "extraModules" ];

      allExtraModules = inlineModules ++ extraModules;
    in
    buildWorkspaceConfig name configBlock allExtraModules;

  # ---------------------------------------------------------------------------
  # mkWorkspace — system-bound legacy entry point.
  #
  # Returns a writeShellApplication derivation (workspace-<name>) with
  # .override attached, bound to the module-level pkgs.
  # Passes no extraModules — for module injection use mkWorkspaceConfig.
  # ---------------------------------------------------------------------------
  mkWorkspace = name: moduleFile:
    let
      returned    = (import moduleFile) { inherit pkgs utils; workspaces = {}; };
      raw         = returned.workspaces.${name};
      inlineModules = raw.extraModules or [];
      configBlock = builtins.removeAttrs raw [ "extraModules" ];
    in
    bindWorkspaceConfig name configBlock inlineModules pkgs;
}
