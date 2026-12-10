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
#       # OpenCode — .opencode/rule/, .opencode/skills/, .opencode/opencode.json
#       # (every rule is referenced from the generated config's
#       #  `instructions` array; the root opencode.json and AGENTS.md stay
#       #  user-owned)
#       workspace.opencode.rules."my-rule.md" = "…";
#       workspace.opencode.skills."MySkill/SKILL.md" = { … };
#       workspace.opencode.mcpServers.my-server.command = "npx";
#
#       # Codex — .codex/skills/, .codex/config.toml (no rules support:
#       #          declarations are accepted but skipped with a warning;
#       #          put standing instructions in a workspace.file entry
#       #          such as AGENTS.md instead)
#       workspace.codex.skills."MySkill/SKILL.md" = { … };
#       workspace.codex.mcpServers.my-server.command = "npx";
#
#       # Pi (piagent) — .pi/skills/, .pi/mcp.json (no rules support; see
#       #                 the Codex note above)
#       workspace.piagent.skills."MySkill/SKILL.md" = { … };
#       workspace.piagent.mcpServers.my-server.command = "npx";
#
#       # Hermes — .hermes/skills/, .hermes/mcp-servers.yaml (merge
#       #           fragment; no rules support; see the Codex note above)
#       workspace.hermes.skills."MySkill/SKILL.md" = { … };
#       workspace.hermes.mcpServers.my-server.command = "npx";
#
#       # Agent namespace — harness-neutral assets fanned out to every
#       # harness listed in workspace.harnesses (any harness in the table;
#       # a kind a harness does not support — rules for codex, piagent,
#       # hermes — is skipped with a warning).
#       # The two declarations below produce the identical
#       # .bob/skills/my-generic-skill/SKILL.md tree:
#       workspace.harnesses = [ "bob" ];
#       workspace.agent.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";
#       # …is equivalent to:
#       workspace.bob.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";
#       # agent rules and MCP servers fan out the same way; agent servers
#       # merge with each target harness's own into its single config file.
#
#       workspace.packages = [ pkgs.ripgrep ];
#     };
#   }
#
# `utils.root relPath`       resolves a path relative to the flake root.
# `utils.repo repo relPath`  resolves a path inside an externally fetched repo.
#
# `nativeOverride`    (optional) forces workspace.native (CLI --native /
#                     --non-native); null defers to the module value.
# `harnessesOverride` (optional) forces workspace.harnesses (CLI
#                     --harness, repeatable); null defers to the module
#                     value.  Mirrors nativeOverride.
#
{ pkgs, flakeRoot, nativeOverride ? null, harnessesOverride ? null }:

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
          Deprecated no-op.  Alice no longer maintains an ignore
          file: native-mode assets are symlinks into the Nix store,
          and users decide for themselves what to commit.  The option
          is kept so existing workspace files keep evaluating.
        '';
      };
    };
  };

  # Coerce shorthand entry values into the fileEntry submodule:
  #
  #   a bare path   → { source = <path>; }
  #   a bare string → { text = <string>; }
  #   an attrset    → used as-is
  #
  # The path coercion MUST be the outer layer: types.lines checks
  # isStringLike, which also accepts paths, so a path that reaches the lines
  # coercion would land in `text` as a path value and fail much later with a
  # confusing error.  coercedTo passes values that do not match its from-type
  # through unchanged, so strings and attrsets never hit the path coercion.
  coercedFileEntry =
    lib.types.coercedTo lib.types.path (p: { source = p; })
      (lib.types.coercedTo lib.types.lines (s: { text = s; }) fileEntryType);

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
          Only supported by harnesses whose module sets supportsAlwaysAllow
          (currently workspace.bob.mcpServers, directly or via
          workspace.agent.mcpServers with Bob targeted in
          workspace.harnesses); setting it for any other harness fails
          evaluation.
        '';
      };
    };
  };

  # ---------------------------------------------------------------------------
  # Harness layout table — the single source of truth for every harness
  # namespace.  Option declaration, provisioning, non-native checks, and print
  # serialisation all iterate this table.
  #
  #   supports     per-asset-kind capability flags.  `supports.rules` marks
  #                whether the harness natively takes rules: harnesses
  #                without support keep the option (accepted for
  #                compatibility) but entries are skipped at provisioning
  #                time with a warning.
  #   rulesMode   "directory" — each rules entry maps to
  #                `<rulesTarget>/<attr name>` (a rule file).  Present only
  #                on harnesses with `supports.rules = true`.
  #   skillsTarget  directory every skills entry maps into.
  #   mcpTarget     MCP configuration file rendered from mcpServers — and,
  #                 for harness modules providing `renderConfigDoc`
  #                 (opencode), from rules as well.
  #   renderer      entry in mcpRenderers used for this harness.
  # ---------------------------------------------------------------------------
  # Harness modules — extracted harness definitions (modules/harnesses/*.nix).
  # Each module provides a layout record (`harness`), an MCP entry renderer
  # (`mcpRenderer`), capability flags (e.g. `supportsAlwaysAllow`), and
  # option-example fragments.  Migrating a harness means moving its record
  # into modules/harnesses/ and deleting the inline copy below; the table,
  # renderer set, and workspace.harnesses enum all follow automatically.
  # ---------------------------------------------------------------------------
  harnessModules = {
    bob = import ./harnesses/bob.nix { inherit lib; };
    claude = import ./harnesses/claude.nix { inherit lib; };
    opencode = import ./harnesses/opencode.nix { inherit lib; };
  };

  # The layout table: extracted harness modules first, then the harnesses
  # still defined inline.  lib.attrNames returns sorted keys, giving a
  # deterministic harness order: bob, claude, codex, hermes, opencode, piagent.
  harnesses =
    (lib.mapAttrs (_: m: m.harness) harnessModules)
    // {
      codex = {
        title        = "Codex";
        supports     = { rules = false; };
        skillsTarget = ".codex/skills/";
        mcpTarget    = ".codex/config.toml";
        renderer     = "codex";
      };
      piagent = {
        title        = "Pi";
        supports     = { rules = false; };
        skillsTarget = ".pi/skills/";
        mcpTarget    = ".pi/mcp.json";
        renderer     = "pi";
      };
      hermes = {
        title        = "Hermes";
        supports     = { rules = false; };
        skillsTarget = ".hermes/skills/";
        mcpTarget    = ".hermes/mcp-servers.yaml";
        renderer     = "hermes";
      };
    };

  harnessNames = lib.attrNames harnesses;

  # ---------------------------------------------------------------------------
  # mkHarnessOptions — option block for one harness namespace.
  # ---------------------------------------------------------------------------
  mkHarnessOptions = name: h:
    let
      # Harness-module-specific example fragments (bob gets richer examples
      # from modules/harnesses/bob.nix; others use the defaults below).
      examples = (harnessModules.${name} or {}).optionExamples or {};
    in
  {
    rules = lib.mkOption {
      type        = lib.types.attrsOf coercedFileEntry;
      default     = {};
      description =
        if !h.supports.rules then ''
          ${h.title} has no native rules support.  Declarations are accepted
          for compatibility with older configurations but are skipped at
          provisioning time with a warning; every other asset kind
          provisions normally.  For standing instructions, declare the file
          the harness reads (for example `AGENTS.md`) as a single
          `workspace.file` entry instead.
        ''
        else ''
          ${h.title} rule files written under `${h.rulesTarget}` in the target
          directory.  The attribute name is the relative path beneath
          `${h.rulesTarget}`.
        ''
        + lib.optionalString (hasConfigDoc name) ''
          Each deployed rule file is additionally referenced from the
          `instructions` array of the generated config document
          (`${h.mcpTarget}`) so the harness loads it.
        '';
      example = examples.rules or {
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
      example = examples.mcpServers or {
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
            The attribute name is the relative file path; the value is a
            string (inline text), a path (copied verbatim — a directory
            deploys its whole tree beneath the target path), or a submodule
            with `text` or `source`.
          '';
          example = {
            "hello.txt"   = "Hello, world!\n";
            "config.yaml" = { source = ./config.yaml; };
            "assets/logo" = ./assets/logo;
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

        cleanup = {
          enable = lib.mkOption {
            type        = lib.types.bool;
            default     = true;
            description = ''
              When `true` (the default), provisioning removes alice-owned
              assets (symlinks resolving into the Nix store) that the
              current configuration no longer declares; user files,
              directories, and foreign symlinks are never touched.
              `alice switch --no-clean` overrides this per run; `--clean`
              re-enables it.  Non-native deployments are exempt: copied
              assets cannot be recognized as alice-owned.
            '';
          };

          record = lib.mkOption {
            type        = lib.types.bool;
            default     = true;
            description = ''
              Deprecated no-op.  Alice no longer records deployed state
              in a lock file — cleanup discovers alice's assets by
              scanning for store-resolving symlinks.  The option is
              kept so existing workspace files keep evaluating; setting
              it to `false` prints a deprecation warning at provision
              time.  Use `workspace.cleanup.enable` to control cleanup.
            '';
          };
        };

        # -----------------------------------------------------------------
        # Agent namespace — harness-neutral assets fanned out to every
        # harness in workspace.harnesses (the extracted harness modules).
        # -----------------------------------------------------------------
        agent = {
          rules = lib.mkOption {
            type        = lib.types.attrsOf coercedFileEntry;
            default     = {};
            description = ''
              Harness-neutral rule files deployed to every harness listed in
              `workspace.harnesses`, at each target's rules location —
              identical to declaring the same entry under each target's own
              namespace.  Entries accept the same shapes as harness
              namespaces: inline text, a bare path, or a submodule with
              `text` or `source`.
            '';
            example = { "my-rule.md" = "# My rule\n"; };
          };

          skills = lib.mkOption {
            type        = lib.types.attrsOf coercedFileEntry;
            default     = {};
            description = ''
              Harness-neutral skill files deployed to every harness listed
              in `workspace.harnesses`, under each target's skills directory.
              A directory-valued entry (e.g. a bare `utils.repo` path)
              deploys its whole tree beneath
              `<target's skills directory>/<attribute name>/`.
            '';
            example = { "MySkill.md" = "# My skill\n"; };
          };

          mcpServers = lib.mkOption {
            type        = lib.types.attrsOf mcpServerType;
            default     = {};
            description = ''
              Harness-neutral MCP servers registered with every harness
              listed in `workspace.harnesses`, rendered in each target's
              native configuration format and merged with that harness's own
              `mcpServers` entries into a single configuration file.  A
              server name declared both here and under a target harness's
              own `mcpServers` fails evaluation.
            '';
          };
        };

        harnesses = lib.mkOption {
          type        = lib.types.listOf
                          (lib.types.enum (lib.attrNames harnesses));
          default     = [ "bob" ];
          description = ''
            Harnesses that `workspace.agent.*` assets are deployed to.  The
            supported values are every harness in the engine's layout
            table: `bob`, `claude`, `codex`, `hermes`, `opencode`, and
            `piagent`.  Assets of a kind a selected harness does not
            natively support (rules for `codex`, `piagent`, and `hermes`)
            are skipped with a provisioning warning while the rest fan out
            normally.  An empty list is only valid when no
            `workspace.agent.*` assets are declared.  `alice switch
            --harness <name>` (repeatable) overrides this list for one
            invocation.
          '';
          example = [ "bob" ];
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
  # mcpRenderers — per-harness entry renderers.
  #
  # Renderers for extracted harnesses come from their harness modules
  # (modules/harnesses/*.nix); the remaining harnesses are defined inline.
  # For the non-bob harnesses the entry kind is derived from the entry
  # itself: `url` set → HTTP form, `command` set → stdio form
  # (validateMcpServer guarantees exactly one is set).  Fields that are
  # empty or null are omitted.  `alwaysAllow` is Bob-only and rejected
  # elsewhere at evaluation time.
  # ---------------------------------------------------------------------------
  mcpRenderers =
    (lib.mapAttrs (_: m: m.mcpRenderer) harnessModules)
    // {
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
  # supportsAlwaysAllow — whether a harness accepts the alwaysAllow tool list
  # on MCP servers (data-driven from the harness modules).  The error message
  # below names every supporting namespace.
  # ---------------------------------------------------------------------------
  supportsAlwaysAllow = hName:
    (harnessModules.${hName} or {}).supportsAlwaysAllow or false;

  alwaysAllowSupporters =
    lib.concatStringsSep ", "
      (map (n: "workspace.${n}.mcpServers")
        (lib.attrNames (lib.filterAttrs (_: m: m.supportsAlwaysAllow or false)
          harnessModules)));

  # Whether a harness's module provides a config-document builder
  # (`renderConfigDoc`).  Such a module owns its whole generated config
  # file — including rules-triggered writes (OpenCode's `instructions`
  # array references every deployed rule file).  Harnesses without one
  # keep the engine default: the file is written from mcpServers only.
  hasConfigDoc = hName:
    (harnessModules.${hName} or {}).renderConfigDoc or null != null;

  # ---------------------------------------------------------------------------
  # validateMcpServer — evaluation-time validation for harnesses without
  # alwaysAllow support.  `optionPath` names the declaring option (a harness
  # namespace or the agent namespace with its fan-out target); `harnessName`
  # is the harness whose renderer constraints apply.  Returns an attrset of
  # nulls, or throws with a message naming the entry.
  # ---------------------------------------------------------------------------
  validateMcpServer = wsName: optionPath: harnessName: srv:
    if supportsAlwaysAllow harnessName then null
    else
      let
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
           ${alwaysAllowSupporters}. Remove alwaysAllow from this entry.";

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
  # renderMcpConfig — render one harness's effective MCP servers (and, for
  # harness modules providing a config-document builder, its effective rule
  # target paths) into the native configuration document.  Returns the file
  # text, or null when nothing should be written.  Bob's output is
  # byte-identical to the pre-table implementation (compact JSON via
  # builtins.toJSON).
  # ---------------------------------------------------------------------------
  renderMcpConfig = harnessName: servers: rulePaths:
    let
      h = harnesses.${harnessName};
      rendered = lib.mapAttrs (_: mcpRenderers.${h.renderer}) servers;
      # Harness modules providing renderConfigDoc own the whole document,
      # including the write/no-write decision.
      moduleDoc = (harnessModules.${harnessName} or {}).renderConfigDoc or null;
    in
    if moduleDoc != null then moduleDoc servers rulePaths
    else if servers == {} then null
    else if h.renderer == "codex" then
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
  #   validation.agentHarnesses — null, or a throw naming workspace.agent and
  #                              workspace.harnesses when assets lack targets
  #   validation.ruleSkips      — list of run-time warning messages for rules
  #                              declared (directly or via workspace.agent)
  #                              for harnesses without native rules support;
  #                              the entries are skipped, everything else
  #                              provisions normally
  #   validation.mcpServers     — list of per-server validation attrsets
  # ---------------------------------------------------------------------------
  assembleFiles = wsName: cfg:
    let
      # -----------------------------------------------------------------
      # Duplicate-target detection: every (target path, originating option
      # path) claim across all sources.
      # -----------------------------------------------------------------
      fileClaims = lib.mapAttrsToList
        (k: _: { path = k; origin = "workspace.file.\"${k}\""; })
        cfg.file;

      harnessClaims = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        (if h.supports.rules then
           lib.mapAttrsToList (k: _:
             { path = "${h.rulesTarget}${k}"; origin = "workspace.${hName}.rules.\"${k}\""; })
             cfg.${hName}.rules
         else [])
        ++ lib.mapAttrsToList (k: _:
             { path = "${h.skillsTarget}${k}"; origin = "workspace.${hName}.skills.\"${k}\""; })
             cfg.${hName}.skills
        ++ lib.optionals (configFires hName)
             [ { path = h.mcpTarget; origin = mcpOrigin hName; } ]
      ) harnessNames;

      # Agent-namespace claims at each selected harness's targets.  MCP
      # claims are folded into harnessClaims via effectiveMcp so each
      # harness's config file is claimed exactly once, merge-aware.
      agentClaims = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        (if h.supports.rules then
           lib.mapAttrsToList (k: _:
             { path = "${h.rulesTarget}${k}"; origin = "workspace.agent.rules.\"${k}\" (→ ${hName})"; })
             cfg.agent.rules
         else [])
        ++ lib.mapAttrsToList (k: _:
             { path = "${h.skillsTarget}${k}"; origin = "workspace.agent.skills.\"${k}\" (→ ${hName})"; })
             cfg.agent.skills
      ) agentTargets;

      claimsByPath = lib.foldl'
        (acc: c: acc // { ${c.path} = (acc.${c.path} or []) ++ [ c.origin ]; })
        {}
        (fileClaims ++ harnessClaims ++ agentClaims);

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
      # Agent-namespace guard: workspace.agent assets require at least one
      # target harness in workspace.harnesses.  Forcing cfg.harnesses here
      # also makes the enum type check unconditional for such workspaces.
      # -----------------------------------------------------------------
      agentHarnessesCheck =
        let
          agentEmpty =
            cfg.agent.rules == {} && cfg.agent.skills == {} && cfg.agent.mcpServers == {};
        in
        if agentEmpty || cfg.harnesses != [] then null
        else
          throw "alice workspace '${wsName}': workspace.agent declares assets \
                 but workspace.harnesses is empty.  Add the target harnesses, \
                 e.g. workspace.harnesses = [ \"bob\" ];, or declare the assets \
                 under a specific harness namespace such as workspace.bob.skills.";

      # -----------------------------------------------------------------
      # Agent-namespace fan-out: every workspace.agent.* asset deploys to
      # each harness in workspace.harnesses (the extracted harness
      # modules).  lib.unique keeps repeated harness names idempotent.
      # -----------------------------------------------------------------
      agentTargets = lib.unique cfg.harnesses;

      # Effective MCP server set for one harness: the harness namespace's
      # own servers merged with the agent servers fanned out to it.  A
      # server name declared in both sources would silently shadow one
      # side in the merged config file, so it is an error naming both.
      effectiveMcp = hName:
        let
          own    = cfg.${hName}.mcpServers;
          fanned = if lib.elem hName agentTargets then cfg.agent.mcpServers else {};
          collisions = lib.attrNames (lib.filterAttrs (n: _: own ? ${n}) fanned);
        in
        if collisions != [] then
          throw "alice workspace '${wsName}': MCP server(s) \
                 ${lib.concatStringsSep ", " (map (n: "\"${n}\"") collisions)} declared \
                 under both workspace.agent.mcpServers and \
                 workspace.${hName}.mcpServers. Use distinct names so both can be \
                 registered with ${harnesses.${hName}.title}."
        else own // fanned;

      # Merge-aware origin for the single per-harness mcpTarget claim.
      # Rules contribute to the config document — and therefore to this
      # claim's origin — only for harnesses whose document carries them
      # (OpenCode's instructions array).
      mcpOrigin = hName:
        let
          own    = cfg.${hName}.mcpServers != {};
          fanned = lib.elem hName agentTargets && cfg.agent.mcpServers != {};
          ruleSources = lib.optionals (hasConfigDoc hName)
            (lib.optional (cfg.${hName}.rules != {}) "workspace.${hName}.rules"
            ++ lib.optional (lib.elem hName agentTargets && cfg.agent.rules != {})
                 "workspace.agent.rules (→ ${hName})");
          serverSources =
            if own && fanned then
              [ "workspace.${hName}.mcpServers" "workspace.agent.mcpServers (merged)" ]
            else if own then [ "workspace.${hName}.mcpServers" ]
            else if fanned then [ "workspace.agent.mcpServers (→ ${hName})" ]
            else [];
        in
        lib.concatStringsSep " + " (serverSources ++ ruleSources);

      # Effective directory-mode rule target paths for one harness (own ∪
      # agent-fanned), sorted — a config document's `instructions` array
      # references every deployed rule file by its target path.  Name
      # collisions between the two sources are rejected by the
      # duplicate-target detection before anything deploys.
      effectiveRulePaths = hName:
        let
          h      = harnesses.${hName};
          fanned = if lib.elem hName agentTargets then cfg.agent.rules else {};
        in
        if !h.supports.rules then []
        else lib.sort (a: b: a < b)
          (map (k: "${h.rulesTarget}${k}") (lib.attrNames (cfg.${hName}.rules // fanned)));

      # The config file is claimed exactly when it is written: when
      # effective servers exist, or — for harnesses whose config document
      # carries rules (OpenCode's instructions) — when effective rules
      # exist.
      configFires = hName:
        effectiveMcp hName != {}
        || (hasConfigDoc hName && effectiveRulePaths hName != []);

      # -----------------------------------------------------------------
      # Unsupported-rules skips.  Harnesses without native rules support
      # keep the option (accepted for compatibility with older
      # configurations), but neither their own declarations nor
      # agent-fanned rules are provisioned: each affected harness and
      # source yields one warning the provisioning script prints at run
      # time.  Every other asset kind provisions normally.
      # -----------------------------------------------------------------
      ruleSkips = lib.concatMap (hName:
        let
          h      = harnesses.${hName};
          own    = lib.attrNames cfg.${hName}.rules;
          fanned = lib.optionals (lib.elem hName agentTargets)
                     (lib.attrNames cfg.agent.rules);
          # Single-line message (Nix keeps literal newlines in "\"
          # continuations of double-quoted strings, so the fragments are
          # joined with + instead).
          skipMsg = what: entries:
            "workspace '${wsName}': ${h.title} does not support rules; "
            + "skipping ${toString (builtins.length entries)} ${what} "
            + "(${lib.concatStringsSep ", " entries})";
        in
        lib.optionals (!h.supports.rules)
          (lib.optional (own != [])
             (skipMsg "rule(s) from workspace.${hName}.rules" own)
          ++ lib.optional (fanned != [])
             (skipMsg "agent rule(s) fanned out via workspace.harnesses" fanned))
      ) harnessNames;

      # -----------------------------------------------------------------
      # Rules, skills, and MCP config files.  Namespace entries come from
      # every harness; agent entries fan out to each selected harness's
      # targets.  Rules entries exist only for harnesses with
      # `supports.rules` — the rest are covered by ruleSkips above.
      # -----------------------------------------------------------------
      directoryEntries = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        lib.optionals h.supports.rules
          (lib.mapAttrsToList (k: v: lib.nameValuePair "${h.rulesTarget}${k}" v)
            cfg.${hName}.rules)
      ) harnessNames
      ++ lib.concatMap (hName:
        let h = harnesses.${hName}; in
        lib.optionals h.supports.rules
          (lib.mapAttrsToList (k: v: lib.nameValuePair "${h.rulesTarget}${k}" v)
            cfg.agent.rules)
      ) agentTargets;

      skillEntries = lib.concatMap (hName:
        let h = harnesses.${hName}; in
        lib.mapAttrsToList (k: v: lib.nameValuePair "${h.skillsTarget}${k}" v)
          cfg.${hName}.skills
      ) harnessNames
      ++ lib.concatMap (hName:
        let h = harnesses.${hName}; in
        lib.mapAttrsToList (k: v: lib.nameValuePair "${h.skillsTarget}${k}" v)
          cfg.agent.skills
      ) agentTargets;

      mcpEntries = lib.concatMap (hName:
        let
          h    = harnesses.${hName};
          text = renderMcpConfig hName (effectiveMcp hName) (effectiveRulePaths hName);
        in
        lib.optionals (text != null)
          [{
            name  = h.mcpTarget;
            value = {
              inherit text;
              source     = null;
              dontIgnore = false;
            };
          }]
      ) harnessNames;

      allFiles =
        cfg.file
        // builtins.listToAttrs directoryEntries
        // builtins.listToAttrs skillEntries
        // builtins.listToAttrs mcpEntries;

      # -----------------------------------------------------------------
      # Per-server MCP validation for the non-bob harnesses.  Namespace
      # servers validate against their own option path; agent servers
      # against the agent path annotated with their fan-out target.  Both
      # validate against the target harness's renderer constraints.
      # -----------------------------------------------------------------
      mcpServerValidations = lib.concatLists (lib.mapAttrsToList (hName: _:
        let
          own    = cfg.${hName}.mcpServers;
          fanned = if lib.elem hName agentTargets then cfg.agent.mcpServers else {};
        in
        lib.attrValues
          (lib.mapAttrs (sName: srv:
             validateMcpServer wsName "workspace.${hName}.mcpServers.\"${sName}\"" hName srv)
            own)
        ++ lib.attrValues
          (lib.mapAttrs (sName: srv:
             validateMcpServer wsName "workspace.agent.mcpServers.\"${sName}\" (→ ${hName})" hName srv)
            fanned)
      ) harnesses);
    in
    {
      files = allFiles;
      validation = {
        inherit duplicateCheck;
        agentHarnesses = agentHarnessesCheck;
        inherit ruleSkips;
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

        _checkAgentSources =
          checkSourceEntry "workspace.agent.rules"  cfg.agent.rules
          ++ checkSourceEntry "workspace.agent.skills" cfg.agent.skills;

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

        _checkAgentMcpCommands =
          checkMcpCommands "workspace.agent.mcpServers" cfg.agent.mcpServers;
      in
      {
        inherit _checkPackages _checkFileSources _checkHarnessSources
                _checkAgentSources _checkMcpCommands _checkAgentMcpCommands;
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

      isDirSource = entry:
        entry.source != null && lib.pathIsDirectory entry.source;

      # Recursively list the files (and symlinks) inside a directory source.
      listSourceFiles = root: rel:
        let
          dir     = if rel == "" then root else root + "/${rel}";
          entries = builtins.readDir dir;
        in
        lib.concatMap (n:
          let
            childRel = if rel == "" then n else "${rel}/${n}";
            t        = entries.${n};
          in
          if t == "directory" then listSourceFiles root childRel
          else [{
            path = childRel;
            kind = if t == "symlink" then "symlink" else "file";
            src  = root + "/${childRel}";
          }]
        ) (lib.attrNames entries);

      # Every file the script must write: target path, source, kind.
      # In native mode every entry is deployed as a symlink into the
      # store (see the symlink-provisioning capability); non-native
      # targets cannot assume the store, so entries are copied files.
      # Directory sources only ever occur in native mode (non-native
      # rejects `source` at evaluation time), so their members are
      # always symlinks.
      nativeDeploy = cfg.native;
      fileWrites = lib.concatMap (p:
        let
          e      = allFiles.${p};
          stored = toStorePath p e;
        in
        if isDirSource e
        then map (f: { target = "${p}/${f.path}"; src = f.src; kind = "symlink"; })
                 (listSourceFiles stored "")
        else [{
          target = p;
          src    = stored;
          kind   = if nativeDeploy then "symlink" else "file";
        }]
      ) (lib.attrNames allFiles);

      # Package binaries symlinked into .local/bin/.
      linkEntries = lib.concatMap (pkg:
        let
          binDir  = "${lib.getBin pkg}/bin";
          entries = builtins.readDir binDir;
          names   = lib.attrNames (lib.filterAttrs (_: t: t != "directory") entries);
        in
        if builtins.pathExists binDir
        then map (n: { link = ".local/bin/${n}"; target = "${binDir}/${n}"; }) names
        else []
      ) cfg.packages;

      # Direct interpolation (not `toString`) so path values keep their string
      # context: Nix then imports the path into the store as an input of the
      # provisioning script, making it visible inside build sandboxes.
      # `toString` on a path drops the context and leaves only a literal —
      # and therefore unresolvable — store path string in the script.
      tsv  = a: b: lib.escapeShellArg "${a}\t${b}";
      tsv3 = a: b: c: lib.escapeShellArg "${a}\t${b}\t${c}";

      writeEntriesText = lib.concatStringsSep "\n"
        (map (w: "  ${tsv3 w.target w.src w.kind}") fileWrites);

      linkEntriesText = lib.concatStringsSep "\n"
        (map (l: "  ${tsv l.link l.target}") linkEntries);

      cleanDefault  = if cfg.cleanup.enable then "1" else "0";
      # workspace.cleanup.record is a deprecated no-op: nothing is
      # recorded anymore (cleanup is scan-based), but the value is kept
      # so old workspace files still evaluate and run a deprecation
      # note when set to false.
      recordDefault = if cfg.cleanup.record then "1" else "0";
      nativeFlag    = if cfg.native then "1" else "0";
      harnessesText = lib.concatStringsSep " " (lib.unique cfg.harnesses);

      # One `warn` line per skipped-rules source, spliced into the script
      # right after `warn` is defined.  Forced via `checks` below.
      ruleSkipWarns = lib.concatStringsSep "\n"
        (map (w: "warn ${lib.escapeShellArg w}") assembled.validation.ruleSkips);

      nonNativeChecks = mkNonNativeChecks name cfg;

      # Force all validation (non-native rules, duplicate targets, skipped
      # rules, MCP entry shape) before building the derivation.
      checks = {
        nonNative = nonNativeChecks;
        harnesses = assembled.validation;
      };
    in
    builtins.deepSeq checks
    provisionPkgs.writeShellApplication {
      name          = "workspace-${name}";
      runtimeInputs = [ provisionPkgs.coreutils provisionPkgs.findutils
                         provisionPkgs.gnugrep ];

      text = ''
        set -euo pipefail

        usage() {
          cat <<'USAGE'
        Usage: workspace-${name} [OPTIONS] <directory>

        Sets up the "${name}" workspace in the given directory.  Native-mode
        assets are deployed as symlinks into the Nix store; assets alice
        deployed previously but this configuration no longer includes are
        removed (scan-based cleanup: only alice-owned store symlinks are
        ever touched).

        Options:
          --dry-run     Show planned writes, links, and removals without changing anything.
          --force       Replace non-alice artifacts that occupy desired paths.
          --no-clean    Keep orphans; still provision included assets.
          --clean       Enable cleanup even when the workspace disables it.
          --clean-only  Remove orphans only; do not write included assets.
          -h, --help    Show this help.

        Arguments:
          directory     Path to the target directory (must already exist)
        USAGE
        }

        CLEAN_DEFAULT=${cleanDefault}
        RECORD_DEFAULT=${recordDefault}
        NATIVE=${nativeFlag}
        HARNESSES=${lib.escapeShellArg harnessesText}
        WS_NAME=${lib.escapeShellArg name}

        DRY_RUN=0
        FORCE=0
        NO_CLEAN=0
        CLEAN_OVERRIDE=""
        CLEAN_ONLY=0
        TARGET_DIR=""

        while [ "$#" -gt 0 ]; do
          case "$1" in
            --dry-run)    DRY_RUN=1; shift ;;
            --force)      FORCE=1; shift ;;
            --no-clean)   NO_CLEAN=1; shift ;;
            --clean)      CLEAN_OVERRIDE=1; shift ;;
            --clean-only) CLEAN_ONLY=1; shift ;;
            -h|--help)    usage; exit 0 ;;
            --)
              shift
              while [ "$#" -gt 0 ]; do
                if [ -n "$TARGET_DIR" ]; then
                  echo "Error: exactly one directory argument is required." >&2
                  usage >&2
                  exit 1
                fi
                TARGET_DIR="$1"; shift
              done
              ;;
            -*)
              echo "Error: unknown option: $1" >&2
              usage >&2
              exit 1
              ;;
            *)
              if [ -n "$TARGET_DIR" ]; then
                echo "Error: exactly one directory argument is required." >&2
                usage >&2
                exit 1
              fi
              TARGET_DIR="$1"; shift
              ;;
          esac
        done

        if [ -z "$TARGET_DIR" ]; then
          echo "Error: exactly one argument (directory) is required." >&2
          usage >&2
          exit 1
        fi

        if [ ! -d "$TARGET_DIR" ]; then
          echo "Error: directory does not exist: $TARGET_DIR" >&2
          exit 1
        fi

        TARGET_DIR="$(cd "$TARGET_DIR" && pwd)"

        # Effective cleanup: module default, overridden by --clean / --no-clean.
        CLEAN_ACTIVE="$CLEAN_DEFAULT"
        if [ -n "$CLEAN_OVERRIDE" ]; then CLEAN_ACTIVE=1; fi
        if [ "$NO_CLEAN" = "1" ]; then CLEAN_ACTIVE=0; fi

        warn() { printf 'alice: %s\n' "$*" >&2; }

        # workspace.cleanup.record is a deprecated no-op: nothing is
        # recorded anymore (cleanup is scan-based).  record = false used
        # to disable cleanup entirely, so warn on that value.
        if [ "$RECORD_DEFAULT" = "0" ]; then
          warn "workspace.cleanup.record is deprecated and has no effect; use workspace.cleanup.enable to control cleanup"
        fi

        # Rules for harnesses without native rules support are skipped
        # (deprecated concatenation behavior); report each skipped source.
        ${ruleSkipWarns}

        is_valid_rel() {
          local p="$1"
          [ -n "$p" ] || return 1
          [ "$p" = "." ] && return 1
          case "$p" in
            /*) return 1 ;;
          esac
          case "/$p/" in
            */../*) return 1 ;;
          esac
          case "$p" in
            *$'\t'*|*$'\n'*) return 1 ;;
          esac
          return 0
        }

        # Store directory for alice-ownership checks: a symlink is
        # alice's deployed asset iff its target text points under the
        # Nix store root (dangling links still count — the store path
        # may already have been collected).
        STORE_DIR="/nix/store"
        if command -v nix-store >/dev/null 2>&1; then
          STORE_DIR="$(nix-store --print-store-dir 2>/dev/null || printf '%s' "$STORE_DIR")"
        fi

        is_alice_owned() {
          local p="$1" t
          [ -L "$p" ] || return 1
          t="$(readlink "$p")"
          case "$t" in
            "$STORE_DIR") return 0 ;;
            "$STORE_DIR"/*) return 0 ;;
          esac
          return 1
        }

        ensure_dir_chain() {
          local rel="$1"
          if [ -z "$rel" ] || [ "$rel" = "." ]; then return 0; fi
          if [ "$DRY_RUN" = "0" ]; then mkdir -p "$TARGET_DIR/$rel"; fi
        }

        WRITE_ENTRIES=(
        ${writeEntriesText}
        )

        LINK_ENTRIES=(
        ${linkEntriesText}
        )

        # Remove state relics from older alice versions: the workspace
        # lock, the dedicated ignore file, the per-target GC root, and
        # their staging leftovers.  Naturally idempotent — removal
        # happens exactly when the relic is present.  Everything else
        # under .alice/ (workspace.nix, extra-modules.nix,
        # host-binaries, ...) is user state and stays untouched.
        remove_relics() {
          local r f
          for r in ".alice/workspace.lock" ".alice/.gitignore" ".alice/gcroot"; do
            if [ -e "$TARGET_DIR/$r" ] || [ -L "$TARGET_DIR/$r" ]; then
              if [ "$DRY_RUN" = "1" ]; then
                echo "  would remove legacy relic: $r"
              else
                rm -rf "''${TARGET_DIR:?}/$r"
                echo "  removed legacy relic: $r"
              fi
            fi
          done
          for f in "$TARGET_DIR"/.alice/workspace.lock.* "$TARGET_DIR"/.alice/gitignore.*; do
            [ -e "$f" ] || [ -L "$f" ] || continue
            if [ "$DRY_RUN" = "1" ]; then
              echo "  would remove legacy relic: ''${f#"$TARGET_DIR"/}"
            else
              rm -f "$f"
              echo "  removed legacy relic: ''${f#"$TARGET_DIR"/}"
            fi
          done
        }

        # Register an indirect GC root for this script's own store output
        # in one global alice-owned profile directory, outside any
        # provisioned target:  the alice/gcroots directory under
        # XDG_STATE_HOME (default: ~/.local/state), keyed by the resolved
        # target path and workspace name.  Each
        # entry is a small directory holding the `gcroot` symlink (via
        # nix-store --add-root) plus a `target` sidecar naming the
        # provisioned directory, which makes stale entries self-describing
        # for pruning.  The output's closure contains every store
        # dependency alice deploys (package links in .local/bin, MCP
        # command paths, symlinked file content), so one root protects
        # the whole deploy.  Best-effort by design — a missing nix-store
        # or a failed registration never fails a run.  The ambient PATH
        # is reachable because writeShellApplication prefixes
        # runtimeInputs onto it rather than replacing it.
        PROFILE_BASE="''${XDG_STATE_HOME:-''${HOME:-}/.local/state}/alice/gcroots"
        register_gc_root() {
          local self out nix_store err key entry
          self="$(readlink -f "$0")"
          out="$(dirname "$(dirname "$self")")"
          case "$out" in
            "$STORE_DIR"/*) ;;
            *)
              echo "alice: note: not running from the Nix store; skipping GC root registration"
              return 0
              ;;
          esac
          if [ -z "''${XDG_STATE_HOME:-}" ] && [ -z "''${HOME:-}" ]; then
            echo "alice: note: no home or state directory; skipping GC root registration"
            return 0
          fi
          nix_store=""
          if command -v nix-store > /dev/null 2>&1; then
            nix_store="$(command -v nix-store)"
          elif [ -x /run/current-system/sw/bin/nix-store ]; then
            nix_store=/run/current-system/sw/bin/nix-store
          elif [ -x /nix/var/nix/profiles/default/bin/nix-store ]; then
            nix_store=/nix/var/nix/profiles/default/bin/nix-store
          else
            echo "alice: note: nix-store not found; skipping GC root registration"
            return 0
          fi
          # Deterministic key: hash of the resolved target path plus the
          # workspace name, with a readable suffix for `ls`-ability.
          key="$(printf '%s\0%s' "$TARGET_DIR" "$WS_NAME" \
                | sha256sum | cut -c1-16)-$(printf '%s' "$WS_NAME" | tr -c 'a-zA-Z0-9_.-' '-')"
          entry="$PROFILE_BASE/$key"
          if [ "$DRY_RUN" = "1" ]; then
            echo "  would register GC root profile entry: ''${entry#"$HOME"/}"
            return 0
          fi
          if err="$(mkdir -p "$entry" \
                    && printf '%s\n' "$TARGET_DIR" > "$entry/target" \
                    && "$nix_store" --add-root "$entry/gcroot" -r "$out" 2>&1)"; then
            echo "  registered GC root profile entry: ''${entry#"$HOME"/}"
          else
            warn "could not register GC root: $(printf '%s' "$err" | head -n1)"
            return 0
          fi
          # Profile maintenance: prune entries whose recorded target
          # directory no longer exists (deleted or moved), and entries
          # this same target recorded under a different workspace — a
          # target is owned by exactly one workspace at a time, so the
          # previous workspace's entry is superseded.  Both release
          # those deployments' dependencies for collection.
          local d t
          for d in "$PROFILE_BASE"/*/; do
            [ -d "$d" ] || continue
            t=""
            [ -f "$d/target" ] && t="$(<"$d/target")"
            if [ -n "$t" ] && [ ! -d "$t" ]; then
              rm -rf "$d"
              echo "  pruned stale GC root profile entry: ''${d#"$HOME"/}"
            elif [ "$t" = "$TARGET_DIR" ] && [ "$d" != "$entry/" ]; then
              rm -rf "$d"
              echo "  pruned superseded GC root profile entry: ''${d#"$HOME"/}"
            fi
          done
        }

        echo "Setting up workspace '${name}' in $TARGET_DIR ..."

        # Dry-run reports the effective agent-namespace harness list — the
        # module's workspace.harnesses value or the CLI --harness override —
        # alongside the planned writes.
        if [ "$DRY_RUN" = "1" ]; then
          echo "Agent-namespace harnesses: ''${HARNESSES:-(none)}"
        fi

        # Before any asset is written: anchor the store dependencies this
        # run deploys against garbage collection, and clear state relics
        # left behind by older alice versions.
        register_gc_root
        remove_relics

        # Desired asset set (target-relative paths) — the basis for both
        # provisioning and scan-based cleanup, in provisioning and
        # --clean-only modes alike.
        declare -A DESIRED=()
        for entry in "''${WRITE_ENTRIES[@]}"; do
          IFS=$'\t' read -r target src kind <<< "$entry"
          is_valid_rel "$target" && DESIRED["$target"]=1
        done
        for entry in "''${LINK_ENTRIES[@]}"; do
          IFS=$'\t' read -r link target <<< "$entry"
          is_valid_rel "$link" && DESIRED["$link"]=1
        done

        # Take over a desired path.  Alice's own store symlinks are
        # replaced unconditionally; any other artifact occupying the
        # path is foreign — preserved (and the asset skipped) unless
        # --force asks alice to take the path over.  A directory at a
        # desired path is always foreign: alice never deploys
        # directories as assets.
        take_over_path() {
          local rel="$1"
          local dest="$TARGET_DIR/$rel"
          if [ -e "$dest" ] || [ -L "$dest" ]; then
            if is_alice_owned "$dest"; then
              return 0
            fi
            if [ "$FORCE" = "1" ]; then
              if [ "$DRY_RUN" = "1" ]; then
                echo "  would replace non-alice artifact: $rel"
              else
                rm -rf "$dest"
                echo "  replaced non-alice artifact: $rel"
              fi
              return 0
            fi
            warn "preserved non-alice artifact at desired path: $rel (use --force to replace)"
            return 1
          fi
          return 0
        }

        if [ "$CLEAN_ONLY" = "0" ]; then
          for entry in "''${WRITE_ENTRIES[@]}"; do
            IFS=$'\t' read -r target src kind <<< "$entry"
            if ! is_valid_rel "$target"; then
              warn "skipping invalid path: $target"
              continue
            fi
            ensure_dir_chain "$(dirname "$target")"
            take_over_path "$target" || continue
            if [ "$DRY_RUN" = "1" ]; then
              echo "  would write $target"
            else
              if [ "$kind" = "symlink" ]; then
                ln -sfn "$src" "$TARGET_DIR/$target"
              else
                # install through a symlink destination would follow
                # the link into the read-only store; replace it first
                if [ -L "$TARGET_DIR/$target" ]; then
                  rm -f "$TARGET_DIR/$target"
                fi
                install -D --mode=0644 "$src" "$TARGET_DIR/$target"
              fi
              echo "  wrote $target"
            fi
          done

          for entry in "''${LINK_ENTRIES[@]}"; do
            IFS=$'\t' read -r link target <<< "$entry"
            if ! is_valid_rel "$link"; then
              warn "skipping invalid path: $link"
              continue
            fi
            ensure_dir_chain "$(dirname "$link")"
            take_over_path "$link" || continue
            if [ "$DRY_RUN" = "1" ]; then
              echo "  would link $link -> $target"
            else
              ln -sfn "$target" "$TARGET_DIR/$link"
              echo "  linked $link"
            fi
          done
        fi

        # Scan-based cleanup: the deployed set is discovered, not
        # recorded — every alice-owned symlink in the target is one of
        # alice's assets.  A few places are never treated as alice's
        # own even when they resolve into the store: the .git/ and
        # .alice/ subtrees, and top-level `result` / `result-*` Nix
        # build-output links.  Orphans are scanned assets absent from
        # the desired set; only alice-owned symlinks are ever removed,
        # so user files, directories, and foreign symlinks are safe by
        # construction, regardless of --force.
        scan_deployed() {
          local f rel
          while IFS= read -r -d ''' f; do
            rel="''${f#"$TARGET_DIR"/}"
            case "$rel" in
              .git|.git/*) continue ;;
              .alice|.alice/*) continue ;;
              result|result-*) continue ;;
            esac
            is_alice_owned "$f" || continue
            printf '%s\n' "$rel"
          done < <(find "$TARGET_DIR" -type l -print0)
        }

        cleanup_orphans() {
          local -a orphans=()
          local p d e relentry empty

          if [ "$NATIVE" = "0" ]; then
            echo "alice: note: non-native deployment: copied assets cannot be recognized as alice-owned; orphans are left in place — remove them manually"
            return 0
          fi

          while IFS= read -r p; do
            [ -z "$p" ] && continue
            [ -n "''${DESIRED[$p]+x}" ] && continue
            orphans+=("$p")
          done < <(scan_deployed)

          for p in "''${orphans[@]}"; do
            if [ "$DRY_RUN" = "1" ]; then
              echo "  would remove $p"
            else
              rm -f "$TARGET_DIR/$p"
              echo "  removed $p"
            fi
          done

          if [ "''${#orphans[@]}" -gt 0 ]; then
            if [ "$DRY_RUN" = "1" ]; then
              echo "  would remove ''${#orphans[@]} asset(s) from a previous deployment"
            else
              echo "  removed ''${#orphans[@]} asset(s) from a previous deployment"
            fi
          fi

          # Bottom-up pruning of directories emptied by the removals
          # above.  Emptiness is simulated against the removal set so
          # dry-run reports match the real run; rmdir still guards the
          # real run (it only ever removes empty directories).  The
          # target root and .alice/ are never pruned.  Reverse
          # lexicographic order puts every path before its ancestors.
          local -A gone=()
          local -a chain=()
          for p in "''${orphans[@]}"; do
            gone["$p"]=1
            d="$(dirname "$p")"
            while [ "$d" != "." ] && [ "$d" != "/" ]; do
              chain+=("$d")
              d="$(dirname "$d")"
            done
          done
          while IFS= read -r d; do
            [ -z "$d" ] && continue
            [ "$d" = ".alice" ] && continue
            [ -d "$TARGET_DIR/$d" ] || continue
            empty=1
            while IFS= read -r -d ''' e; do
              relentry="''${e#"$TARGET_DIR"/}"
              if [ -z "''${gone[$relentry]+x}" ]; then
                empty=0
                break
              fi
            done < <(find "$TARGET_DIR/$d" -mindepth 1 -maxdepth 1 -print0)
            if [ "$empty" = "1" ]; then
              if [ "$DRY_RUN" = "1" ]; then
                echo "  would prune directory $d"
              else
                if rmdir "$TARGET_DIR/$d" 2>/dev/null; then
                  echo "  pruned directory $d"
                fi
              fi
              gone["$d"]=1
            fi
          done < <(printf '%s\n' "''${chain[@]}" | LC_ALL=C sort -ru)
        }

        if [ "$CLEAN_ACTIVE" = "1" ]; then
          cleanup_orphans
        else
          echo "alice: cleanup disabled; keeping assets from a previous deployment"
        fi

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

      # Agent-namespace section.  Entries serialize exactly like harness
      # entries; mcpServers render once per target harness (keyed by
      # harness name) since each target consumes its native format.
      agentSection = {
        rules  = lib.mapAttrs (_: serializeEntry) cfg.agent.rules;
        skills = lib.mapAttrs (_: serializeEntry) cfg.agent.skills;
        mcpServers = lib.genAttrs (lib.unique cfg.harnesses) (hName:
          lib.mapAttrs (_: mcpRenderers.${harnesses.${hName}.renderer})
            cfg.agent.mcpServers);
      };

      assembled = assembleFiles name cfg;

      configNix = printPkgs.writeText "workspace-${name}-config.nix"
        (lib.generators.toPretty {} ({
          inherit name;
          file      = lib.mapAttrs (_: serializeEntry) cfg.file;
          packages  = map (p: builtins.toString (lib.getBin p)) cfg.packages;
          agent     = agentSection;
          harnesses = lib.unique cfg.harnesses;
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
      fileImports = if configBlock ? imports then configBlock.imports else [];
      wsImports = if configBlock ? workspaces && configBlock.workspaces ? ${name} && configBlock.workspaces.${name} ? imports then configBlock.workspaces.${name}.imports else [];
      evaluated = lib.evalModules {
        modules =
          [ workspaceOptions ]
          ++ extraModules
          ++ fileImports
          ++ wsImports
          ++ [
            { config =
                let
                  base = removeAttrs configBlock [ "imports" ];
                in if base ? workspaces && base.workspaces ? ${name} && base.workspaces.${name} ? imports
                   then base // { workspaces.${name} = removeAttrs base.workspaces.${name} [ "imports" ]; }
                   else base; }
            # Inject pkgs and aliceLib (credentialed MCP wrapper, etc.) into modules.
            { _module.args = {
                inherit pkgs;
                aliceLib = {
                  mkCredentialedMcpServer =
                    (import ../lib/mkCredentialedMcpServer.nix) pkgs;
                };
              }; }
          ]
          ++ lib.optional (nativeOverride != null) {
            config.workspace.native = lib.mkForce nativeOverride;
          }
          ++ lib.optional (harnessesOverride != null) {
            config.workspace.harnesses = lib.mkForce harnessesOverride;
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
