{
  description = "Declarative workspace provisioning for Bob — Alice Nix Module";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
  };

  outputs = { self, nixpkgs }:
    let
      # Systems this flake exposes per-system outputs for.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];

      # Iterate over all supported systems and merge the per-system attrsets.
      forEachSystem = f:
        nixpkgs.lib.foldl'
          (acc: system: nixpkgs.lib.recursiveUpdate acc { ${system} = f system; })
          {}
          systems;

    in
    {
      # -----------------------------------------------------------------------
      # lib.mkWorkspaceConfig
      #
      # Build a system-independent workspace configuration object from a module
      # file.  Returns a wsCfg with .config, .override, and .provision pkgs.
      #
      # Usage (in a downstream flake):
      #
      #   workspaceConfigurations."my-workspace" =
      #     inputs.alice-module.lib.mkWorkspaceConfig
      #       "my-workspace" ./workspace.nix {};
      #
      #   # To get a runnable derivation for a specific system:
      #   packages.${system}.my-workspace =
      #     inputs.alice-module.workspaceConfigurations."my-workspace".provision pkgs;
      # -----------------------------------------------------------------------
      lib.mkWorkspaceConfig = name: moduleFile:
        let
          engine = import ./modules/workspaces.nix {
            pkgs = import nixpkgs { system = builtins.currentSystem; };
            flakeRoot = self;
          };
        in
        engine.mkWorkspaceConfig name moduleFile;

      # -----------------------------------------------------------------------
      # lib.mkWorkspaceConfigIn
      #
      # Like lib.mkWorkspaceConfig but lets the caller supply pkgs and a custom
      # flakeRoot so that utils.root resolves relative to their own repository.
      # -----------------------------------------------------------------------
      lib.mkWorkspaceConfigIn = pkgs: flakeRoot: name: moduleFile:
        (import ./modules/workspaces.nix { inherit pkgs flakeRoot; }).mkWorkspaceConfig name moduleFile;

      # -----------------------------------------------------------------------
      # lib.mkWorkspace  (legacy / convenience)
      #
      # Build a workspace derivation from a module file.  Returns a
      # writeShellApplication with .override attached.
      #
      # Usage (in a downstream flake):
      #
      #   let
      #     mkWs = alice.lib.mkWorkspace pkgs;
      #   in {
      #     packages.my-workspace = mkWs "my-workspace" ./workspace.nix;
      #   }
      # -----------------------------------------------------------------------
      lib.mkWorkspace = pkgs:
        let
          engine = import ./modules/workspaces.nix {
            inherit pkgs;
            flakeRoot = self;
          };
        in
        engine.mkWorkspace;

      # -----------------------------------------------------------------------
      # lib.mkWorkspaceIn  (legacy / convenience)
      #
      # Like lib.mkWorkspace but lets the caller supply a custom flakeRoot.
      # -----------------------------------------------------------------------
      lib.mkWorkspaceIn = pkgs: flakeRoot:
        (import ./modules/workspaces.nix { inherit pkgs flakeRoot; }).mkWorkspace;

      # -----------------------------------------------------------------------
      # lib.fetchFromGithubEnterprise
      #
      # Fetch private source from a GitHub Enterprise host (github.ibm.com
      # and friends) as a hash-pinned unpacked-source derivation,
      # authenticating through the invoking user's gh CLI: the fetch
      # verifies the domain's host is gh-authenticated, assembles a
      # temporary .netrc from `gh api user` / `gh auth token`, downloads
      # the API tarball with curl --netrc-file, strips the GitHub archive
      # root, and removes the netrc when done.  Impure on the first,
      # credential-holding machine; hash-pinned for everyone after that.
      #
      # Usage (in a downstream flake or workspace.nix):
      #
      #   source = inputs.alice-module.lib.fetchFromGithubEnterprise {
      #     domain = "https://github.ibm.com";
      #     owner = "my-owner";
      #     repo = "my-repo";
      #     rev = "<commit sha>";
      #     hash = "sha256-…";
      #   };
      #
      # See lib/fetchFromGithubEnterprise.nix for the full contract
      # (impurity, sandbox requirements, and hermetic overrides).
      # -----------------------------------------------------------------------
      # -----------------------------------------------------------------------
      # lib.mkCredentialedMcpServer
      #
      # Wrap a stdio MCP server so credentials resolved by a helper (e.g.
      # `op read`) are exported at server start, keeping secrets out of
      # rendered config files.
      #
      # Curried over pkgs — consistent with lib.mkWorkspace:
      #
      #   fn = alice.lib.mkCredentialedMcpServer pkgs;
      #   fn { mcpServer = { command = "…"; args = []; env = {}; };
      #        credentialHelper = { helperCommand = "op read";
      #                             credentials = [{ name = "X"; identifier = "op://…"; }]; }
      #        # helperPackage ? pkgs._1password-cli
      #        # wrapperName  ? "credentialed-mcp-server"
      #      } → < mcpServerType-shaped attrset >
      #
      # The stdio `command` is baked into the launcher; declared `args`/`env`
      # pass through to the rendered config.  See spec credentialed-mcp-server.
      # -----------------------------------------------------------------------
      lib.mkCredentialedMcpServer = import ./lib/mkCredentialedMcpServer.nix;

      lib.fetchFromGithubEnterprise = import ./lib/fetchFromGithubEnterprise.nix {
        inherit nixpkgs;
      };

      # -----------------------------------------------------------------------
      # workspaceModules
      #
      # System-independent module file paths consumers can import into their
      # own evalModules call or pass via extraModules.
      # -----------------------------------------------------------------------
      workspaceModules = {
        workspaces = ./modules/workspaces.nix;
        git-tools  = ./examples/modules/git-tools.nix;
      };

      # -----------------------------------------------------------------------
      # workspaceConfigurations
      #
      # System-independent workspace configuration objects.  Each value has
      # .config, .override, and .provision pkgs.
      #
      # To provision for the current system:
      #   nix run .#workspaceConfigurations.sample-workspace.provision
      # -----------------------------------------------------------------------
      workspaceConfigurations =
        let
          pkgs   = import nixpkgs {
            system = builtins.currentSystem;
            config.allowUnfree = true;
          };
          engine = import ./modules/workspaces.nix { inherit pkgs; flakeRoot = self; };
        in
        {
          # ------------------------------------------------------------------
          # sample-workspace — demonstrates every supported option, including
          # the git-tools NixOS-style extra module.
          # ------------------------------------------------------------------
          sample-workspace =
            engine.mkWorkspaceConfig "sample-workspace"
              ./examples/sample-workspace/default.nix
              {};

          # ------------------------------------------------------------------
          # extended-workspace — demonstrates the .override pattern.
          # ------------------------------------------------------------------
          extended-workspace =
            engine.mkWorkspaceConfig "extended-workspace"
              ./examples/workspace.nix
              {};
        };

      # -----------------------------------------------------------------------
      # Per-system outputs
      # -----------------------------------------------------------------------
      packages = forEachSystem (system:
        let
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };

          engine    = import ./modules/workspaces.nix { inherit pkgs; flakeRoot = self; };
          mkWs      = engine.mkWorkspace;
          mkWsCfg   = engine.mkWorkspaceConfig;

          # sample-workspace uses the git-tools extra module (declared in the closure).
          sampleWsCfg = mkWsCfg "sample-workspace"
            ./examples/sample-workspace/default.nix
            {};
        in
        {
          # ------------------------------------------------------------------
          # alice — the imperative workspace provisioning CLI.
          # Run with:  nix run .#alice -- switch --workspace ./workspace.nix --target .
          # ------------------------------------------------------------------
          alice = pkgs.callPackage ./packages/alice {
            inherit pkgs;
            workspacesDir = ./modules;
          };

          # ------------------------------------------------------------------
          # bob — the @ibm/bob harness CLI (Bob Shell).  Used by flake
          # checks to verify alice-deployed .bob/ assets are registered,
          # and usable directly:  nix run .#bob -- --version
          # ------------------------------------------------------------------
          bob = pkgs.callPackage ./packages/bob { };

          # ------------------------------------------------------------------
          # claude — the Claude Code harness CLI (Anthropic), 2.1.318
          # (unfree).  Used by flake checks to verify alice-deployed
          # .claude/ assets are registered, and usable directly:
          #   nix run .#claude -- --version
          # Defined in the x86_64-linux gate below, next to opencode.
          # ------------------------------------------------------------------

          # ------------------------------------------------------------------
          # opencode — the opencode-ai harness CLI, v1 npm line (1.19.5).
          # Used by flake checks to verify alice-deployed .opencode/ assets
          # are registered, and usable directly:
          #   nix run .#opencode -- --version
          # ------------------------------------------------------------------

          # ------------------------------------------------------------------
          # clinotes — hermetic build of the clinotes MCP server (project
          # memory for coding agents).  Registered for OpenCode sessions in
          # this repository by .alice/workspace.nix; the definition is
          # shared with the workspace in pkgs/clinotes.nix.
          # ------------------------------------------------------------------
          clinotes = import ./pkgs/clinotes.nix { inherit pkgs; };

          # ------------------------------------------------------------------
          # Example workspace: sample-workspace
          # ------------------------------------------------------------------
          workspace-sample-workspace =
            sampleWsCfg.provision pkgs;

          # ------------------------------------------------------------------
          # Example workspace: sample-workspace — print config
          # ------------------------------------------------------------------
          workspace-sample-workspace-print =
            sampleWsCfg.print pkgs;

          # ------------------------------------------------------------------
          # Example workspace: extended-workspace
          # ------------------------------------------------------------------
          workspace-extended-workspace =
            mkWs "extended-workspace" ./examples/workspace.nix;

          workspace-extended-workspace-print =
            (mkWsCfg "extended-workspace" ./examples/workspace.nix {}).print pkgs;

          # Default package: the sample workspace
          default =
            sampleWsCfg.provision pkgs;
        }
        # opencode and claude ship as Bun-compiled x86_64-linux ELF
        # binaries; expose them only on the system they can run.
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          claude = pkgs.callPackage ./packages/claude { };
          opencode = pkgs.callPackage ./packages/opencode { };
        }
      );

      # -----------------------------------------------------------------------
      # Dev shells — enter with `nix develop` or direnv (`use flake`, see
      # .envrc).  Minimal by design: the repository's own tooling only.
      # -----------------------------------------------------------------------
      devShells = forEachSystem (system:
        let
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
        in
        {
          default = pkgs.mkShell {
            name = "alice-module-dev";
            packages = [
              # The alice CLI — provision this repo's workspace with
              # `alice switch` (reads .alice/workspace.nix).
              self.packages.${system}.alice
              # The clinotes MCP server + CLI registered for OpenCode
              # sessions by .alice/workspace.nix (see pkgs/clinotes.nix).
              self.packages.${system}.clinotes
            ];
          };
        });

      checks = forEachSystem (system:
        let
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };

          # Convenience: build a workspace engine with an optional nativeOverride.
          # Now returns an attrset { mkWorkspaceConfig; mkWorkspace; } — use .mkWorkspace.
          mkEngine = args: (import ./modules/workspaces.nix ({ inherit pkgs; flakeRoot = self; } // args)).mkWorkspace;

          # Inline workspace files used by the non-native checks.
          # Each is a store path produced by pkgs.writeText — safe to pass as a
          # moduleFile argument to the engine because the engine only needs to
          # `import` the file, which is allowed from the Nix store.
          wsNativeFalsePackages = pkgs.writeText "ws-native-false-packages.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native   = false;
                workspace.packages = [ pkgs.ripgrep ];
              };
            }
          '';

          wsNativeFalseSourceFile = pkgs.writeText "ws-native-false-source-file.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.file."data.txt" = { source = builtins.toFile "data" "hello"; };
              };
            }
          '';

          wsNativeFalseStoreMcp = pkgs.writeText "ws-native-false-store-mcp.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.bob.mcpServers."my-server" = {
                  command = "${pkgs.nodejs}/bin/node";
                  args    = [ "server.js" ];
                };
              };
            }
          '';

          wsNativeFalseOpenCodeStoreMcp = pkgs.writeText "ws-native-false-opencode-store-mcp.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.opencode.mcpServers."my-server" = {
                  command = "${pkgs.nodejs}/bin/node";
                  args    = [ "server.js" ];
                };
              };
            }
          '';

          wsNativeFalseUndeclaredBinary = pkgs.writeText "ws-native-false-undeclared-binary.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.bob.mcpServers."my-server" = {
                  command = "npx";
                  args    = [ "-y" "some-pkg" ];
                };
              };
            }
          '';

          wsNativeFalseTextOnly = pkgs.writeText "ws-native-false-text-only.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.file."hello.txt" = "Hello from non-native mode.\n";
                workspace.bob.rules."rules.md" = "# Rules\n\n- Be good.\n";
                workspace.opencode.rules."oc-rules.md" = "# OpenCode rules\n";
              };
            }
          '';

          wsNativeFalseHttpMcp = pkgs.writeText "ws-native-false-http-mcp.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.bob.mcpServers."remote" = {
                  type = "streamable-http";
                  url  = "https://mcp.example.com/";
                };
              };
            }
          '';

          wsNativeFalseDeclaredBinary = pkgs.writeText "ws-native-false-declared-binary.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native          = false;
                workspace.assertHostBinaries = [ "npx" ];
                workspace.bob.mcpServers."my-server" = {
                  command = "npx";
                  args    = [ "-y" "some-pkg" ];
                };
              };
            }
          '';

          wsNativeOverrideFalse = pkgs.writeText "ws-native-override-false.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native   = true;   # module says native; CLI will override
                workspace.packages = [ pkgs.ripgrep ];
              };
            }
          '';

          # Inline workspace for the bare-path-entries check.  The fixture
          # "repo" is a real directory in the flake source, referenced via
          # utils.repo with bare-path entries alongside the explicit
          # { source = …; } forms to prove both deploy identically.
          wsBarePathEntries = pkgs.writeText "ws-bare-path-entries.nix" ''
            { pkgs, utils, workspaces }:
            let skill-repo = ${./checks/fixtures/skill-repo}; in
            { workspaces."test-ws" = {
                workspace.file."data.txt" = utils.repo skill-repo "skills/my-skill/SKILL.md";
                workspace.file."wrapped.txt" = { source = utils.repo skill-repo "skills/my-skill/SKILL.md"; };
                workspace.bob.skills."my-generic-skill" = utils.repo skill-repo "skills/my-skill";
                workspace.bob.skills."explicit-skill" = { source = utils.repo skill-repo "skills/my-skill"; };
                workspace.bob.skills."text-skill/SKILL.md" = "inline text skill\n";
              }; }
          '';

          # Inline workspace for the agent-print-sections check: agent
          # assets plus a harness-namespace entry, so the print output's
          # agent and harnesses sections carry non-trivial content.
          wsPrintAgent = pkgs.writeText "ws-print-agent.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.harnesses = [ "bob" ];
                workspace.agent.rules."agent-rule.md" = "agent rule\n";
                workspace.agent.skills."agent-skill/SKILL.md" = "agent skill\n";
                workspace.agent.mcpServers."agent-server" = {
                  command = "npx";
                  args    = [ "-y" "agent-server" ];
                };
                workspace.bob.rules."bob-rule.md" = "bob rule\n";
              }; }
          '';

          # Fixture workspace for the bob-registration check.  Skills,
          # rules, and stdio MCP servers are declared once through the
          # workspace.bob.* namespace and once through workspace.agent.*
          # fanned out via workspace.harnesses, so the check can ask the
          # real Bob CLI about both deployment paths at once.
          wsBobRegistration = pkgs.writeText "ws-bob-registration.nix" ''
            { pkgs, utils, workspaces }:
            let skill-repo = ${./checks/fixtures/skill-repo}; in
            { workspaces."bob-reg" = {
                workspace.bob.skills."my-skill" = utils.repo skill-repo "skills/my-skill";
                workspace.bob.rules."namespaced-rule.md" = "namespaced rule text\n";
                workspace.bob.mcpServers.namespaced-server = {
                  command = "npx";
                  args    = [ "-y" "namespaced-server" ];
                };
                workspace.harnesses = [ "bob" ];
                workspace.agent.skills."agent-skill" = utils.repo skill-repo "skills/my-skill";
                workspace.agent.rules."agent-rule.md" = "agent rule text\n";
                workspace.agent.mcpServers.agent-server = {
                  command = "node";
                  args    = [ "agent-server.js" ];
                };
              }; }
          '';

          # Fixture workspace for the opencode-registration check.  Skills,
          # rules, and stdio MCP servers are declared once through the
          # workspace.opencode.* namespace and once through
          # workspace.agent.* fanned out via workspace.harnesses, so the
          # check can ask the real OpenCode CLI about both deployment
          # paths at once.  The stdio commands exit before the MCP
          # handshake (deterministic offline); the remote host does not
          # resolve.
          wsOpenCodeRegistration = pkgs.writeText "ws-opencode-registration.nix" ''
            { pkgs, utils, workspaces }:
            let skill-repo = ${./checks/fixtures/skill-repo}; in
            { workspaces."oc-reg" = {
                workspace.opencode.skills."my-skill" = utils.repo skill-repo "skills/my-skill";
                workspace.opencode.rules."namespaced-rule.md" = "namespaced rule text\n";
                workspace.opencode.mcpServers.namespaced-server = {
                  command = "/bin/sh";
                  args    = [ "-c" "exit 1" ];
                  env     = { OC_NAMESPACED = "yes"; };
                };
                workspace.opencode.mcpServers.remote-server = {
                  url     = "https://example.invalid/mcp";
                  headers = { Authorization = "Bearer oc-secret"; };
                };
                workspace.harnesses = [ "opencode" ];
                workspace.agent.skills."agent-skill/SKILL.md" =
                  "---\nname: agent-skill\ndescription: Agent-fanned skill declared through workspace.agent.skills.\n---\n\nAgent-fanned skill body.\n";
                workspace.agent.skills."agent-skill/references/nested.md" = "agent-skill nested reference\n";
                workspace.agent.rules."agent-rule.md" = "agent rule text\n";
                workspace.agent.mcpServers.agent-server = {
                  command = "/bin/sh";
                  args    = [ "-c" "exit 1" ];
                  env     = { OC_AGENT = "yes"; };
                };
              }; }
          '';

          # Fixture workspace for the claude-registration check.  Skills,
          # rules, and MCP servers are declared once through the
          # workspace.claude.* namespace and once through
          # workspace.agent.* fanned out via workspace.harnesses, so the
          # check can ask the real Claude Code CLI about both deployment
          # paths at once.  The stdio commands exit before the MCP
          # handshake (deterministic offline); the remote host does not
          # resolve.  Every server merges into the single root .mcp.json;
          # the agent-fanned skill is frontmatter-less (Claude Code's
          # name default is the directory name).
          wsClaudeRegistration = pkgs.writeText "ws-claude-registration.nix" ''
            { pkgs, utils, workspaces }:
            let skill-repo = ${./checks/fixtures/skill-repo}; in
            { workspaces."cl-reg" = {
                workspace.claude.skills."my-skill" = utils.repo skill-repo "skills/my-skill";
                workspace.claude.rules."namespaced-rule.md" = "namespaced rule text\n";
                workspace.claude.mcpServers.namespaced-server = {
                  command = "/bin/sh";
                  args    = [ "-c" "exit 1" ];
                  env     = { CL_NAMESPACED = "yes"; };
                };
                workspace.claude.mcpServers.remote-server = {
                  url     = "https://example.invalid/mcp";
                  headers = { Authorization = "Bearer claude-secret"; };
                };
                workspace.harnesses = [ "claude" ];
                workspace.agent.skills."agent-skill/SKILL.md" = "Agent-fanned skill body.\n";
                workspace.agent.skills."agent-skill/references/nested.md" = "agent-skill nested reference\n";
                workspace.agent.rules."agent-rule.md" = "agent rule text\n";
                workspace.agent.mcpServers.agent-server = {
                  command = "/bin/sh";
                  args    = [ "-c" "exit 1" ];
                  env     = { CL_AGENT = "yes"; };
                };
              }; }
          '';

          # Inline workspace exercising every new harness namespace.  The
          # piagent skill uses a writeTextDir store path so the directory-copy
          # provisioning path is exercised alongside plain text entries.
          wsMultiHarness = pkgs.writeText "ws-multi-harness.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.claude.rules."coding.md" = "# Claude rules\n";
                workspace.claude.skills."demo-skill/SKILL.md" = "claude skill body\n";
                workspace.claude.mcpServers."fs" = {
                  command = "npx";
                  args    = [ "-y" "server-fs" ];
                };
                workspace.claude.mcpServers."docs" = {
                  url     = "https://docs.example.com/mcp";
                  headers = { Authorization = "Bearer tok"; };
                };
                workspace.opencode.rules."team.md" = "# OpenCode rules\n";
                workspace.opencode.skills."opencode-skill/SKILL.md" = "opencode skill body\n";
                workspace.opencode.mcpServers."fs" = {
                  command = "npx";
                  args    = [ "-y" "server-fs" ];
                  env     = { LOG = "info"; };
                };
                workspace.codex.rules."b.md" = "codex B";
                workspace.codex.rules."a.md" = "codex A";
                workspace.codex.skills."codex-skill/SKILL.md" = "codex skill body\n";
                workspace.codex.mcpServers."fs" = {
                  command = "npx";
                  args    = [ "-y" "server-fs" ];
                };
                workspace.piagent.rules."p.md" = "piagent P";
                workspace.piagent.skills."pi-skill".source = ${pkgs.writeTextDir "SKILL.md" "piagent skill body\n"};
                workspace.piagent.mcpServers."fs" = {
                  command = "npx";
                  args    = [ "-y" "server-fs" ];
                };
                workspace.piagent.mcpServers."remote" = {
                  url = "https://mcp.example.com/";
                };
                workspace.hermes.rules."main.md" = "hermes rules";
                workspace.hermes.skills."hermes-skill/SKILL.md" = "hermes skill body\n";
                workspace.hermes.mcpServers."fs" = {
                  command = "npx";
                  args    = [ "-y" "server-fs" ];
                };
              };
            }
          '';

          wsCodexHttpMcp = pkgs.writeText "ws-codex-http-mcp.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.codex.mcpServers."remote" = {
                  url = "https://mcp.example.com/";
                };
              };
            }
          '';

          wsHarnessAlwaysAllow = pkgs.writeText "ws-harness-always-allow.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.opencode.mcpServers."x" = {
                  command     = "npx";
                  alwaysAllow = [ "search" ];
                };
              };
            }
          '';

          # A workspace.file entry colliding with a harness rules target
          # must fail evaluation (both claim .bob/rules/x.md).
          wsDuplicateTarget = pkgs.writeText "ws-duplicate-target.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.file.".bob/rules/x.md" = "# hand-written\n";
                workspace.bob.rules."x.md" = "# rule\n";
              };
            }
          '';

          # Agent-namespace fan-out across a supported and an unsupported
          # rules harness: bob receives the fanned rules and skills, codex
          # receives the skills but skips the rules with a warning (and
          # AGENTS.md is not written).
          wsAgentFanoutSkip = pkgs.writeText "ws-agent-fanout-skip.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.harnesses = [ "bob" "codex" ];
                workspace.agent.rules."r.md" = "agent rule text\n";
                workspace.agent.skills."s/SKILL.md" = "agent skill body\n";
              };
            }
          '';

          # The legacy AGENTS.md-collision shape: a hand-written
          # workspace.file entry plus codex rules that used to concatenate
          # into the same target.  The file now deploys untouched and the
          # rules are skipped with a warning.
          wsAgentsMdFile = pkgs.writeText "ws-agents-md-file.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.file."AGENTS.md" = "# hand-written\n";
                workspace.codex.rules."a.md" = "A";
                workspace.codex.skills."s/SKILL.md" = "codex skill body\n";
              };
            }
          '';

          wsNativeFalseHarnessSource = pkgs.writeText "ws-native-false-harness-source.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.claude.skills."my-skill".source = builtins.toFile "SKILL.md" "skill";
              };
            }
          '';

          wsNativeFalseOpenCodeRuleSource = pkgs.writeText "ws-native-false-opencode-rule-source.nix" ''
            { pkgs, utils, workspaces }:
            { workspaces."test-ws" = {
                workspace.native = false;
                workspace.opencode.rules."my-rule.md".source = builtins.toFile "my-rule.md" "rule";
              };
            }
          '';

          # ------------------------------------------------------------------
          # Cleanup test workspaces.  Each is provisioned under its own name so
          # one target can be switched from one configuration to another.
          # ------------------------------------------------------------------
          mkCleanupWs = fileName: name: body:
            mkEngine {} name (pkgs.writeText fileName ''
              { pkgs, ... }:
              { workspaces."${name}" = {
                ${body}
              }; }
            '');

          cleanupFull = mkCleanupWs "cleanup-full.nix" "cleanup-full" ''
            workspace.file."keep.txt" = "keep\n";
            workspace.file."drop.txt" = "drop\n";
            workspace.bob.rules."keep.md" = "keep rule\n";
            workspace.bob.rules."drop.md" = "drop rule\n";
            workspace.bob.skills."old-skill/SKILL.md" = "old skill\n";
            workspace.bob.mcpServers."s1" = { command = "npx"; };
            workspace.opencode.rules."keep-oc.md" = "keep opencode rule\n";
            workspace.opencode.rules."drop-oc.md" = "drop opencode rule\n";
            workspace.packages = [ pkgs.ripgrep ];
            workspace.harnesses = [ "bob" ];
            workspace.agent.rules."agent-rule.md" = "agent rule\n";
            workspace.agent.skills."agent-skill/SKILL.md" = "agent skill\n";
          '';

          cleanupReduced = mkCleanupWs "cleanup-reduced.nix" "cleanup-reduced" ''
            workspace.file."keep.txt" = "keep\n";
            workspace.bob.rules."keep.md" = "keep rule\n";
            workspace.opencode.rules."keep-oc.md" = "keep opencode rule\n";
          '';

          cleanupDisabled = mkCleanupWs "cleanup-disabled.nix" "cleanup-disabled" ''
            workspace.cleanup.enable = false;
            workspace.file."keep.txt" = "keep\n";
          '';

          cleanupNoRecord = mkCleanupWs "cleanup-norecord.nix" "cleanup-norecord" ''
            workspace.cleanup.record = false;
            workspace.file."keep.txt" = "keep\n";
          '';

          cleanupEmptyB = mkCleanupWs "cleanup-empty-b.nix" "cleanup-empty-b" "";

          # Non-native pair for the cleanup-exemption check: copied
          # assets cannot be recognized as alice-owned, so switching
          # from A to B must leave copy.txt in place with a warning.
          cleanupNonNativeA = mkCleanupWs "cleanup-nonnative-a.nix" "cleanup-nonnative-a" ''
            workspace.native = false;
            workspace.file."copy.txt" = "copied\n";
          '';

          cleanupNonNativeB = mkCleanupWs "cleanup-nonnative-b.nix" "cleanup-nonnative-b" ''
            workspace.native = false;
          '';

          # Migration shape for the deprecated rules concatenation: A
          # provisions an alice-recorded AGENTS.md as a plain file entry
          # (indistinguishable in the lock from a legacy concatenated
          # deployment); B drops the declaration and must reconcile the
          # file away as an orphan.
          concatOrphanA = mkCleanupWs "concat-orphan-a.nix" "concat-orphan-a" ''
            workspace.file."AGENTS.md" = "# legacy concatenation output\n";
            workspace.codex.skills."s/SKILL.md" = "codex skill body\n";
          '';

          concatOrphanB = mkCleanupWs "concat-orphan-b.nix" "concat-orphan-b" ''
            workspace.codex.skills."s/SKILL.md" = "codex skill body\n";
          '';

          # Mocked nix for the `alice clean` CLI check: answers the system and
          # native evaluations and returns a prepared provisioning script path.
          cleanupMockNix = pkgs.writeShellScriptBin "nix" ''
            case "$1" in
              eval)
                case "$*" in
                  *currentSystem*) printf '%s\n' "${system}" ;;
                  *attrNames*)     printf '%s\n' "cli-ws" ;;
                  *native*)        printf '%s\n' "1" ;;
                  *)               printf '%s\n' "1" ;;
                esac
                ;;
              build) printf '%s\n' "$FAKE_RESULT" ;;
              *) echo "unexpected nix invocation: $*" >&2; exit 1 ;;
            esac
          '';

          aliceWithMockNix = pkgs.callPackage ./packages/alice {
            pkgs = pkgs // { nix = cleanupMockNix; };
            workspacesDir = ./modules;
          };

          cleanupCheckInputs = [
            cleanupFull cleanupReduced cleanupDisabled cleanupNoRecord
            cleanupEmptyB concatOrphanA concatOrphanB
            cleanupNonNativeA cleanupNonNativeB
            pkgs.gnugrep pkgs.gawk pkgs.coreutils
          ];

          # Mocked nix-store for the GC-root checks: implements the
          # `--add-root <path> -r <out>` shape the engine invokes by
          # creating or re-pointing the symlink like the real one, and
          # records its argv to $NIX_STORE_MOCK_LOG so checks can assert
          # the exact registration arguments.  Only registration calls
          # are logged; the engine's --print-store-dir probe is answered
          # silently so call counts stay meaningful.
          mockNixStore = pkgs.writeShellScriptBin "nix-store" ''
            set -euo pipefail
            if [ "''${1:-}" = "--print-store-dir" ]; then
              printf '/nix/store\n'
              exit 0
            fi
            echo "$@" >> "''${NIX_STORE_MOCK_LOG:?NIX_STORE_MOCK_LOG not set}"
            add_root=""
            realise=""
            while [ "$#" -gt 0 ]; do
              case "$1" in
                --add-root) add_root="$2"; shift 2 ;;
                -r|--realise) realise="$2"; shift 2 ;;
                *) echo "mock nix-store: unexpected argument: $1" >&2; exit 2 ;;
              esac
            done
            if [ -z "$add_root" ] || [ -z "$realise" ]; then
              echo "mock nix-store: missing --add-root or -r argument" >&2
              exit 2
            fi
            mkdir -p "$(dirname "$add_root")"
            ln -sfn "$realise" "$add_root"
            printf '%s\n' "$add_root"
          '';

          # Checks that exercise the GC-root success path need the mock
          # discoverable through the ambient PATH that the provisioning
          # scripts' wrappers preserve.
          gcrootCheckInputs = cleanupCheckInputs ++ [ mockNixStore ];

          # ----------------------------------------------------------------
          # GitHub Enterprise fetcher fixtures
          #
          # The fetcher is checked end-to-end without any network or
          # credentials: the "enterprise host" is a file:// tree shaped
          # like the GHES tarball API path, serving a deterministic
          # fixture tarball, and gh is a mock (mkMockGh) answering the
          # three invocations the fetch script makes.
          # ----------------------------------------------------------------
          gheFixtureRev = "0123456789abcdef0123456789abcdef01234567";
          gheFixtureRoot = "my-owner-my-repo-${gheFixtureRev}";

          gheFixtureTarball = pkgs.runCommand "ghe-fixture-tarball" {
            nativeBuildInputs = [ pkgs.gnutar pkgs.gzip ];
          } ''
            root="${gheFixtureRoot}"
            mkdir -p "$root/skills/demo"
            printf '%s\n' 'GHE fixture readme' > "$root/README.md"
            printf '%s\n' 'GHE fixture skill body' > "$root/skills/demo/SKILL.md"
            # Deterministic archive — sorted entries, fixed mtimes and
            # owner, no gzip timestamp — because the fetcher's pinned
            # output hash is computed over what this unpacks to.
            tar --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner \
                -C . -cf - "$root" | gzip -n > "$out"
          '';

          gheFixtureTree = pkgs.runCommand "ghe-fixture-api-tree" {} ''
            mkdir -p "$out/api/v3/repos/my-owner/my-repo/tarball"
            cp ${gheFixtureTarball} "$out/api/v3/repos/my-owner/my-repo/tarball/${gheFixtureRev}"
          '';

          # Mock gh: answers exactly the invocations the fetch script
          # makes, keyed to `host` (the mock cannot discover the host
          # from `auth status`, so it is baked in — for the e2e check
          # that host is a file:// store path).  GH_MOCK_UNAUTH
          # switches `auth status` to reporting a host that is not ours
          # (the bail path); GH_MOCK_LOG records argv for the lifecycle
          # check's assertions.  On `api user`, GH_MOCK_EXPECT_TOKEN
          # asserts the caller supplied that token through
          # GH_ENTERPRISE_TOKEN (proving the script exported the token
          # it read from the file — the token itself is never logged),
          # and GH_MOCK_API_USER_FAIL makes the identification fail
          # (the invalid/expired-token bail).
          mkMockGh = host: pkgs.writeShellScriptBin "gh" ''
            if [ -n "''${GH_MOCK_LOG:-}" ]; then
              printf '%s\n' "$*" >> "$GH_MOCK_LOG"
            fi
            case "$1 $2" in
              "auth status")
                if [ -n "''${GH_MOCK_UNAUTH:-}" ]; then
                  printf '{"hosts":{"other.example.com":[{"state":"success","login":"someone"}]}}\n'
                else
                  printf '{"hosts":{"${host}":[{"state":"success","login":"mock-login","tokenSource":"mock"}]}}\n'
                fi
                ;;
              "auth token") printf '%s\n' 'mock-token-abcdef0123456789' ;;
              "api user")
                if [ -n "''${GH_MOCK_EXPECT_TOKEN:-}" ] \
                   && [ "''${GH_ENTERPRISE_TOKEN:-}" != "$GH_MOCK_EXPECT_TOKEN" ]; then
                  echo "mock gh: GH_ENTERPRISE_TOKEN does not match the expected token-file content" >&2
                  exit 2
                fi
                if [ -n "''${GH_MOCK_API_USER_FAIL:-}" ]; then
                  echo "mock gh: api user failure (GH_MOCK_API_USER_FAIL)" >&2
                  exit 1
                fi
                printf '%s\n' 'mock-login' ;;
              *) echo "mock gh: unexpected invocation: $*" >&2; exit 2 ;;
            esac
          '';

          fetchFromGithubEnterprise =
            import ./lib/fetchFromGithubEnterprise.nix { inherit nixpkgs; };

        in
        {
          # ------------------------------------------------------------------
          # sample-workspace-output
          #
          # Runs workspace-sample-workspace against a temporary directory and
          # asserts that key output files are created with expected content.
          # ------------------------------------------------------------------
          sample-workspace-output = pkgs.runCommand "sample-workspace-output" {
            nativeBuildInputs = [ self.packages.${system}.workspace-sample-workspace ];
          } ''
            target=$(mktemp -d)
            workspace-sample-workspace "$target"

            # README.md should exist (written with dontIgnore = true)
            if [ ! -f "$target/README.md" ]; then
              echo "FAIL: README.md was not created"
              exit 1
            fi

            # config/settings.json should exist
            if [ ! -f "$target/config/settings.json" ]; then
              echo "FAIL: config/settings.json was not created"
              exit 1
            fi

            # .bob/mcp.json should exist (mcpServers were declared)
            if [ ! -f "$target/.bob/mcp.json" ]; then
              echo "FAIL: .bob/mcp.json was not created"
              exit 1
            fi

            echo "PASS: sample-workspace output verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # extended-workspace-output
          #
          # Runs workspace-extended-workspace and verifies that both inherited
          # and override/extended files are present.
          # ------------------------------------------------------------------
          extended-workspace-output = pkgs.runCommand "extended-workspace-output" {
            nativeBuildInputs = [ self.packages.${system}.workspace-extended-workspace ];
          } ''
            target=$(mktemp -d)
            workspace-extended-workspace "$target"

            # README.md — overridden by the extended workspace
            if ! grep -q "extended-workspace" "$target/README.md"; then
              echo "FAIL: README.md does not contain extended-workspace header"
              exit 1
            fi

            # extended-notes.md — added only by the extended workspace
            if [ ! -f "$target/extended-notes.md" ]; then
              echo "FAIL: extended-notes.md was not created"
              exit 1
            fi

            # .bob/rules/sample-rules.md — inherited from upstream
            if [ ! -f "$target/.bob/rules/sample-rules.md" ]; then
              echo "FAIL: upstream sample-rules.md was not inherited"
              exit 1
            fi

            # .bob/rules/extended-rules.md — added by the extended workspace
            if [ ! -f "$target/.bob/rules/extended-rules.md" ]; then
              echo "FAIL: extended-rules.md was not created"
              exit 1
            fi

            echo "PASS: extended-workspace output verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # native-false-blocks-packages
          #
          # workspace.native = false with a non-empty workspace.packages list
          # must throw at Nix evaluation time.
          # ------------------------------------------------------------------
          native-false-blocks-packages =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsNativeFalsePackages);
            in
            assert !result.success;
            pkgs.runCommand "native-false-blocks-packages" {} "touch $out";

          # ------------------------------------------------------------------
          # native-false-blocks-source-file
          #
          # workspace.native = false with a source-based file entry must throw.
          # ------------------------------------------------------------------
          native-false-blocks-source-file =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsNativeFalseSourceFile);
            in
            assert !result.success;
            pkgs.runCommand "native-false-blocks-source-file" {} "touch $out";

          # ------------------------------------------------------------------
          # native-false-blocks-store-path-mcp
          #
          # workspace.native = false with an MCP server command that starts
          # with /nix/store/ must throw at Nix evaluation time.
          # ------------------------------------------------------------------
          native-false-blocks-store-path-mcp =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsNativeFalseStoreMcp);
            in
            assert !result.success;
            pkgs.runCommand "native-false-blocks-store-path-mcp" {} "touch $out";

          # ------------------------------------------------------------------
          # native-false-blocks-opencode-store-mcp
          #
          # workspace.native = false with an OpenCode MCP server command
          # that starts with /nix/store/ must throw at Nix evaluation time.
          # ------------------------------------------------------------------
          native-false-blocks-opencode-store-mcp =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsNativeFalseOpenCodeStoreMcp);
            in
            assert !result.success;
            pkgs.runCommand "native-false-blocks-opencode-store-mcp" {} "touch $out";

          # ------------------------------------------------------------------
          # native-false-blocks-undeclared-host-binary
          #
          # workspace.native = false with an MCP server using a plain command
          # name that is NOT in assertHostBinaries must throw.
          # ------------------------------------------------------------------
          native-false-blocks-undeclared-host-binary =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsNativeFalseUndeclaredBinary);
            in
            assert !result.success;
            pkgs.runCommand "native-false-blocks-undeclared-host-binary" {} "touch $out";

          # ------------------------------------------------------------------
          # native-false-allows-text-only
          #
          # A workspace with native = false, text-only files, no packages and
          # no MCP servers must evaluate and provision successfully.
          # ------------------------------------------------------------------
          native-false-allows-text-only =
            let ws = mkEngine {} "test-ws" wsNativeFalseTextOnly; in
            pkgs.runCommand "native-false-allows-text-only" {
              nativeBuildInputs = [ ws ];
            } ''
              target=$(mktemp -d)
              workspace-test-ws "$target"

              if [ ! -f "$target/hello.txt" ]; then
                echo "FAIL: hello.txt was not created"
                exit 1
              fi
              if ! grep -q "Hello from non-native mode" "$target/hello.txt"; then
                echo "FAIL: hello.txt content is wrong"
                exit 1
              fi
              if [ ! -f "$target/.bob/rules/rules.md" ]; then
                echo "FAIL: .bob/rules/rules.md was not created"
                exit 1
              fi
              # Text-based OpenCode rules are non-native-safe: the generated
              # config references them by relative path only.
              if [ ! -f "$target/.opencode/rule/oc-rules.md" ]; then
                echo "FAIL: .opencode/rule/oc-rules.md was not created"
                exit 1
              fi
              if [ ! -f "$target/.opencode/opencode.json" ]; then
                echo "FAIL: .opencode/opencode.json was not created"
                exit 1
              fi
              if ! grep -q '"instructions":\[.*"\.opencode/rule/oc-rules\.md"' "$target/.opencode/opencode.json"; then
                echo "FAIL: .opencode/opencode.json does not reference oc-rules.md"
                exit 1
              fi

              echo "PASS: native-false-allows-text-only verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # native-false-allows-http-mcp
          #
          # HTTP-based MCP servers carry no Nix store path dependency and must
          # be permitted (and written to .bob/mcp.json) when native = false.
          # ------------------------------------------------------------------
          native-false-allows-http-mcp =
            let ws = mkEngine {} "test-ws" wsNativeFalseHttpMcp; in
            pkgs.runCommand "native-false-allows-http-mcp" {
              nativeBuildInputs = [ ws ];
            } ''
              target=$(mktemp -d)
              workspace-test-ws "$target"

              if [ ! -f "$target/.bob/mcp.json" ]; then
                echo "FAIL: .bob/mcp.json was not created"
                exit 1
              fi
              if ! grep -q "streamable-http" "$target/.bob/mcp.json"; then
                echo "FAIL: mcp.json does not contain expected HTTP server type"
                exit 1
              fi

              echo "PASS: native-false-allows-http-mcp verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # native-false-allows-declared-host-binary
          #
          # An MCP server whose plain command name IS listed in
          # assertHostBinaries must evaluate successfully when native = false
          # AND the provisioned .bob/mcp.json must contain the server entry.
          # ------------------------------------------------------------------
          native-false-allows-declared-host-binary =
            let ws = mkEngine {} "test-ws" wsNativeFalseDeclaredBinary; in
            pkgs.runCommand "native-false-allows-declared-host-binary" {
              nativeBuildInputs = [ ws pkgs.gnugrep ];
            } ''
              target=$(mktemp -d)
              workspace-test-ws "$target"

              if [ ! -f "$target/.bob/mcp.json" ]; then
                echo "FAIL: .bob/mcp.json was not created"
                exit 1
              fi
              if ! grep -q "npx" "$target/.bob/mcp.json"; then
                echo "FAIL: .bob/mcp.json does not contain the npx-based MCP server entry"
                cat "$target/.bob/mcp.json"
                exit 1
              fi

              echo "PASS: native-false-allows-declared-host-binary verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # native-override-forces-native-false
          #
          # When nativeOverride = false is passed to the engine, a workspace
          # that declares native = true (and uses packages) must still throw.
          # ------------------------------------------------------------------
          native-override-forces-native-false =
            let
              result = builtins.tryEval (mkEngine { nativeOverride = false; } "test-ws" wsNativeOverrideFalse);
            in
            assert !result.success;
            pkgs.runCommand "native-override-forces-native-false" {} "touch $out";

          # ------------------------------------------------------------------
          # multi-harness-provisions-files
          #
          # A workspace exercising all five new harness namespaces must
          # provision every expected target: rules and skills directories
          # and each harness's native MCP config format.  Rules for
          # harnesses without native rules support (codex, piagent,
          # hermes) are skipped with a warning instead of concatenated,
          # and the former concatenation targets are not written.
          # ------------------------------------------------------------------
          multi-harness-provisions-files =
            let ws = mkEngine {} "test-ws" wsMultiHarness; in
            pkgs.runCommand "multi-harness-provisions-files" {
              nativeBuildInputs = [ ws pkgs.gnugrep ];
            } ''
              target=$(mktemp -d)
              workspace-test-ws "$target" 2>warn.txt

              fail() { echo "FAIL: $1"; exit 1; }

              # Rules (directory mode)
              [ -f "$target/.claude/rules/coding.md" ]                                   || fail ".claude/rules/coding.md missing"
              grep -q "Claude rules" "$target/.claude/rules/coding.md"                    || fail "claude rule content wrong"
              [ -f "$target/.opencode/rule/team.md" ]                                     || fail ".opencode/rule/team.md missing"

              # Skills (text entries and directory copy)
              [ -f "$target/.claude/skills/demo-skill/SKILL.md" ]                         || fail ".claude/skills/demo-skill/SKILL.md missing"
              [ -f "$target/.opencode/skills/opencode-skill/SKILL.md" ]                   || fail ".opencode/skills/opencode-skill/SKILL.md missing"
              [ -f "$target/.codex/skills/codex-skill/SKILL.md" ]                         || fail ".codex/skills/codex-skill/SKILL.md missing"
              [ -f "$target/.pi/skills/pi-skill/SKILL.md" ]                               || fail ".pi/skills/pi-skill/SKILL.md (directory copy) missing"
              grep -q "piagent skill body" "$target/.pi/skills/pi-skill/SKILL.md"          || fail "piagent skill content wrong"
              [ -f "$target/.hermes/skills/hermes-skill/SKILL.md" ]                       || fail ".hermes/skills/hermes-skill/SKILL.md missing"

              # Rules for unsupported harnesses are skipped with a warning;
              # the former concatenation targets are not written.
              [ ! -e "$target/AGENTS.md" ]                                                    || fail "AGENTS.md must not be written for unsupported rules"
              [ ! -e "$target/.hermes.md" ]                                                   || fail ".hermes.md must not be written for unsupported rules"
              grep -q "Codex does not support rules" warn.txt                                  || fail "missing Codex skip warning"
              grep -q 'workspace.codex.rules (a.md, b.md)' warn.txt                             || fail "codex skip warning must name the skipped entries"
              grep -q "Pi does not support rules" warn.txt                                     || fail "missing Pi skip warning"
              grep -q 'workspace.piagent.rules (p.md)' warn.txt                                 || fail "piagent skip warning must name the skipped entries"
              grep -q "Hermes does not support rules" warn.txt                                 || fail "missing Hermes skip warning"
              grep -q 'workspace.hermes.rules (main.md)' warn.txt                               || fail "hermes skip warning must name the skipped entries"

              # MCP config formats
              [ -f "$target/.mcp.json" ]                                                  || fail ".mcp.json missing"
              grep -q '"mcpServers"' "$target/.mcp.json"                                  || fail ".mcp.json missing mcpServers key"
              grep -q '"type":"http"' "$target/.mcp.json"                                 || fail ".mcp.json missing http server"
              [ -f "$target/.opencode/opencode.json" ]                                    || fail ".opencode/opencode.json missing"
              [ ! -e "$target/opencode.json" ]                                            || fail "root opencode.json must not exist"
              grep -q '"$schema":"https://opencode.ai/config.json"' "$target/.opencode/opencode.json" || fail ".opencode/opencode.json missing \$schema"
              grep -q '"mcp":{' "$target/.opencode/opencode.json"                         || fail ".opencode/opencode.json missing mcp key"
              grep -q '"mcpServers"' "$target/.opencode/opencode.json" && fail ".opencode/opencode.json must not carry a mcpServers key" || true
              grep -q '"local"' "$target/.opencode/opencode.json"                         || fail ".opencode/opencode.json missing local type"
              grep -q '"command":\["npx","-y","server-fs"\]' "$target/.opencode/opencode.json" || fail ".opencode/opencode.json command array wrong"
              grep -q '"instructions":\[.*"\.opencode/rule/team\.md"' "$target/.opencode/opencode.json" || fail ".opencode/opencode.json missing instructions entry for team.md"
              [ -f "$target/.codex/config.toml" ]                                         || fail ".codex/config.toml missing"
              grep -q '\[mcp_servers' "$target/.codex/config.toml"                        || fail ".codex/config.toml missing mcp_servers table"
              grep -q 'command = "npx"' "$target/.codex/config.toml"                      || fail ".codex/config.toml missing command"
              [ -f "$target/.pi/mcp.json" ]                                               || fail ".pi/mcp.json missing"
              grep -q '"mcpServers"' "$target/.pi/mcp.json"                               || fail ".pi/mcp.json missing mcpServers key"
              grep -q '"url":"https://mcp.example.com/"' "$target/.pi/mcp.json"           || fail ".pi/mcp.json missing remote server"
              [ -f "$target/.hermes/mcp-servers.yaml" ]                                   || fail ".hermes/mcp-servers.yaml missing"
              grep -q "config.yaml" "$target/.hermes/mcp-servers.yaml"                    || fail ".hermes/mcp-servers.yaml missing merge notice"
              grep -q "^mcp_servers:" "$target/.hermes/mcp-servers.yaml"                  || fail ".hermes/mcp-servers.yaml missing mcp_servers key"
              grep -q 'command: "npx"' "$target/.hermes/mcp-servers.yaml"                 || fail ".hermes/mcp-servers.yaml missing server entry"

              echo "PASS: multi-harness-provisions-files verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # agent-fanout-skips-unsupported-rules
          #
          # Agent-namespace fan-out across a supported (bob) and an
          # unsupported (codex) rules harness: skills fan out to both,
          # rules deploy only to bob, codex reports a warning naming the
          # skipped agent rule, and AGENTS.md is not written.  The same
          # warning fires under --dry-run, which writes nothing.
          # ------------------------------------------------------------------
          agent-fanout-skips-unsupported-rules =
            let ws = mkEngine {} "test-ws" wsAgentFanoutSkip; in
            pkgs.runCommand "agent-fanout-skips-unsupported-rules" {
              nativeBuildInputs = [ ws pkgs.gnugrep ];
            } ''
              target=$(mktemp -d)
              workspace-test-ws "$target" 2>warn.txt

              fail() { echo "FAIL: $1"; exit 1; }

              # Rules and skills fan out to the supporting harness.
              [ -f "$target/.bob/rules/r.md" ]                     || fail ".bob/rules/r.md missing"
              grep -q "agent rule text" "$target/.bob/rules/r.md"  || fail "bob agent rule content wrong"
              [ -f "$target/.bob/skills/s/SKILL.md" ]              || fail ".bob/skills/s/SKILL.md missing"

              # Skills fan out to the unsupported harness; rules do not.
              [ -f "$target/.codex/skills/s/SKILL.md" ]            || fail ".codex/skills/s/SKILL.md missing"
              [ ! -e "$target/.codex/rules" ]                      || fail "codex must not receive rules"
              [ ! -e "$target/AGENTS.md" ]                         || fail "AGENTS.md must not be written"

              # The skip is reported, naming the source and entries.
              grep -q "Codex does not support rules" warn.txt      || fail "missing codex skip warning"
              grep -q 'agent rule(s) fanned out via workspace.harnesses (r.md)' warn.txt \
                                                              || fail "warning must name the skipped agent rule"

              # Dry run reports the same warning and writes nothing.
              dry=$(mktemp -d)
              workspace-test-ws --dry-run "$dry" 2>dry-warn.txt
              [ -z "$(ls -A "$dry")" ]                             || fail "dry run must not write anything"
              grep -q "Codex does not support rules" dry-warn.txt  || fail "missing codex skip warning in dry run"

              echo "PASS: agent-fanout-skips-unsupported-rules verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # agents-md-file-coexists-with-skipped-rules
          #
          # The legacy collision shape — a hand-written workspace.file
          # AGENTS.md plus codex rules that used to concatenate into the
          # same target — now deploys the file untouched, skips the rules
          # with a warning, and provisions the other assets normally.
          # ------------------------------------------------------------------
          agents-md-file-coexists-with-skipped-rules =
            let ws = mkEngine {} "test-ws" wsAgentsMdFile; in
            pkgs.runCommand "agents-md-file-coexists-with-skipped-rules" {
              nativeBuildInputs = [ ws pkgs.gnugrep ];
            } ''
              target=$(mktemp -d)
              workspace-test-ws "$target" 2>warn.txt

              fail() { echo "FAIL: $1"; exit 1; }

              # The hand-written file deploys verbatim.
              [ -f "$target/AGENTS.md" ]                     || fail "AGENTS.md missing"
              grep -qxF '# hand-written' "$target/AGENTS.md" || fail "AGENTS.md content wrong"

              # Other codex assets provision normally; rules are skipped.
              [ -f "$target/.codex/skills/s/SKILL.md" ]      || fail ".codex/skills/s/SKILL.md missing"
              grep -q "Codex does not support rules" warn.txt || fail "missing codex skip warning"
              grep -q 'workspace.codex.rules (a.md)' warn.txt || fail "warning must name the skipped entry"

              echo "PASS: agents-md-file-coexists-with-skipped-rules verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # bare-path-entries
          #
          # File entries accept a bare Nix path (coerced to { source = …; }):
          # a bare directory deploys its whole tree, a bare file deploys
          # verbatim, and both are byte-identical to the explicit
          # { source = …; } form.  The directory case is exercised through
          # utils.repo against a fixture repo, matching the documented
          # one-liner for deploying a skill tree from an external repository.
          # ------------------------------------------------------------------
          bare-path-entries =
            let ws = mkEngine {} "test-ws" wsBarePathEntries; in
            pkgs.runCommand "bare-path-entries" {
              nativeBuildInputs = [ ws pkgs.diffutils ];
            } ''
              target=$(mktemp -d)
              workspace-test-ws "$target"

              fail() { echo "FAIL: $1"; exit 1; }

              # Bare directory path deploys the whole tree
              [ -f "$target/.bob/skills/my-generic-skill/SKILL.md" ]                || fail "bare-path skill SKILL.md missing"
              [ -f "$target/.bob/skills/my-generic-skill/references/nested.md" ]    || fail "bare-path nested skill file missing"
              grep -q "Fixture skill" "$target/.bob/skills/my-generic-skill/SKILL.md" || fail "bare-path skill content wrong"

              # Bare path and explicit source form deploy identical trees
              diff -r "$target/.bob/skills/my-generic-skill" "$target/.bob/skills/explicit-skill" \
                || fail "bare-path and explicit-source skill trees differ"

              # Bare file path deploys verbatim, identical to explicit source
              cmp -s "$target/data.txt" "$target/wrapped.txt"                       || fail "bare-path and explicit-source file entries differ"
              grep -q "Fixture skill" "$target/data.txt"                            || fail "bare-path file content wrong"

              # Inline text entries still work
              grep -q "inline text skill" "$target/.bob/skills/text-skill/SKILL.md" || fail "text entry content wrong"

              echo "PASS: bare-path-entries verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # agent-print-sections
          #
          # The print derivation serialises the agent namespace and the
          # harness list: an `agent` section with rules, skills, and
          # per-target-harness rendered mcpServers, plus a `harnesses`
          # section listing the fan-out targets.
          # ------------------------------------------------------------------
          agent-print-sections =
            let ws = mkEngine {} "test-ws" wsPrintAgent; in
            pkgs.runCommand "agent-print-sections" {
              nativeBuildInputs = [ ws.print pkgs.gnugrep ];
            } ''
              set -euo pipefail
              out_file=$(mktemp)
              workspace-test-ws-print "$out_file"

              fail() { echo "FAIL: $1"; exit 1; }

              grep -q 'agent = {'        "$out_file" || fail "agent section missing"
              grep -q 'harnesses = '     "$out_file" || fail "harnesses section missing"
              grep -qF '"bob"'           "$out_file" || fail "harnesses does not list bob"
              grep -q 'agent-rule.md'    "$out_file" || fail "agent rule missing"
              grep -q 'agent-skill/SKILL.md' "$out_file" || fail "agent skill missing"
              grep -q 'agent-server'     "$out_file" || fail "agent mcp server missing"
              # Agent mcpServers are keyed by target harness inside the
              # agent section.
              grep -A6 'agent = {' "$out_file" | grep -q 'bob = {' \
                || fail "agent mcpServers not keyed by target harness"
              # Harness-namespace sections are still present.
              grep -q 'bob-rule.md'      "$out_file" || fail "bob namespace rule missing"

              echo "PASS: agent-print-sections verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # bob-registration
          #
          # Provisions the wsBobRegistration fixture — skills, rules, and
          # stdio MCP servers declared once through workspace.bob.* and
          # once through workspace.agent.* fanned out via
          # workspace.harnesses — into a temporary target, then verifies
          # the deployment against the REAL Bob CLI (@ibm/bob 2.0.9):
          #
          #   - `bob mcp -w <target> list` reports every provisioned MCP
          #     server with its command, args, enabled state, stdio
          #     transport, and workspace scope;
          #   - replaying the same servers through `bob mcp add` in a
          #     scratch directory yields a .bob/mcp.json structurally
          #     identical to the one alice rendered (Bob's own storage
          #     format);
          #   - skills and rules sit at the loader's canonical paths with
          #     the fixture content (Bob 2.0.9 offers no non-authenticating
          #     skills/rules listing; see docs/TESTING.md).
          #
          # Bob runs offline with no BOB_API_KEY and a scratch HOME (it
          # needs a writable home because it creates ~/.bob/settings).
          # ------------------------------------------------------------------
          bob-registration =
            let ws = mkEngine {} "bob-reg" wsBobRegistration; in
            pkgs.runCommand "bob-registration" {
              nativeBuildInputs = [ ws self.packages.${system}.bob pkgs.python3 ];
            } ''
              set -euo pipefail
              target=$(mktemp -d)
              scratch=$(mktemp -d)
              export HOME=$(mktemp -d)
              unset BOB_API_KEY

              workspace-bob-reg "$target" > /dev/null

              # Skills at Bob's canonical loader paths (a skill is a
              # directory containing SKILL.md), deployed by both
              # declaration syntaxes, nested files included.
              test -f "$target/.bob/skills/my-skill/SKILL.md"
              test -f "$target/.bob/skills/my-skill/references/nested.md"
              test -f "$target/.bob/skills/agent-skill/SKILL.md"
              test -f "$target/.bob/skills/agent-skill/references/nested.md"
              grep -q 'namespaced rule text' "$target/.bob/rules/namespaced-rule.md"
              grep -q 'agent rule text'     "$target/.bob/rules/agent-rule.md"

              # MCP registration, reported by the real Bob CLI.
              list=$(bob mcp -w "$target" list)
              printf '%s\n' "$list" | grep -qF 'namespaced-server: npx -y namespaced-server | enabled | stdio | workspace'
              printf '%s\n' "$list" | grep -qF 'agent-server: node agent-server.js | enabled | stdio | workspace'
              test "$(printf '%s\n' "$list" | grep -c '| enabled |')" -eq 2

              # Round-trip: Bob's own `mcp add` writes the same structure
              # alice rendered into .bob/mcp.json.
              bob mcp -w "$scratch" add namespaced-server npx -- -y namespaced-server > /dev/null
              bob mcp -w "$scratch" add agent-server node -- agent-server.js > /dev/null
              python3 - "$target/.bob/mcp.json" "$scratch/.bob/mcp.json" <<'PYEOF'
import json, sys
alice = json.load(open(sys.argv[1]))
bobs = json.load(open(sys.argv[2]))
assert alice == bobs, "structure mismatch:\nalice: %r\nbob:   %r" % (alice, bobs)
print("bob mcp add output matches alice's mcp.json")
PYEOF

              echo "PASS: bob-registration verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # codex-http-mcp-rejected
          #
          # workspace.codex.mcpServers with a url (HTTP) entry must throw at
          # Nix evaluation time — the Codex TOML format is stdio-only.
          # ------------------------------------------------------------------
          codex-http-mcp-rejected =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsCodexHttpMcp);
            in
            assert !result.success;
            pkgs.runCommand "codex-http-mcp-rejected" {} "touch $out";

          # ------------------------------------------------------------------
          # harness-always-allow-rejected
          #
          # alwaysAllow outside workspace.bob.mcpServers must throw at Nix
          # evaluation time.
          # ------------------------------------------------------------------
          harness-always-allow-rejected =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsHarnessAlwaysAllow);
            in
            assert !result.success;
            pkgs.runCommand "harness-always-allow-rejected" {} "touch $out";

          # ------------------------------------------------------------------
          # duplicate-target-rejected
          #
          # A workspace.file entry colliding with a harness rules target
          # (both claim .bob/rules/x.md) must throw at Nix evaluation
          # time.
          # ------------------------------------------------------------------
          duplicate-target-rejected =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsDuplicateTarget);
            in
            assert !result.success;
            pkgs.runCommand "duplicate-target-rejected" {} "touch $out";

          # ------------------------------------------------------------------
          # native-false-blocks-harness-source
          #
          # workspace.native = false with a source-based harness-namespace
          # skills entry must throw at Nix evaluation time.
          # ------------------------------------------------------------------
          native-false-blocks-harness-source =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsNativeFalseHarnessSource);
            in
            assert !result.success;
            pkgs.runCommand "native-false-blocks-harness-source" {} "touch $out";

          # ------------------------------------------------------------------
          # native-false-blocks-opencode-rule-source
          #
          # workspace.native = false with a source-based OpenCode rule must
          # throw at Nix evaluation time.
          # ------------------------------------------------------------------
          native-false-blocks-opencode-rule-source =
            let
              result = builtins.tryEval (mkEngine {} "test-ws" wsNativeFalseOpenCodeRuleSource);
            in
            assert !result.success;
            pkgs.runCommand "native-false-blocks-opencode-rule-source" {} "touch $out";

          # ------------------------------------------------------------------
          # alice-init-creates-file
          #
          # `alice init` must create .alice/workspace.nix in the target
          # directory and the file must contain the new workspace.native and
          # workspace.assertHostBinaries commented-out option blocks.
          # ------------------------------------------------------------------
          alice-init-creates-file = pkgs.runCommand "alice-init-creates-file" {
            nativeBuildInputs = [ self.packages.${system}.alice ];
          } ''
            target=$(mktemp -d)
            alice init --target "$target"

            dest="$target/.alice/workspace.nix"
            if [ ! -f "$dest" ]; then
              echo "FAIL: .alice/workspace.nix was not created"
              exit 1
            fi
            if ! grep -q "workspace.native" "$dest"; then
              echo "FAIL: workspace.nix does not mention workspace.native"
              exit 1
            fi
            if ! grep -q "workspace.assertHostBinaries" "$dest"; then
              echo "FAIL: workspace.nix does not mention workspace.assertHostBinaries"
              exit 1
            fi
            if ! grep -q "host-binaries" "$dest"; then
              echo "FAIL: workspace.nix does not mention the host-binaries manifest"
              exit 1
            fi

            echo "PASS: alice-init-creates-file verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # alice-help-exits-zero
          #
          # `alice --help` must print usage and exit 0.
          # ------------------------------------------------------------------
          alice-help-exits-zero = pkgs.runCommand "alice-help-exits-zero" {
            nativeBuildInputs = [ self.packages.${system}.alice ];
          } ''
            if ! alice --help; then
              echo "FAIL: alice --help exited non-zero"
              exit 1
            fi

            echo "PASS: alice-help-exits-zero verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # alice-switch-rejects-missing-workspace-file
          #
          # `alice switch --file /nonexistent.nix` must exit non-zero and
          # print an error identifying the missing file.
          # ------------------------------------------------------------------
          alice-switch-rejects-missing-workspace-file = pkgs.runCommand "alice-switch-rejects-missing-workspace-file" {
            nativeBuildInputs = [ self.packages.${system}.alice ];
          } ''
            target=$(mktemp -d)
            if alice switch --file /nonexistent-workspace.nix --target "$target" 2>err.txt; then
              echo "FAIL: alice switch should have exited non-zero"
              exit 1
            fi
            if ! grep -q "not found" err.txt; then
              echo "FAIL: error output did not mention 'not found'"
              cat err.txt
              exit 1
            fi

            echo "PASS: alice-switch-rejects-missing-workspace-file verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # alice-switch-rejects-missing-target-dir
          #
          # `alice switch --target /nonexistent-dir` must exit non-zero and
          # print an error identifying the missing directory.
          # ------------------------------------------------------------------
          alice-switch-rejects-missing-target-dir = pkgs.runCommand "alice-switch-rejects-missing-target-dir" {
            nativeBuildInputs = [ self.packages.${system}.alice ];
          } ''
            ws=$(mktemp)
            echo '{ pkgs, utils, workspaces }: { workspaces."t" = {}; }' > "$ws"
            if alice switch --file "$ws" --target /nonexistent-alice-target-dir 2>err.txt; then
              echo "FAIL: alice switch should have exited non-zero"
              exit 1
            fi
            if ! grep -q "does not exist" err.txt; then
              echo "FAIL: error output did not mention 'does not exist'"
              cat err.txt
              exit 1
            fi

            echo "PASS: alice-switch-rejects-missing-target-dir verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # alice-switch-rejects-unknown-option
          #
          # Passing an unrecognised flag to `alice switch` must exit non-zero.
          # ------------------------------------------------------------------
          alice-switch-rejects-unknown-option = pkgs.runCommand "alice-switch-rejects-unknown-option" {
            nativeBuildInputs = [ self.packages.${system}.alice ];
          } ''
            if alice switch --this-flag-does-not-exist 2>/dev/null; then
              echo "FAIL: alice switch should have rejected unknown option"
              exit 1
            fi

            echo "PASS: alice-switch-rejects-unknown-option verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # workspace-sample-workspace-print
          #
          # Builds the print derivation, runs it against a temp file, and
          # asserts the output exists and contains the workspace name.
          # ------------------------------------------------------------------
          workspace-sample-workspace-print = pkgs.runCommand "workspace-sample-workspace-print" {
            nativeBuildInputs = [ self.packages.${system}.workspace-sample-workspace-print ];
          } ''
            out_file=$(mktemp)
            workspace-sample-workspace-print "$out_file"

            if [ ! -f "$out_file" ]; then
              echo "FAIL: output file was not created"
              exit 1
            fi
            if ! grep -q "sample-workspace" "$out_file"; then
              echo "FAIL: output does not contain workspace name"
              cat "$out_file"
              exit 1
            fi

            echo "PASS: workspace-sample-workspace-print verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # downstream-workspace-evaluates
          #
          # Validates the inline extraModules mechanic: a workspace closure
          # that declares extraModules = [ <path> ] inside its attrset has
          # those modules spliced out by the engine before evalModules and
          # merged with any caller-supplied extraModules.
          #
          # The workspace module file is constructed inline (pkgs.writeText)
          # with the upstream module path baked in as a store path — this
          # keeps the check pure while exercising the same engine code path
          # that downstream-workspace/workspace.nix exercises at runtime.
          # builtins.getFlake in workspace.nix is validated manually / impure;
          # the check here focuses on engine correctness.
          # ------------------------------------------------------------------
          downstream-workspace-evaluates =
            let
              upstreamSampleModule = ./examples/upstream-flake/modules/sample.nix;

              wsFile = pkgs.writeText "downstream-workspace-test.nix" ''
                { pkgs, workspaces, utils }:
                {
                  workspaces."downstream-workspace" = {
                    extraModules = [ ${builtins.toString upstreamSampleModule} ];
                    workspace.upstreamSample.enable = true;
                    workspace.file."README.md" = {
                      dontIgnore = true;
                      text = "downstream-workspace check\n";
                    };
                  };
                }
              '';

              wsEngine = import ./modules/workspaces.nix {
                inherit pkgs;
                flakeRoot = self;
              };

              wsCfg = wsEngine.mkWorkspaceConfig
                "downstream-workspace"
                wsFile
                {};
            in
            pkgs.runCommand "downstream-workspace-evaluates" {} ''
              # Force evaluation of .config to confirm the full pipeline succeeds.
              echo "upstream module enabled: ${builtins.toJSON wsCfg.config.upstreamSample.enable}"

              if [ "${builtins.toJSON wsCfg.config.upstreamSample.enable}" != "true" ]; then
                echo "FAIL: workspace.upstreamSample.enable was not set to true"
                exit 1
              fi

              echo "PASS: downstream-workspace-evaluates verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # alice-init-from-flake-creates-file
          #
          # `alice init --flake <ref> --name <name>` must generate a
          # workspace.nix that live-re-exports the named workspace from the
          # flake's workspaceConfigurations output.
          #
          # Checks run in a sandbox without a Nix daemon, so the CLI's
          # validation evaluation is served by a mocked `nix`. The mock is
          # injected via callPackage (writeShellApplication prepends
          # runtimeInputs to PATH, so a PATH shadow would lose to the real
          # nix); it logs its arguments and prints the workspace names the
          # test currently wants the flake to expose.
          # ------------------------------------------------------------------
          alice-init-from-flake-creates-file =
            let
              mockNix = pkgs.writeShellScriptBin "nix" ''
                printf '%s\n' "$*" >> "$NIX_MOCK_LOG"
                cat "$NIX_MOCK_NAMES"
              '';

              aliceWithMockNix = pkgs.callPackage ./packages/alice {
                pkgs = pkgs // { nix = mockNix; };
                workspacesDir = ./modules;
              };
            in
            pkgs.runCommand "alice-init-from-flake-creates-file" {
              nativeBuildInputs = [ aliceWithMockNix ];
            } ''
              set -eu
              work=$(mktemp -d)
              export NIX_MOCK_LOG="$work/mock-nix.log"
              export NIX_MOCK_NAMES="$work/names"

              # Explicit --name: the file re-exports that workspace from the
              # verbatim URI reference. The first mocked line is the layout
              # marker emitted by the validation eval, the rest the names.
              printf '%s\n' flat sample-workspace extended-workspace > "$NIX_MOCK_NAMES"
              t1="$work/t1"; mkdir -p "$t1"
              alice init --flake git+ssh://git@github.ibm.com/alice-workspaces/some-flake.git --name sample-workspace --target "$t1"
              dest="$t1/.alice/workspace.nix"
              grep -F 'builtins.getFlake "git+ssh://git@github.ibm.com/alice-workspaces/some-flake.git"' "$dest"
              grep -F 'workspaceConfigurations."sample-workspace"' "$dest"
              grep -F 'wsCfg.configBlock // { extraModules = wsCfg.extraModules; }' "$dest"

              # Local directory refs are normalized to absolute path: refs.
              t2="$work/t2"; mkdir -p "$t2"
              alice init --flake . --name sample-workspace --target "$t2"
              grep -F 'builtins.getFlake "path:' "$t2/.alice/workspace.nix"

              # A flake exposing exactly one workspace is selected without --name.
              printf '%s\n' flat only-ws > "$NIX_MOCK_NAMES"
              t3="$work/t3"; mkdir -p "$t3"
              alice init --flake git+ssh://example.com/x.git --target "$t3"
              grep -F 'workspaceConfigurations."only-ws"' "$t3/.alice/workspace.nix"

              # System-keyed publisher (workspaceConfigurations.<system>.<name>):
              # the generated file selects through builtins.currentSystem.
              printf '%s\n' system workspace-bootstrap > "$NIX_MOCK_NAMES"
              t3b="$work/t3b"; mkdir -p "$t3b"
              alice init --flake git+ssh://example.com/x.git --name workspace-bootstrap --target "$t3b"
              grep -F 'workspaceConfigurations.''${builtins.currentSystem}."workspace-bootstrap"' "$t3b/.alice/workspace.nix"
              grep -F 'wsCfg.configBlock // { extraModules = wsCfg.extraModules; }' "$t3b/.alice/workspace.nix"

              # A system-keyed flake exposing exactly one workspace is also
              # selected without --name, from the current system's attrset.
              printf '%s\n' system only-ws > "$NIX_MOCK_NAMES"
              t3c="$work/t3c"; mkdir -p "$t3c"
              alice init --flake git+ssh://example.com/x.git --target "$t3c"
              grep -F 'workspaceConfigurations.''${builtins.currentSystem}."only-ws"' "$t3c/.alice/workspace.nix"

              # Multiple workspaces without --name: error listing the names.
              printf '%s\n' flat ws-a ws-b > "$NIX_MOCK_NAMES"
              t4="$work/t4"; mkdir -p "$t4"
              if alice init --flake git+ssh://example.com/x.git --target "$t4" 2>err.txt; then
                echo "FAIL: multiple workspaces without --name should fail"
                exit 1
              fi
              grep -q 'ws-a' err.txt
              grep -q 'ws-b' err.txt
              if [ -f "$t4/.alice/workspace.nix" ]; then
                echo "FAIL: no file should be written when the name is ambiguous"
                exit 1
              fi

              # Unknown --name: error listing the available names.
              if alice init --flake git+ssh://example.com/x.git --name nope --target "$t4" 2>err.txt; then
                echo "FAIL: unknown workspace name should fail"
                exit 1
              fi
              grep -q 'ws-a' err.txt
              if [ -f "$t4/.alice/workspace.nix" ]; then
                echo "FAIL: no file should be written for an unknown name"
                exit 1
              fi

              # --name without --flake is a usage error.
              if alice init --name orphan --target "$t4" 2>err.txt; then
                echo "FAIL: --name without --flake should fail"
                exit 1
              fi

              # The validation evaluation actually ran through the mock.
              grep -q 'getFlake' "$NIX_MOCK_LOG"

              echo "PASS: alice-init-from-flake-creates-file verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # alice-init-from-flake-reexport-evaluates
          #
          # Validates the re-export shape written by `alice init --flake`:
          # a workspace module whose workspaces."<name>" entry is
          #   wsCfg.configBlock // { extraModules = wsCfg.extraModules; }
          # must evaluate through the regular engine entry points to a
          # workspace identical to the source. sample-workspace declares an
          # inline extra module (git-tools), so dropping extraModules in the
          # re-export must change the result and fail this check.
          #
          # Paths are baked in as store paths (no builtins.getFlake, no
          # network) — the same approach as downstream-workspace-evaluates.
          # ------------------------------------------------------------------
          alice-init-from-flake-reexport-evaluates =
            let
              engine = import ./modules/workspaces.nix {
                inherit pkgs;
                flakeRoot = self;
              };

              # A workspace module of exactly the shape `alice init --flake`
              # generates. Paths reference the flake source tree (not single
              # copied files) so the sample module's relative imports
              # (../modules/git-tools.nix) resolve inside the tree.
              reexportModule = pkgs.writeText "reexport-workspace.nix" ''
                { pkgs, utils, ... }:
                let
                  engine = import ${self + "/modules/workspaces.nix"} {
                    inherit pkgs;
                    flakeRoot = ${self};
                  };
                  wsCfg = engine.mkWorkspaceConfig "sample-workspace"
                    ${self + "/examples/sample-workspace/default.nix"}
                    {};
                in {
                  workspaces."sample-workspace" =
                    wsCfg.configBlock // { extraModules = wsCfg.extraModules; };
                }
              '';

              reexported = engine.mkWorkspaceConfig "sample-workspace" reexportModule {};
              source     = engine.mkWorkspaceConfig "sample-workspace"
                             ./examples/sample-workspace/default.nix {};

              # Identical workspaces produce identical print derivations —
              # compare their store paths.
              reexportedPrint = builtins.toString (reexported.print pkgs);
              sourcePrint     = builtins.toString (source.print pkgs);
            in
            pkgs.runCommand "alice-init-from-flake-reexport-evaluates" {
              nativeBuildInputs = [ (reexported.provision pkgs) ];
            } ''
              set -eu

              # wsCfg.extraModules is exposed and carries the inline module.
              if [ "${builtins.toString (builtins.length source.extraModules)}" -lt 1 ]; then
                echo "FAIL: wsCfg.extraModules should expose the sample's inline module"
                exit 1
              fi

              # The re-export evaluates to the identical workspace.
              if [ "${reexportedPrint}" != "${sourcePrint}" ]; then
                echo "FAIL: re-exported workspace differs from the source workspace"
                echo "  re-exported print: ${reexportedPrint}"
                echo "  source print:      ${sourcePrint}"
                exit 1
              fi

              # And it provisions a real target directory.
              target=$(mktemp -d)
              workspace-sample-workspace "$target"
              if [ ! -f "$target/README.md" ]; then
                echo "FAIL: provisioning did not create README.md"
                exit 1
              fi

              echo "PASS: alice-init-from-flake-reexport-evaluates verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # workspace-clinotes-wiring
          #
          # Validates this repository's own .alice/workspace.nix end to
          # end: the engine must evaluate it, the clinotes registration
          # must be an mcp.clinotes entry that is local + enabled, points
          # at the hermetic /nix/store/.../bin/clinotes-mcp binary built
          # by pkgs/clinotes.nix, and carries a connect timeout raised
          # above opencode's 30s default — and provisioning a target
          # directory must render .opencode/opencode.json carrying the
          # same registration.
          # ------------------------------------------------------------------
          workspace-clinotes-wiring =
            let
              lib = pkgs.lib;

              # The workspace module, imported exactly the way the engine
              # imports it (mkWorkspaceConfig / alice switch): engine utils
              # with flakeRoot resolved to the workspace file's directory.
              workspaceMod = import ./.alice/workspace.nix {
                inherit pkgs;
                utils = {
                  root = relPath: ./.alice + "/${relPath}";
                  repo = repo: relPath: repo + "/${relPath}";
                };
                workspaces = {};
              };
              # The generated config embeds the clinotes store path, so its
              # text carries a derivation-output context.  Strings parsed
              # out of it by fromJSON inherit that context and Nix refuses
              # to force them ("not allowed to refer to a store path"), so
              # discard the context before parsing: the clinotes build
              # dependency is established separately by expectedCommand.
              configText =
                builtins.unsafeDiscardStringContext
                  workspaceMod.workspaces."alice-module".workspace.file.".opencode/opencode.json".text;
              server = (builtins.fromJSON configText).mcp.clinotes;
              commandList = server.command or [];
              command = if commandList == [] then "" else builtins.head commandList;

              # The registration the flake's own clinotes package must
              # produce.  Spliced into the script by direct derivation
              # interpolation; the JSON-parsed command is only compared in
              # Nix (==), never interpolated — Nix rejects derivation
              # attributes whose strings carry JSON-inherited store-path
              # contexts.
              expectedCommand = "${self.packages.${system}.clinotes}/bin/clinotes-mcp";

              problems =
                builtins.filter (p: p != null) [
                  (if (server.type or null) == "local" then null
                   else "mcp.clinotes.type is not \"local\"")
                  (if (server.enabled or false) then null
                   else "mcp.clinotes.enabled is not true")
                  (if (server.timeout or 0) > 30000 then null
                   else "mcp.clinotes.timeout does not exceed opencode's 30000 ms default")
                  (if command == expectedCommand then null
                   else "mcp.clinotes.command does not point at the packaged clinotes-mcp binary")
                ];
              problemsText = lib.concatStringsSep "; " problems;
            in
            pkgs.runCommand "workspace-clinotes-wiring" {
              inherit problemsText;
              nativeBuildInputs = [
                (mkEngine {} "alice-module" ./.alice/workspace.nix)
              ];
            } ''
              set -eu
              fail() { echo "FAIL: workspace-clinotes-wiring: $1" >&2; exit 1; }

              [ -z "$problemsText" ] || fail "clinotes registration problems: $problemsText"

              # The packaged binary must exist — forces the
              # pkgs/clinotes.nix build and proves hermeticity.
              test -x "${expectedCommand}" || fail "packaged clinotes-mcp is not an executable"

              # Provisioning a target directory must render
              # .opencode/opencode.json with the registration intact.
              target=$(mktemp -d)
              workspace-alice-module "$target"
              cfg="$target/.opencode/opencode.json"
              [ -f "$cfg" ] || fail ".opencode/opencode.json was not provisioned"
              grep -q '"clinotes"' "$cfg" || fail "no clinotes entry in the provisioned config"
              grep -q '"timeout":'  "$cfg" || fail "no raised timeout in the provisioned config"
              grep -qF "${expectedCommand}" "$cfg" \
                || fail "no hermetic clinotes-mcp store path in the provisioned config"

              echo "PASS: workspace-clinotes-wiring verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # mcp-clinotes-smoke
          #
          # Runtime proof for the packaged clinotes MCP server: spawn the
          # hermetic clinotes-mcp binary, complete the stdio JSON-RPC
          # initialize handshake, assert the four memory tools are
          # advertised, record a decision via tools/call into an isolated
          # CLINOTES_ROOT, and assert the .clinotes index and detail files
          # materialize.  This exercises the clinotes CLI as well.  It also
          # proves the server runs on the nixpkgs fastmcp it is built
          # against: the locked nixos-25.11 ships fastmcp 2.12.5, whose
          # only incompatibility with clinotes 0.1.1 is upstream's
          # conservative `>=3.0` metadata bound (stripped in
          # pkgs/clinotes.nix via pythonRemoveDeps).
          # ------------------------------------------------------------------
          mcp-clinotes-smoke = pkgs.runCommand "mcp-clinotes-smoke"
            { nativeBuildInputs = [ pkgs.python3 ]; }
            ''
              ${self.packages.${system}.clinotes}/bin/clinotes --help > /dev/null
              mkdir -p "$TMPDIR/clinotes-root"
              ${pkgs.python3.interpreter} ${./checks/mcp_smoke.py} \
                ${self.packages.${system}.clinotes}/bin/clinotes-mcp \
                --env CLINOTES_ROOT="$TMPDIR/clinotes-root" \
                --env SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt \
                --expect-tool recall_index --expect-tool recall_detail \
                --expect-tool note_decision --expect-tool note_learned \
                --call-tool note_decision \
                --call-args '{"title": "smoke decision", "why": "flake check probe"}' \
                --expect-path "$TMPDIR/clinotes-root/INDEX.md" \
                --expect-path "$TMPDIR/clinotes-root/detail/d1.md"
              touch $out
            '';

          # ------------------------------------------------------------------
          # cleanup-removes-orphans
          #
          # Provision configuration A, then switch the same target to the
          # reduced configuration B: A-only assets are removed, B's assets and
          # the shared asset remain, and the lock names B.
          # ------------------------------------------------------------------
          cleanup-removes-orphans = pkgs.runCommand "cleanup-removes-orphans" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-cleanup-full "$target" > /dev/null
            # Native deployment: every file asset is a store symlink.
            test -L "$target/drop.txt"
            test -L "$target/.bob/rules/drop.md"
            test -L "$target/.bob/skills/old-skill/SKILL.md"
            test -L "$target/.bob/mcp.json"
            case "$(readlink "$target/drop.txt")" in /nix/store/*) ;; *) echo "FAIL: drop.txt not a store symlink"; exit 1 ;; esac
            test -L "$target/.local/bin/rg"
            # Agent-namespace assets deploy through the same machinery.
            test -L "$target/.bob/rules/agent-rule.md"
            test -L "$target/.bob/skills/agent-skill/SKILL.md"
            # The rules-triggered OpenCode config is provisioned like
            # every other file.
            test -L "$target/.opencode/rule/drop-oc.md"
            test -L "$target/.opencode/opencode.json"
            # No recorded state anywhere in the target.
            test ! -e "$target/.alice"
            # The switch removes the dropped assets and reports the
            # removals from the previous deployment.
            log="$(workspace-cleanup-reduced "$target" 2>&1)"
            printf '%s' "$log" | grep -q 'asset(s) from a previous deployment'
            test -L "$target/keep.txt"
            test -L "$target/.bob/rules/keep.md"
            # Kept opencode rule survives; the config is regenerated for it
            # (still rules-triggered) and the dropped rule is gone.
            test -L "$target/.opencode/rule/keep-oc.md"
            test -L "$target/.opencode/opencode.json"
            grep -q '"instructions":\[.*"\.opencode/rule/keep-oc\.md"' "$target/.opencode/opencode.json"
            test ! -e "$target/drop.txt"
            test ! -e "$target/.bob/rules/drop.md"
            test ! -e "$target/.bob/skills/old-skill"
            test ! -e "$target/.bob/skills"
            test ! -e "$target/.bob/mcp.json"
            test ! -e "$target/.local/bin/rg"
            test ! -e "$target/.opencode/rule/drop-oc.md"
            # Agent-namespace assets are removed when no longer declared.
            test ! -e "$target/.bob/rules/agent-rule.md"
            test ! -e "$target/.bob/skills/agent-skill"
            # The switch reports the removals from the previous deployment.
            echo "PASS: cleanup-removes-orphans verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # concat-orphan-removed
          #
          # Migration shape for the deprecated rules concatenation: a
          # previously alice-recorded AGENTS.md (provisioned here as a
          # plain file entry, which is indistinguishable in the lock from
          # a legacy concatenated deployment) is removed as an orphan
          # when the next switch no longer declares it, while the other
          # assets survive.
          # ------------------------------------------------------------------
          concat-orphan-removed = pkgs.runCommand "concat-orphan-removed" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-concat-orphan-a "$target" > /dev/null
            test -L "$target/AGENTS.md"
            test -L "$target/.codex/skills/s/SKILL.md"
            workspace-concat-orphan-b "$target" > /dev/null
            test ! -e "$target/AGENTS.md"
            test -L "$target/.codex/skills/s/SKILL.md"
            test ! -e "$target/.alice"
            echo "PASS: concat-orphan-removed verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-preserves-modified
          #
          # A user artifact over an alice-deployed path is never removed
          # by cleanup — even with --force — and a user artifact at a
          # desired path is preserved with a warning unless --force
          # explicitly takes the path over.
          # ------------------------------------------------------------------
          cleanup-preserves-modified = pkgs.runCommand "cleanup-preserves-modified" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-cleanup-full "$target" > /dev/null
            # User replaces a deployed symlink with a real file; the
            # asset is dropped from the configuration afterwards.
            rm "$target/drop.txt"
            printf 'user change\n' > "$target/drop.txt"
            log="$(workspace-cleanup-reduced "$target" 2>&1)"
            test -f "$target/drop.txt"
            # Cleanup cannot attribute foreign artifacts and never
            # removes them — --force included.
            workspace-cleanup-reduced --force --clean-only "$target" > /dev/null
            test -f "$target/drop.txt"
            # A user artifact at a desired path is preserved with a
            # warning and the asset is skipped...
            rm "$target/keep.txt"
            printf 'mine now\n' > "$target/keep.txt"
            log="$(workspace-cleanup-reduced "$target" 2>&1)"
            test -f "$target/keep.txt"
            printf '%s' "$log" | grep -q 'preserved non-alice artifact at desired path: keep.txt'
            # ...until --force takes the path over.
            workspace-cleanup-reduced --force "$target" > /dev/null
            test -L "$target/keep.txt"
            echo "PASS: cleanup-preserves-modified verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-foreign-artifacts
          #
          # Scan-based cleanup only ever claims symlinks resolving into
          # the Nix store.  User files, relative symlinks, Nix
          # build-output links (`result` / `result-*`), and anything
          # under .git/ or .alice/ are never alice-owned and never
          # removed — regardless of --force.
          # ------------------------------------------------------------------
          cleanup-foreign-artifacts = pkgs.runCommand "cleanup-foreign-artifacts" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-cleanup-full "$target" > /dev/null
            mkdir -p "$target/.bob/rules" "$target/.git" "$target/.alice"
            printf 'hand written\n' > "$target/.bob/rules/hand.md"
            printf 'user notes\n' > "$target/.alice/notes.txt"
            ln -s ../keep.txt "$target/.bob/rules/relative-link.md"
            ln -s /nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-fake "$target/result"
            ln -s /nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-fake "$target/result-2"
            ln -s /nix/store/cccccccccccccccccccccccccccccccc-fake "$target/.git/store-link"
            workspace-cleanup-reduced "$target" > /dev/null
            test -f "$target/.bob/rules/hand.md"
            test -f "$target/.alice/notes.txt"
            test -L "$target/.bob/rules/relative-link.md"
            test -L "$target/result"
            test -L "$target/result-2"
            test -L "$target/.git/store-link"
            # Alice's own deployed assets from the full set are gone.
            test ! -e "$target/drop.txt"
            test ! -e "$target/.bob/mcp.json"
            # --force changes nothing about foreign artifacts.
            workspace-cleanup-empty-b --force "$target" > /dev/null
            test -f "$target/.bob/rules/hand.md"
            test -L "$target/result"
            test -L "$target/.git/store-link"
            echo "PASS: cleanup-foreign-artifacts verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-dry-run
          # ------------------------------------------------------------------
          cleanup-dry-run = pkgs.runCommand "cleanup-dry-run" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-cleanup-full "$target" > /dev/null
            before="$(find "$target" | LC_ALL=C sort)"
            log="$(workspace-cleanup-reduced --dry-run "$target" 2>&1)"
            printf '%s' "$log" | grep -q 'would remove drop.txt'
            printf '%s' "$log" | grep -q 'would remove .bob/mcp.json'
            printf '%s' "$log" | grep -q 'would prune directory .bob/skills/old-skill'
            test -L "$target/drop.txt"
            test -L "$target/.bob/mcp.json"
            test "$(find "$target" | LC_ALL=C sort)" = "$before"
            echo "PASS: cleanup-dry-run verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-opt-outs
          #
          # --no-clean and workspace.cleanup.enable = false keep orphans
          # while still provisioning; the deprecated
          # workspace.cleanup.record = false is a documented no-op that
          # warns and proceeds with the default behavior.
          # ------------------------------------------------------------------
          cleanup-opt-outs = pkgs.runCommand "cleanup-opt-outs" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-cleanup-full "$target" > /dev/null
            workspace-cleanup-reduced --no-clean "$target" > /dev/null
            test -L "$target/drop.txt"
            test -L "$target/.bob/rules/keep.md"

            target2=$(mktemp -d)
            workspace-cleanup-full "$target2" > /dev/null
            log="$(workspace-cleanup-disabled "$target2" 2>&1)"
            test -L "$target2/drop.txt"
            printf '%s' "$log" | grep -q 'cleanup disabled'

            target3=$(mktemp -d)
            workspace-cleanup-full "$target3" > /dev/null
            log="$(workspace-cleanup-norecord "$target3" 2>&1)"
            # record = false no longer disables anything: cleanup runs.
            test ! -e "$target3/drop.txt"
            printf '%s' "$log" | grep -q 'workspace.cleanup.record is deprecated'
            echo "PASS: cleanup-opt-outs verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-nonnative-exempt
          #
          # Non-native deployments write copied files that the scan
          # cannot recognize as alice-owned: orphans are left in place
          # with an explanatory note.
          # ------------------------------------------------------------------
          cleanup-nonnative-exempt = pkgs.runCommand "cleanup-nonnative-exempt" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-cleanup-nonnative-a "$target" > /dev/null
            # Non-native text entries are copied regular files.
            test -f "$target/copy.txt"
            test ! -L "$target/copy.txt"
            log="$(workspace-cleanup-nonnative-b "$target" 2>&1)"
            test -f "$target/copy.txt"
            printf '%s' "$log" | grep -q 'non-native deployment'
            echo "PASS: cleanup-nonnative-exempt verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-unmanaged
          #
          # User content inside harness directories survives cleanup,
          # and alice never touches git state: no ignore files are
          # created, the root .gitignore and repository configuration
          # are left exactly as they were.
          # ------------------------------------------------------------------
          cleanup-unmanaged = pkgs.runCommand "cleanup-unmanaged" {
            nativeBuildInputs = cleanupCheckInputs ++ [ pkgs.git ];
          } ''
            set -euo pipefail
            export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
            target=$(mktemp -d)
            git -C "$target" -c init.defaultBranch=main init -q
            workspace-cleanup-full "$target" > /dev/null
            mkdir -p "$target/.bob/rules"
            printf 'hand written\n' > "$target/.bob/rules/hand.md"
            printf 'user-ignore-line\n' > "$target/.gitignore"
            root_before="$(cat "$target/.gitignore")"
            workspace-cleanup-reduced "$target" > /dev/null
            test -f "$target/.bob/rules/hand.md"
            test ! -e "$target/.bob/skills/old-skill/SKILL.md"
            test "$(cat "$target/.gitignore")" = "$root_before"
            test ! -e "$target/.alice/.gitignore"
            if git -C "$target" config core.excludesFile > /dev/null 2>&1; then
              echo "FAIL: alice must not touch core.excludesFile"
              exit 1
            fi
            echo "PASS: cleanup-unmanaged verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-symlinks
          #
          # Package links under .local/bin are alice-owned store
          # symlinks: they are removed with the package, while a user's
          # relative symlink next to them survives.
          # ------------------------------------------------------------------
          cleanup-symlinks = pkgs.runCommand "cleanup-symlinks" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            workspace-cleanup-full "$target" > /dev/null
            ln -s ../keep.txt "$target/.local/bin/usertool"
            workspace-cleanup-reduced "$target" > /dev/null
            test ! -e "$target/.local/bin/rg"
            test -L "$target/.local/bin/usertool"
            test ! -e "$target/.alice"
            echo "PASS: cleanup-symlinks verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # cleanup-relics-removed
          #
          # State relics from older alice versions — the workspace lock,
          # the dedicated ignore file, the per-target GC root, and their
          # staging leftovers — are removed on the next run with a
          # report, while user files under .alice/ survive.  Dry-run
          # reports the removals without performing them.
          # ------------------------------------------------------------------
          cleanup-relics-removed = pkgs.runCommand "cleanup-relics-removed" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            target=$(mktemp -d)
            mkdir -p "$target/.alice"
            printf 'alice-workspace-lock\t1\n' > "$target/.alice/workspace.lock"
            printf 'keep.txt\n' > "$target/.alice/.gitignore"
            ln -s /nix/store/dddddddddddddddddddddddddddddddddd-old "$target/.alice/gcroot"
            printf 'stale\n' > "$target/.alice/workspace.lock.staging.abc123"
            printf 'stale\n' > "$target/.alice/gitignore.xyz987"
            printf 'user state\n' > "$target/.alice/workspace.nix"
            log="$(workspace-cleanup-full --dry-run "$target" 2>&1)"
            printf '%s' "$log" | grep -q 'would remove legacy relic: .alice/workspace.lock'
            printf '%s' "$log" | grep -q 'would remove legacy relic: .alice/.gitignore'
            printf '%s' "$log" | grep -q 'would remove legacy relic: .alice/gcroot'
            test -f "$target/.alice/workspace.lock"
            log="$(workspace-cleanup-full "$target" 2>&1)"
            printf '%s' "$log" | grep -q 'removed legacy relic: .alice/workspace.lock'
            printf '%s' "$log" | grep -q 'removed legacy relic: .alice/.gitignore'
            printf '%s' "$log" | grep -q 'removed legacy relic: .alice/gcroot'
            test ! -e "$target/.alice/workspace.lock"
            test ! -e "$target/.alice/.gitignore"
            test ! -e "$target/.alice/gcroot"
            test ! -e "$target/.alice/workspace.lock.staging.abc123"
            test ! -e "$target/.alice/gitignore.xyz987"
            test -f "$target/.alice/workspace.nix"
            echo "PASS: cleanup-relics-removed verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # deployment-determinism
          #
          # The deployed tree is pure derived state: provisioning the
          # same configuration twice — and through both public APIs
          # (mkWorkspaceConfig .provision and the legacy mkWorkspace) —
          # produces byte-identical trees, symlink targets included.
          # ------------------------------------------------------------------
          deployment-determinism =
            let
              provDrv = self.packages.${system}.workspace-sample-workspace;
              legacyDrv = mkEngine {} "sample-workspace" ./examples/sample-workspace/default.nix;
            in pkgs.runCommand "deployment-determinism" {
              nativeBuildInputs = [ pkgs.diffutils ];
            } ''
              set -euo pipefail
              t1=$(mktemp -d)
              t2=$(mktemp -d)
              t3=$(mktemp -d)
              "${provDrv}/bin/workspace-sample-workspace" "$t1" > /dev/null
              "${provDrv}/bin/workspace-sample-workspace" "$t2" > /dev/null
              "${legacyDrv}/bin/workspace-sample-workspace" "$t3" > /dev/null
              test -L "$t1/README.md"
              diff -r "$t1" "$t2" > /dev/null
              diff -r "$t1" "$t3" > /dev/null
              echo "PASS: deployment-determinism verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # gcroot-registers
          #
          # A run with a mock nix-store on PATH registers an indirect GC
          # root in the one global alice-owned profile directory: the
          # entry holds a gcroot symlink pointing at the invoked
          # script's own store output plus a target sidecar naming the
          # provisioned directory, the mock saw exactly the
          # --add-root/-r arguments for it, the run reported the
          # registration, and the target directory itself carries no
          # GC state at all.
          # ------------------------------------------------------------------
          gcroot-registers = pkgs.runCommand "gcroot-registers" {
            nativeBuildInputs = gcrootCheckInputs;
          } ''
            set -euo pipefail
            mock_log=$(mktemp)
            export NIX_STORE_MOCK_LOG="$mock_log"
            state=$(mktemp -d)
            export XDG_STATE_HOME="$state"
            target=$(mktemp -d)
            log="$(workspace-cleanup-full "$target" 2>&1)"
            script_out="$(dirname "$(dirname "$(readlink -f "$(command -v workspace-cleanup-full)")")")"
            printf '%s' "$log" | grep -q 'registered GC root profile entry'
            profile="$state/alice/gcroots"
            test -d "$profile"
            entries=$(find "$profile" -mindepth 1 -maxdepth 1 -type d | wc -l)
            test "$entries" = 1
            entry=$(find "$profile" -mindepth 1 -maxdepth 1 -type d)
            test -L "$entry/gcroot"
            test "$(readlink "$entry/gcroot")" = "$script_out"
            test "$(cat "$entry/target")" = "$target"
            grep -q -- "--add-root $entry/gcroot" "$mock_log"
            grep -q -- "-r $script_out" "$mock_log"
            # No GC state of any kind inside the target.
            test ! -e "$target/.alice"
            echo "PASS: gcroot-registers verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # gcroot-graceful-skip
          #
          # Without any nix-store reachable (no mock on PATH, and no
          # system fallback visible inside the build sandbox),
          # provisioning still succeeds end to end, reports the
          # informational note, and leaves the global profile empty.
          # ------------------------------------------------------------------
          gcroot-graceful-skip = pkgs.runCommand "gcroot-graceful-skip" {
            nativeBuildInputs = cleanupCheckInputs;
          } ''
            set -euo pipefail
            state=$(mktemp -d)
            export XDG_STATE_HOME="$state"
            target=$(mktemp -d)
            log="$(workspace-cleanup-full "$target" 2>&1)"
            printf '%s' "$log" | grep -q 'nix-store not found'
            test -L "$target/keep.txt"
            test ! -e "$state/alice"
            echo "PASS: gcroot-graceful-skip verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # gcroot-dry-run
          #
          # --dry-run reports the would-be registration, never invokes
          # the mock, and leaves the global profile and the target
          # untouched.
          # ------------------------------------------------------------------
          gcroot-dry-run = pkgs.runCommand "gcroot-dry-run" {
            nativeBuildInputs = gcrootCheckInputs;
          } ''
            set -euo pipefail
            mock_log=$(mktemp)
            export NIX_STORE_MOCK_LOG="$mock_log"
            state=$(mktemp -d)
            export XDG_STATE_HOME="$state"
            target=$(mktemp -d)
            log="$(workspace-cleanup-full --dry-run "$target" 2>&1)"
            printf '%s' "$log" | grep -q 'would register GC root profile entry'
            test ! -s "$mock_log"
            test ! -e "$state/alice"
            test ! -e "$target/.alice"
            echo "PASS: gcroot-dry-run verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # gcroot-repoint
          #
          # Switching configurations re-points the global profile at the
          # new script output so dropped dependencies become collectible:
          # a same-name switch re-points the entry in place, a switch to
          # a different workspace on the same target supersedes (prunes)
          # the old entry, the mock sees exactly one registration per
          # run, and entries whose target directory no longer exists are
          # pruned by profile maintenance on any later registering run.
          # ------------------------------------------------------------------
          gcroot-repoint = pkgs.runCommand "gcroot-repoint" {
            nativeBuildInputs = gcrootCheckInputs;
          } ''
            set -euo pipefail
            mock_log=$(mktemp)
            export NIX_STORE_MOCK_LOG="$mock_log"
            state=$(mktemp -d)
            export XDG_STATE_HOME="$state"
            profile="$state/alice/gcroots"
            target=$(mktemp -d)
            workspace-cleanup-full "$target" > /dev/null
            full_out="$(dirname "$(dirname "$(readlink -f "$(command -v workspace-cleanup-full)")")")"
            entry="$(find "$profile" -mindepth 1 -maxdepth 1 -type d)"
            test "$(readlink "$entry/gcroot")" = "$full_out"
            # Re-running the same configuration re-points the same entry
            # (one registration per run, key stable).
            calls_before=$(wc -l < "$mock_log")
            workspace-cleanup-full "$target" > /dev/null
            test "$(readlink "$entry/gcroot")" = "$full_out"
            calls_after=$(wc -l < "$mock_log")
            test "$((calls_after - calls_before))" = 1
            # Switching to a different workspace on the same target
            # supersedes the old entry: the new one points at the new
            # output and exactly one entry remains.
            workspace-cleanup-reduced "$target" > /dev/null
            reduced_out="$(dirname "$(dirname "$(readlink -f "$(command -v workspace-cleanup-reduced)")")")"
            test "$full_out" != "$reduced_out"
            test ! -e "$entry"
            entries=$(find "$profile" -mindepth 1 -maxdepth 1 -type d | wc -l)
            test "$entries" = 1
            entry="$(find "$profile" -mindepth 1 -maxdepth 1 -type d)"
            test "$(readlink "$entry/gcroot")" = "$reduced_out"
            # Deleting the target orphans the entry; any later
            # registering run prunes it.
            rm -rf "$target"
            target2=$(mktemp -d)
            log="$(workspace-cleanup-reduced "$target2" 2>&1)"
            test ! -e "$entry"
            printf '%s' "$log" | grep -q 'pruned stale GC root profile entry'
            echo "PASS: gcroot-repoint verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # alice-clean-cli
          # ------------------------------------------------------------------
          alice-clean-cli = pkgs.runCommand "alice-clean-cli" {
            nativeBuildInputs = [ aliceWithMockNix pkgs.gnugrep pkgs.coreutils ];
          } ''
            set -euo pipefail
            work=$(mktemp -d)
            mkdir -p "$work/target" "$work/result/bin"
            printf '%s\n' '{ pkgs, ... }: { workspaces."cli-ws" = { }; }' > "$work/ws.nix"
            printf '%s\n' '#!/bin/sh' 'printf "%s\n" "$*" > "$CLEAN_LOG"' > "$work/result/bin/workspace-cli-ws"
            chmod +x "$work/result/bin/workspace-cli-ws"
            export FAKE_RESULT="$work/result"
            export CLEAN_LOG="$work/clean.log"
            alice clean --file "$work/ws.nix" --target "$work/target" --name cli-ws --dry-run --force
            grep -q -- '--clean-only' "$CLEAN_LOG"
            grep -q -- '--dry-run' "$CLEAN_LOG"
            grep -q -- '--force' "$CLEAN_LOG"
            grep -q -- "$work/target" "$CLEAN_LOG"
            echo "PASS: alice-clean-cli verified"
            touch $out
          '';

          # ------------------------------------------------------------------
          # alice-add-cli
          # ------------------------------------------------------------------
          alice-add-cli =
            let
              mockNix = pkgs.writeShellScriptBin "nix" ''
                if [[ "$*" == *'builtins.getFlake'* ]]; then
                  if [ -n "''${NIX_ADD_FAIL:-}" ]; then exit 1; fi
                  # workspaceModules probe: emit newline-separated keys
                  if [ -n "''${NIX_ADD_NAMES+set}" ]; then
                    printf '%s\n' "$NIX_ADD_NAMES"
                    exit 0
                  fi
                  printf 'sample\n'
                  exit 0
                fi
                # name detection / system / native probes in cmd_add
                if [[ "$*" == *'attrNames mod.workspaces'* ]]; then
                  printf 't\n'
                  exit 0
                fi
                if [[ "$*" == *'builtins.currentSystem'* ]]; then
                  printf 'x86_64-linux\n'
                  exit 0
                fi
                if [[ "$*" == *'native or true'* ]]; then
                  printf '1\n'
                  exit 0
                fi
                # manifest validation probe
                if [[ "$*" == *'builtins.length (import'* ]]; then
                  printf '0\n'
                  exit 0
                fi
                printf '\n'
              '';
              aliceWithMockNix = pkgs.callPackage ./packages/alice {
                pkgs = pkgs // { nix = mockNix; };
                workspacesDir = ./modules;
              };
            in
            pkgs.runCommand "alice-add-cli" {
              nativeBuildInputs = [ aliceWithMockNix pkgs.gnugrep pkgs.coreutils ];
            } ''
              set -euo pipefail

              # Helper: make a minimal workspace
              mkws() {
                local d="$1"
                mkdir -p "$d/.alice"
                printf '%s\n' '{ pkgs, ... }: { workspaces."t" = {}; }' > "$d/.alice/workspace.nix"
                mkdir -p "$d/target"
              }

              # Missing positional arg
              work=$(mktemp -d); mkws "$work"
              if alice add --file "$work/.alice/workspace.nix" --target "$work/target" 2>err.txt; then
                echo "FAIL: missing arg should fail"; exit 1
              fi
              grep -q "missing" err.txt

              # Unknown #name lists available
              export NIX_ADD_NAMES="alpha
beta"
              work=$(mktemp -d); mkws "$work"
              if alice add --file "$work/.alice/workspace.nix" --target "$work/target" --no-switch "path:/tmp#nope" 2>err.txt; then
                echo "FAIL: unknown #name should fail"; exit 1
              fi
              grep -q "alpha" err.txt
              grep -q "beta" err.txt
              if [ -f "$work/target/.alice/extra-modules.nix" ]; then
                echo "FAIL: manifest must not be written on error"; exit 1
              fi

              # Multiple without #name lists available
              if alice add --file "$work/.alice/workspace.nix" --target "$work/target" --no-switch "path:/tmp" 2>err.txt; then
                echo "FAIL: ambiguous should fail"; exit 1
              fi
              grep -q "alpha" err.txt

              # No workspaceModules output
              export NIX_ADD_NAMES=""
              # empty means the mock would have returned empty string; but our mock above
              # would return "sample" for empty NIX_ADD_NAMES. Force failure differently:
              # use a mock that returns empty for this case
              export NIX_ADD_FAIL=1
              work=$(mktemp -d); mkws "$work"
              if alice add --file "$work/.alice/workspace.nix" --target "$work/target" --no-switch "path:/tmp" 2>err.txt; then
                echo "FAIL: no modules should fail"; exit 1
              fi
              unset NIX_ADD_FAIL

              # Idempotent add: first add inserts the canon-marked import
              # and enable block into workspace.nix directly.
              export NIX_ADD_NAMES="sample"
              work=$(mktemp -d); mkws "$work"
              alice add --file "$work/.alice/workspace.nix" --target "$work/target" --no-switch "path:/tmp#sample" >out1.txt 2>&1
              grep -q "updated .*workspace.nix" out1.txt
              grep -q "canon:" "$work/.alice/workspace.nix"
              grep -q 'imports = \[ (builtins.getFlake "path:/tmp").workspaceModules."sample" \];' "$work/.alice/workspace.nix"
              grep -q 'workspace."sample".enable = true;' "$work/.alice/workspace.nix"
              count1=$(grep -c "canon:" "$work/.alice/workspace.nix")
              # Second add with the same canon is a no-op with a message.
              alice add --file "$work/.alice/workspace.nix" --target "$work/target" --no-switch "path:/tmp#sample" >out2.txt 2>&1
              grep -q "already added" out2.txt
              count2=$(grep -c "canon:" "$work/.alice/workspace.nix")
              if [ "$count1" != "$count2" ]; then
                echo "FAIL: idempotent add duplicated entry"; exit 1
              fi
              # The manifest indirection is gone: nothing but workspace.nix.
              if [ -e "$work/target/.alice/extra-modules.nix" ]; then
                echo "FAIL: extra-modules.nix must not be created"; exit 1
              fi
              if [ -e "$work/.alice/extra-modules.nix" ]; then
                echo "FAIL: extra-modules.nix must not be created"; exit 1
              fi
              # --no-switch does not provision.
              if [ -e "$work/target/keep.txt" ]; then
                echo "FAIL: --no-switch must not provision"; exit 1
              fi

              # Auto-init: adding into a directory without a workspace file
              # initializes one and proceeds.  The initialized file uses
              # the default workspace name, so pass --name explicitly
              # (name detection is mocked to return "t" elsewhere).
              work=$(mktemp -d)
              mkdir -p "$work/target"
              alice add --file "$work/.alice/workspace.nix" --target "$work/target" --name default --no-switch "path:/tmp#sample" >out3.txt 2>&1
              grep -q "initializing" out3.txt
              grep -q "canon:" "$work/.alice/workspace.nix"

              echo "PASS: alice-add-cli verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # alice-add-provisions
          #
          # Manifest-aware build: writing .alice/extra-modules.nix next to a
          # workspace must cause the next switch to evaluate that module.
          # Exercises the buildWorkspaceExpr extraModulesFile path through the
          # engine (mkWorkspaceConfig { extraModules = import ... }) without
          # needing `alice add` itself inside the sandbox.
          # ------------------------------------------------------------------
          alice-add-provisions =
            let
              wsModule = pkgs.writeText "alice-add-prov-ws.nix" ''
                { pkgs, ... }: { workspaces."t" = { workspace.file."base.txt".text = "base\n"; }; }
              '';
              extraMod = ./examples/upstream-flake/modules/sample.nix;
              engine = import ./modules/workspaces.nix { inherit pkgs; flakeRoot = self; };
              wsCfg = engine.mkWorkspaceConfig "t" wsModule { extraModules = [ extraMod ]; };
            in
            pkgs.runCommand "alice-add-provisions" {
              nativeBuildInputs = [ (wsCfg.provision pkgs) pkgs.gnugrep ];
            } ''
              set -euo pipefail
              target=$(mktemp -d)
              workspace-t "$target"
              test -f "$target/base.txt"
              grep -q "base" "$target/base.txt"
              echo "PASS: alice-add-provisions verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # github-enterprise-fetcher
          #
          # End-to-end exercise of lib.fetchFromGithubEnterprise, fully
          # hermetic: the "enterprise host" is a file:// fixture tree
          # shaped like the GHES tarball API path and gh is a mock
          # (mkMockGh), so building the fetcher's fixed-output derivation
          # proves the whole pipeline — auth check → netrc assembly →
          # curl fetch → unpack → archive-root strip → pinned hash —
          # with no network and no credentials.  The sentinel files must
          # sit at the top level of the fetched output.
          # ------------------------------------------------------------------
          github-enterprise-fetcher =
            let
              fetched = fetchFromGithubEnterprise {
                inherit pkgs;
                domain = "file://${gheFixtureTree}";
                owner = "my-owner";
                repo = "my-repo";
                rev = gheFixtureRev;
                # Pinned from the fixed-output derivation's `got:` hash
                # (lib.fakeHash + one build).  Stable because the
                # fixture tarball is deterministic (sorted, epoch
                # mtimes) and the install step is a rename.
                hash = "sha256-/g9O1jEx+MCYsmjzqU9t8ccG2AQHJnGGunYW3kkAjdY=";
                gh = mkMockGh "${gheFixtureTree}";
                # The mock needs no gh config; passing this skips the
                # invoking-user resolution so the check never depends
                # on the build user.
                ghConfigDir = "/var/empty";
              };
            in
            pkgs.runCommand "github-enterprise-fetcher" {} ''
              set -euo pipefail
              test -f "${fetched}/README.md"
              grep -q 'GHE fixture readme' "${fetched}/README.md"
              test -f "${fetched}/skills/demo/SKILL.md"
              grep -q 'GHE fixture skill body' "${fetched}/skills/demo/SKILL.md"
              echo "PASS: github-enterprise-fetcher verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # github-enterprise-fetcher-netrc-lifecycle
          #
          # Script-level exercise of the fetcher's builder
          # (passthru.fetchScript) against the mock gh and a mock curl,
          # each run in its own scratch TMPDIR:
          #
          #   - happy path: gh is asked auth status --json hosts,
          #     api user -q .login, and auth token --hostname <host>;
          #     curl is invoked with --netrc-file pointing at a 0600
          #     netrc whose machine/login/password lines match the gh
          #     answers and the right URL; the fixture tarball is
          #     unpacked with the archive root stripped; and the netrc
          #     (with every other temp file) is gone after the run;
          #   - failed fetch: the run exits non-zero and the netrc is
          #     still cleaned up;
          #   - unauthenticated host: the run bails before any fetch
          #     with the instructive error naming the host and the
          #     `gh auth login --hostname` remedy;
          #   - the token never appears in any captured script output.
          #
          # The fixed-output derivation behind `script` is never built
          # — only its fetchScript passthru is used — so it carries a
          # placeholder hash.
          # ------------------------------------------------------------------
          github-enterprise-fetcher-netrc-lifecycle =
            let
              mockGh = mkMockGh "mock-ghe.example.com";
              script = (fetchFromGithubEnterprise {
                inherit pkgs;
                domain = "https://mock-ghe.example.com";
                owner = "my-owner";
                repo = "my-repo";
                rev = gheFixtureRev;
                hash = pkgs.lib.fakeHash;
                gh = mockGh;
              }).fetchScript;
            in
            pkgs.runCommand "github-enterprise-fetcher-netrc-lifecycle" {
              nativeBuildInputs = [ mockGh pkgs.jq pkgs.gnutar pkgs.gnugrep ];
            } ''
              set -euo pipefail
              work=$(mktemp -d)
              scratch_ok=$(mktemp -d)
              scratch_fail=$(mktemp -d)
              scratch_bail=$(mktemp -d)

              # Mock curl: records argv, url, and the netrc facts
              # (permissions, content), then serves the fixture tarball
              # — or fails on demand.
              mkdir -p "$work/bin"
              cat > "$work/bin/curl" <<'MOCKCURL'
              #!/bin/sh
              set -eu
              printf 'argv: %s\n' "$*" >> "$CURL_MOCK_LOG"
              netrc="" out="" url=""
              while [ $# -gt 0 ]; do
                case "$1" in
                  --netrc-file) netrc="$2"; shift 2 ;;
                  -o)           out="$2";   shift 2 ;;
                  -*)           shift ;;
                  *)            url="$1";   shift ;;
                esac
              done
              {
                printf 'url: %s\n' "$url"
                printf 'netrc-perms: %s\n' "$(stat -c %a "$netrc")"
                printf 'netrc-content:\n'
                cat "$netrc"
              } >> "$CURL_MOCK_LOG"
              if [ -n "''${CURL_MOCK_FAIL:-}" ]; then exit 1; fi
              cp "$CURL_MOCK_FIXTURE" "$out"
              MOCKCURL
              chmod +x "$work/bin/curl"

              export CURL_MOCK_LOG="$work/curl.log"
              export CURL_MOCK_FIXTURE='${gheFixtureTarball}'
              export GH_MOCK_LOG="$work/gh.log"
              # Skip the invoking-user gh-config resolution: the mock
              # needs no config and the check must not depend on the
              # build user.
              export GHE_GH_CONFIG_DIR="$work/gh-config"
              export PATH="$work/bin:$PATH"

              ghe_url="https://mock-ghe.example.com/api/v3/repos/my-owner/my-repo/tarball/${gheFixtureRev}"

              # --- Happy path ------------------------------------------------
              GHE_HOST="mock-ghe.example.com" GHE_URL="$ghe_url" GHE_OUT="$work/out" \
                TMPDIR="$scratch_ok" ${script} > "$work/run-ok.log" 2>&1

              test -f "$work/out/README.md"
              grep -q 'GHE fixture readme' "$work/out/README.md"
              test -f "$work/out/skills/demo/SKILL.md"

              # gh was asked exactly the three questions.
              grep -qF 'auth status --json hosts' "$GH_MOCK_LOG"
              grep -qF 'api user -q .login' "$GH_MOCK_LOG"
              grep -qF 'auth token --hostname mock-ghe.example.com' "$GH_MOCK_LOG"

              # curl fetched the right URL with the netrc: 0600, correct lines.
              grep -qF "url: $ghe_url" "$CURL_MOCK_LOG"
              grep -qF 'netrc-perms: 600' "$CURL_MOCK_LOG"
              grep -qF 'machine mock-ghe.example.com' "$CURL_MOCK_LOG"
              grep -qF 'login mock-login' "$CURL_MOCK_LOG"
              grep -qF 'password mock-token-abcdef0123456789' "$CURL_MOCK_LOG"
              grep -qF -- '--netrc-file' "$CURL_MOCK_LOG"

              # The exit trap removed the netrc and the workdir: the
              # run's TMPDIR is empty afterwards.
              [ -z "$(ls -A "$scratch_ok")" ]

              # The token never reached the script's own output.
              ! grep -qF 'mock-token-abcdef0123456789' "$work/run-ok.log"

              # --- Failed fetch: non-zero exit, netrc still cleaned up -----
              export CURL_MOCK_FAIL=1
              if GHE_HOST="mock-ghe.example.com" GHE_URL="$ghe_url" \
                   GHE_OUT="$work/out-fail" TMPDIR="$scratch_fail" \
                   ${script} > "$work/run-fail.log" 2>&1; then
                echo "FAIL: fetch should have exited non-zero when curl fails"
                exit 1
              fi
              [ -z "$(ls -A "$scratch_fail")" ]
              ! grep -qF 'mock-token-abcdef0123456789' "$work/run-fail.log"
              unset CURL_MOCK_FAIL

              # --- Unauthenticated host: bail before any fetch --------------
              curl_calls_before=$(grep -c '^url: ' "$CURL_MOCK_LOG")
              export GH_MOCK_UNAUTH=1
              if GHE_HOST="mock-ghe.example.com" GHE_URL="$ghe_url" \
                   GHE_OUT="$work/out-bail" TMPDIR="$scratch_bail" \
                   ${script} > "$work/run-bail.log" 2>&1; then
                echo "FAIL: fetch should have bailed for an unauthenticated host"
                exit 1
              fi
              grep -qF "host 'mock-ghe.example.com' is not an authenticated gh host" "$work/run-bail.log"
              grep -qF 'gh auth login --hostname mock-ghe.example.com' "$work/run-bail.log"
              [ -z "$(ls -A "$scratch_bail")" ]
              # No fetch was attempted after the bail.
              [ "$(grep -c '^url: ' "$CURL_MOCK_LOG")" -eq "$curl_calls_before" ]
              unset GH_MOCK_UNAUTH

              echo "PASS: github-enterprise-fetcher-netrc-lifecycle verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # github-enterprise-fetcher-user-token
          #
          # Script-level exercise of the fetcher's token-file mode
          # (passthru.fetchScript) against the mock gh and a mock curl:
          #
          #   - happy path: with GHE_TOKEN_PATH_ENV_VAR naming a
          #     variable that holds the path to a token file, gh is
          #     asked api user -q .login (and never auth status or
          #     auth token) with the token from the file supplied
          #     through GH_ENTERPRISE_TOKEN (asserted by the mock);
          #     curl fetches with a 0600 netrc whose login is the
          #     mock's identification answer and whose password is the
          #     token from the file; the netrc (with every other temp
          #     file) is gone after the run; the token never appears
          #     in captured output;
          #   - bail paths, each exiting non-zero with its instructive
          #     message and no tarball request: the named variable
          #     unset, the token file missing or empty, a ghs_ or ghr_
          #     token family, and an identification failure.
          #
          # The fixed-output derivation behind `script` is never built
          # — only its fetchScript passthru is used — so it carries a
          # placeholder hash.  The derivation-level impureEnvVars
          # wiring is covered by the manual real-host recipe in
          # docs/TESTING.md (the value comes from the environment of
          # the process invoking the build, which a check cannot
          # hermetically provide).
          # ------------------------------------------------------------------
          github-enterprise-fetcher-user-token =
            let
              mockGh = mkMockGh "mock-ghe.example.com";
              script = (fetchFromGithubEnterprise {
                inherit pkgs;
                domain = "https://mock-ghe.example.com";
                owner = "my-owner";
                repo = "my-repo";
                rev = gheFixtureRev;
                hash = pkgs.lib.fakeHash;
                gh = mockGh;
                userAccessTokenPathEnvVar = "GHE_TEST_TOKEN_FILE";
              }).fetchScript;
            in
            pkgs.runCommand "github-enterprise-fetcher-user-token" {
              nativeBuildInputs = [ mockGh pkgs.jq pkgs.gnutar pkgs.gnugrep ];
            } ''
              set -euo pipefail
              work=$(mktemp -d)
              scratch_ok=$(mktemp -d)
              scratch_bail=$(mktemp -d)

              # Mock curl (the netrc-lifecycle precedent): records
              # argv, url, and the netrc facts, then serves the
              # fixture tarball.
              mkdir -p "$work/bin"
              cat > "$work/bin/curl" <<'MOCKCURL'
              #!/bin/sh
              set -eu
              printf 'argv: %s\n' "$*" >> "$CURL_MOCK_LOG"
              netrc="" out="" url=""
              while [ $# -gt 0 ]; do
                case "$1" in
                  --netrc-file) netrc="$2"; shift 2 ;;
                  -o)           out="$2";   shift 2 ;;
                  -*)           shift ;;
                  *)            url="$1";   shift ;;
                esac
              done
              {
                printf 'url: %s\n' "$url"
                printf 'netrc-perms: %s\n' "$(stat -c %a "$netrc")"
                printf 'netrc-content:\n'
                cat "$netrc"
              } >> "$CURL_MOCK_LOG"
              cp "$CURL_MOCK_FIXTURE" "$out"
              MOCKCURL
              chmod +x "$work/bin/curl"

              export CURL_MOCK_LOG="$work/curl.log"
              export CURL_MOCK_FIXTURE='${gheFixtureTarball}'
              export GH_MOCK_LOG="$work/gh.log"
              # The mock gh asserts the script exported the token it
              # read from the file when identifying (the token itself
              # is never logged).
              export GH_MOCK_EXPECT_TOKEN='gho_mock-token-file-credential'
              export PATH="$work/bin:$PATH"

              # The token file stands in for a CI-provisioned user
              # access token; GHE_TEST_TOKEN_FILE is the "impure"
              # variable naming its path.
              token_file="$work/token"
              printf '%s\n' 'gho_mock-token-file-credential' > "$token_file"

              ghe_url="https://mock-ghe.example.com/api/v3/repos/my-owner/my-repo/tarball/${gheFixtureRev}"

              # --- Happy path ------------------------------------------------
              # Note GHE_TEST_TOKEN_FILE rides the per-command
              # environment exactly like the impureEnvVars-injected
              # variable does in a real build.
              GHE_TEST_TOKEN_FILE="$token_file" \
                GHE_TOKEN_PATH_ENV_VAR=GHE_TEST_TOKEN_FILE \
                GHE_HOST="mock-ghe.example.com" GHE_URL="$ghe_url" \
                GHE_OUT="$work/out" TMPDIR="$scratch_ok" \
                ${script} > "$work/run-ok.log" 2>&1

              test -f "$work/out/README.md"
              grep -q 'GHE fixture readme' "$work/out/README.md"
              test -f "$work/out/skills/demo/SKILL.md"

              # gh identified the token's user; the stored-config
              # surface (auth status / auth token) was never touched.
              grep -qF 'api user -q .login' "$GH_MOCK_LOG"
              ! grep -qF 'auth status' "$GH_MOCK_LOG"
              ! grep -qF 'auth token' "$GH_MOCK_LOG"

              # curl fetched the right URL with the netrc: 0600, login
              # from the identification, password = the token.
              grep -qF "url: $ghe_url" "$CURL_MOCK_LOG"
              grep -qF 'netrc-perms: 600' "$CURL_MOCK_LOG"
              grep -qF 'machine mock-ghe.example.com' "$CURL_MOCK_LOG"
              grep -qF 'login mock-login' "$CURL_MOCK_LOG"
              grep -qF 'password gho_mock-token-file-credential' "$CURL_MOCK_LOG"
              grep -qF -- '--netrc-file' "$CURL_MOCK_LOG"

              # The exit trap removed every temp file.
              [ -z "$(ls -A "$scratch_ok")" ]

              # The token never reached the script's own output.
              ! grep -qF 'gho_mock-token-file-credential' "$work/run-ok.log"

              # --- Bails: non-zero, instructive, no fetch, clean ----------
              # expect_bail <run-log> <message needle> — runs the
              # script with the currently exported GHE_TEST_TOKEN_FILE
              # and asserts the bail: non-zero exit, the instructive
              # message, no tarball request, and a clean TMPDIR.
              expect_bail() {
                local log="$1" needle="$2" before
                before=$(grep -c '^url: ' "$CURL_MOCK_LOG" || true)
                if GHE_TOKEN_PATH_ENV_VAR=GHE_TEST_TOKEN_FILE \
                     GHE_HOST="mock-ghe.example.com" GHE_URL="$ghe_url" \
                     GHE_OUT="$work/out-bail" TMPDIR="$scratch_bail" \
                     ${script} > "$log" 2>&1; then
                  echo "FAIL: fetch should have bailed ($needle)"
                  exit 1
                fi
                grep -qF "$needle" "$log"
                [ "$(grep -c '^url: ' "$CURL_MOCK_LOG" || true)" -eq "$before" ]
                [ -z "$(ls -A "$scratch_bail")" ]
              }

              # 1. The named variable is unset (never exported).
              expect_bail "$work/run-bail-unset.log" \
                "environment variable 'GHE_TEST_TOKEN_FILE'"

              # 2. The token file is missing.
              export GHE_TEST_TOKEN_FILE="$work/no-such-token"
              expect_bail "$work/run-bail-missing.log" \
                "token file '$work/no-such-token'"

              # 3. The token file is empty.
              : > "$work/empty-token"
              export GHE_TEST_TOKEN_FILE="$work/empty-token"
              expect_bail "$work/run-bail-empty.log" \
                "token file '$work/empty-token' is empty"

              # 4. ghs_ installation token: not a user identity.
              printf '%s\n' 'ghs_installation-token' > "$work/ghs-token"
              export GHE_TEST_TOKEN_FILE="$work/ghs-token"
              expect_bail "$work/run-bail-ghs.log" \
                'GitHub App installation token'

              # 5. ghr_ refresh token: not an access token.
              printf '%s\n' 'ghr_refresh-token' > "$work/ghr-token"
              export GHE_TEST_TOKEN_FILE="$work/ghr-token"
              expect_bail "$work/run-bail-ghr.log" \
                'refresh token'

              # 6. Identification failure: invalid or expired token.
              export GHE_TEST_TOKEN_FILE="$token_file"
              export GH_MOCK_API_USER_FAIL=1
              expect_bail "$work/run-bail-identify.log" \
                "could not identify the token's user"
              unset GH_MOCK_API_USER_FAIL

              echo "PASS: github-enterprise-fetcher-user-token verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # github-enterprise-fetcher-mode-normalization
          #
          # GitHub Enterprise archive entries carry group-writable
          # modes (dirs 0775, files 0664), and Nix rejects group/world-
          # writable build outputs before canonicalisation ("suspicious
          # ownership or permission … rejecting this build output") —
          # so a fetch whose build runs as root (tar restores archived
          # modes verbatim) fails at registration while the same fetch
          # passes for a non-root user, whose umask masks the bits.
          # This check proves the fetch script normalizes the modes
          # itself: the fixture tarball carries group-writable entries,
          # the script runs with umask 000 (nothing else could mask
          # them), and the installed output must carry no group/other
          # write bits.  Write bits are not part of the NAR hash, so
          # the normalization cannot change the pinned output path.
          # ------------------------------------------------------------------
          github-enterprise-fetcher-mode-normalization =
            let
              mockGh = mkMockGh "mock-ghe.example.com";
              script = (fetchFromGithubEnterprise {
                inherit pkgs;
                domain = "https://mock-ghe.example.com";
                owner = "my-owner";
                repo = "my-repo";
                rev = gheFixtureRev;
                hash = pkgs.lib.fakeHash;
                gh = mockGh;
                userAccessTokenPathEnvVar = "GHE_TEST_TOKEN_FILE";
              }).fetchScript;
              # A fixture tarball whose entries are group-writable,
              # exactly as real GHES tarballs are.  Not hash-pinned,
              # so it does not need to be deterministic.
              groupWritableTarball = pkgs.runCommand "ghe-group-writable-tarball" {
                nativeBuildInputs = [ pkgs.gnutar pkgs.gzip ];
              } ''
                root="my-owner-my-repo-${gheFixtureRev}"
                mkdir -p "$root/skills/demo"
                printf '%s\n' 'mode fixture readme' > "$root/README.md"
                printf '%s\n' 'mode fixture skill body' > "$root/skills/demo/SKILL.md"
                tar --mode=go+w -C . -cf - "$root" | gzip -n > "$out"
              '';
            in
            pkgs.runCommand "github-enterprise-fetcher-mode-normalization" {
              nativeBuildInputs = [ mockGh pkgs.gnutar pkgs.gnugrep pkgs.findutils ];
            } ''
              set -euo pipefail
              work=$(mktemp -d)

              # Mock curl (the user-token precedent, minus the netrc
              # logging): serves the group-writable fixture.
              mkdir -p "$work/bin"
              cat > "$work/bin/curl" <<'MOCKCURL'
              #!/bin/sh
              set -eu
              out=""
              while [ $# -gt 0 ]; do
                case "$1" in
                  -o) out="$2"; shift 2 ;;
                  *)  shift ;;
                esac
              done
              cp "$CURL_MOCK_FIXTURE" "$out"
              MOCKCURL
              chmod +x "$work/bin/curl"

              export CURL_MOCK_FIXTURE='${groupWritableTarball}'
              export PATH="$work/bin:$PATH"

              token_file="$work/token"
              printf '%s\n' 'gho_mock-token-file-credential' > "$token_file"
              export GHE_TEST_TOKEN_FILE="$token_file"
              # The derivation's buildCommand exports this switch; a
              # check driving fetchScript directly sets it itself (the
              # user-token check precedent).
              export GHE_TOKEN_PATH_ENV_VAR=GHE_TEST_TOKEN_FILE

              # umask 000 inside the subshell: without the script's own
              # normalization, tar installs the archived group-writable
              # modes verbatim — this is what a root build does (a
              # non-root build's umask would mask them).  The check's
              # own $out is touched outside the subshell, with the
              # builder's normal umask.
              (
                umask 000
                GHE_HOST="mock-ghe.example.com" \
                GHE_URL="https://mock-ghe.example.com/api/v3/repos/my-owner/my-repo/tarball/${gheFixtureRev}" \
                GHE_OUT="$work/out" \
                  ${script} > "$work/run.log" 2>&1
              )

              test -f "$work/out/README.md"
              grep -q 'mode fixture readme' "$work/out/README.md"
              test -f "$work/out/skills/demo/SKILL.md"
              grep -q 'mode fixture skill body' "$work/out/skills/demo/SKILL.md"

              # No group/other write bits anywhere in the output.
              if [ -n "$(find "$work/out" -perm /go+w -print -quit)" ]; then
                echo "FAIL: group/world-writable entries in the fetched output:" >&2
                find "$work/out" -perm /go+w -ls >&2
                exit 1
              fi

              echo "PASS: github-enterprise-fetcher-mode-normalization verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # credentialed-mcp-server-eval
          #
          # Evaluation-time validation for the mkCredentialedMcpServer
          # wrapper: a valid call yields a store-path command with
          # args/env/alwaysAllow preserved; invalid calls (url server,
          # missing command, env collision, duplicate name, empty
          # helperCommand) throw; list-form helperCommand and static env
          # passthrough are covered as well.
          # ------------------------------------------------------------------
          credentialed-mcp-server-eval =
            let
              mkCred = import ./lib/mkCredentialedMcpServer.nix pkgs;
              mkE = args: builtins.tryEval (let r = mkCred args; in r.command);
              okStdio = mkE {
                mcpServer = {
                  command = "/bin/sh";
                  args    = [ "-c" "echo hi" ];
                  env     = { STATIC_A = "v"; };
                  alwaysAllow = [ "tool_alpha" ];
                };
                credentialHelper = {
                  helperCommand = "op read";
                  credentials   = [{ name = "TOK"; identifier = "op://V/I/field"; }];
                };
              };
              okListForm = mkE {
                mcpServer = { command = "/bin/sh"; };
                credentialHelper = {
                  helperCommand = [ "op" "read" ];
                  credentials   = [{ name = "TOK"; identifier = "op://V/I/field"; }];
                };
              };
              failUrl = mkE {
                mcpServer = { command = "/bin/sh"; url = "https://x"; };
                credentialHelper = { helperCommand = "op read"; credentials = [{ name = "TOK"; identifier = "id"; }]; };
              };
              failNoCmd = mkE {
                mcpServer = {};
                credentialHelper = { helperCommand = "op read"; credentials = [{ name = "TOK"; identifier = "id"; }]; };
              };
              failCollision = mkE {
                mcpServer = { command = "/bin/sh"; env = { TOK = "static"; }; };
                credentialHelper = { helperCommand = "op read"; credentials = [{ name = "TOK"; identifier = "id"; }]; };
              };
              failDup = mkE {
                mcpServer = { command = "/bin/sh"; };
                credentialHelper = {
                  helperCommand = "op read";
                  credentials = [{ name = "TOK"; identifier = "id1"; } { name = "TOK"; identifier = "id2"; }];
                };
              };
              failEmptyHelper = mkE {
                mcpServer = { command = "/bin/sh"; };
                credentialHelper = { helperCommand = ""; credentials = [{ name = "TOK"; identifier = "id"; }]; };
              };
              failEmptyName = mkE {
                mcpServer = { command = "/bin/sh"; };
                credentialHelper = { helperCommand = "op read"; credentials = [{ name = ""; identifier = "id"; }]; };
              };
              checks =
                assert okStdio.success;
                assert okListForm.success;
                assert !failUrl.success;
                assert !failNoCmd.success;
                assert !failCollision.success;
                assert !failDup.success;
                assert !failEmptyHelper.success;
                assert !failEmptyName.success;
                assert pkgs.lib.hasPrefix "/nix/store/" okStdio.value;
                let
                  okEntry = mkCred {
                    mcpServer = {
                      command = "/bin/sh";
                      args    = [ "-c" "echo hi" ];
                      env     = { STATIC_A = "v"; };
                      alwaysAllow = [ "tool_alpha" ];
                    };
                    credentialHelper = {
                      helperCommand = "op read";
                      credentials   = [{ name = "TOK"; identifier = "op://V/I/field"; }];
                    };
                  };
                in
                assert okEntry.args        == [ "-c" "echo hi" ];
                assert okEntry.env        == { STATIC_A = "v"; };
                assert okEntry.alwaysAllow == [ "tool_alpha" ];
                true;
            in
            assert checks;
            pkgs.runCommand "credentialed-mcp-server-eval" {} "touch $out";

          # ------------------------------------------------------------------
          # credentialed-mcp-server-end-to-end
          #
          # Provision through aliceLib.mkCredentialedMcpServer (proving
          # _module.args injection) with mocked helpers, assert secret
          # safety (sentinel absent from provisioned tree, identifiers
          # present), then execute the rendered launch line and prove
          # newline stripping, env/args passthrough, and the failing-helper
          # named error message.
          # ------------------------------------------------------------------
          credentialed-mcp-server-end-to-end =
            let
              sentinel = "CRED-E2E-SENTINEL-9fK3t7qZ";
              ident    = "op://Patents/Test/item-field";
              ident2   = "op://Patents/Test/item-field-2";
              e2eEngine = import ./modules/workspaces.nix {
                inherit pkgs;
                flakeRoot = self;
              };
              e2eCapBin = pkgs.writeShellScriptBin "capture-env" ''
                printf '%s' "''${USPTO_API_KEY:-}"  > "''${ENV_DUMP:?}"
                printf '%s' "''${STAT_ENV:-}"     > "''${ENV2_DUMP:?}"
                printf '%s\n' "$@"                > "''${ARGS_DUMP:?}"
              '';
              e2eAgentModule = pkgs.writeText "e2e-agent.nix" ''
                { pkgs, aliceLib, ... }:
                {
                  config.workspace.agent.mcpServers."patent-mcp" =
                    aliceLib.mkCredentialedMcpServer {
                      helperPackage = pkgs.writeShellScriptBin "mock-cred" "printf '%s\\n' '${sentinel}'";
                      mcpServer = {
                        command = "${e2eCapBin}/bin/capture-env";
                        args    = [ "--verbose" ];
                        env     = { STATIC_FLAG = "flag-v"; };
                      };
                      credentialHelper = {
                        helperCommand = "mock-cred";
                        credentials = [
                          { name = "USPTO_API_KEY"; identifier = "${ident}"; }
                          { name = "STAT_ENV";      identifier = "${ident2}"; }
                        ];
                      };
                    };
                }
              '';
              e2eWs = e2eEngine.mkWorkspaceConfig "e2e-test" (pkgs.writeText "e2e-ws.nix" ''
                { ... }:
                { workspaces."e2e-test" = {
                    extraModules = [ ${e2eAgentModule} ];
                    workspace.native = true;
                    workspace.harnesses = [ "bob" "claude" "opencode" ];
                  };
                }
              '') {};
              failAgentModule = pkgs.writeText "fail-agent.nix" ''
                { pkgs, aliceLib, ... }:
                {
                  config.workspace.agent.mcpServers."patent-mcp" =
                    aliceLib.mkCredentialedMcpServer {
                      helperPackage = pkgs.writeShellScriptBin "failing-cred" "exit 2";
                      mcpServer = { command = "/bin/true"; };
                      credentialHelper = {
                        helperCommand = "failing-cred";
                        credentials   = [{ name = "USPTO_API_KEY"; identifier = "op://V/I/f"; }];
                      };
                    };
                }
              '';
              failWs = e2eEngine.mkWorkspaceConfig "fail-test" (pkgs.writeText "fail-ws.nix" ''
                { ... }:
                { workspaces."fail-test" = {
                    extraModules = [ ${failAgentModule} ];
                    workspace.native = true;
                    workspace.harnesses = [ "bob" ];
                  };
                }
              '') {};
            in
            pkgs.runCommand "credentialed-mcp-server-end-to-end" {
              nativeBuildInputs = [ pkgs.jq e2eCapBin (e2eWs.provision pkgs) (failWs.provision pkgs) ];
            } ''
              set -euo pipefail
              target=$(mktemp -d)
              workspace-e2e-test "$target" > /dev/null
              # Identifiers are baked into the launcher store path (referenced by mcp.json), not as separate files
              launcher_pre="$(jq -r '.mcpServers."patent-mcp".command' "$target/.bob/mcp.json")"
              grep -qF '${ident}'  "$launcher_pre" || { echo "FAIL: identifier ${ident} not in launcher"; exit 1; }
              grep -qF '${ident2}' "$launcher_pre" || { echo "FAIL: identifier ${ident2} not in launcher"; exit 1; }
              if grep -rqF '${sentinel}' "$target"; then echo "FAIL: SENTINEL leaked into provisioned tree"; exit 1; fi
              launcher="$(jq -r '.mcpServers."patent-mcp".command' "$target/.bob/mcp.json")"
              test -x "$launcher"
              grep -qF '${ident}' "$launcher" || { echo "FAIL: identifier not in launcher"; exit 1; }
              if grep -qF '${sentinel}' "$launcher"; then echo "FAIL: SENTINEL leaked into launcher"; exit 1; fi
              grep -qF '"STATIC_FLAG":"flag-v"' "$target/.bob/mcp.json" || { echo "FAIL: static env missing"; cat "$target/.bob/mcp.json"; exit 1; }
              for f in .bob/mcp.json .mcp.json; do
                grep -qF -- '--verbose' "$target/$f" || { echo "FAIL: args missing in $f"; exit 1; }
              done
              grep -qF -- '--verbose' "$target/.opencode/opencode.json" || { echo "FAIL: opencode args"; exit 1; }
              echo "[e2e] invoking launcher…"
              env_dump=$(mktemp); args_dump=$(mktemp); env2_dump=$(mktemp)
              ENV_DUMP="$env_dump" ARGS_DUMP="$args_dump" ENV2_DUMP="$env2_dump" \
                "$launcher" --verbose
              test "$(cat "$env_dump")"    = "${sentinel}" || { echo "FAIL: USPTO_API_KEY got=$(cat "$env_dump")"; exit 1; }
              test "$(cat "$env2_dump")"   = "${sentinel}" || { echo "FAIL: STAT_ENV got=$(cat "$env2_dump")"; exit 1; }
              grep -qF -- '--verbose' "$args_dump" || { echo "FAIL: mcp args not in launch line"; exit 1; }
              echo "[e2e] launch line OK"
              fail_target=$(mktemp -d)
              workspace-fail-test "$fail_target" > /dev/null
              fail_launcher="$(jq -r '.mcpServers."patent-mcp".command' "$fail_target/.bob/mcp.json")"
              err="$(ENV_DUMP=/dev/null ARGS_DUMP=/dev/null ENV2_DUMP=/dev/null "$fail_launcher" 2>&1 || true)"
              printf '%s' "$err" | grep -qF 'credential helper failed for USPTO_API_KEY' || { echo "FAIL: error message missing name: $err"; exit 1; }
              printf '%s' "$err" | grep -qF 'op://V/I/f' || { echo "FAIL: error missing identifier: $err"; exit 1; }
              if printf '%s' "$err" | grep -qF '${sentinel}'; then echo "FAIL: error leaked SENTINEL"; exit 1; fi
              echo "PASS: credentialed-mcp-server verified"
              touch $out
            '';
        }
        # The opencode-registration check drives the packaged OpenCode CLI,
        # which is only built for x86_64-linux (Bun-compiled ELF).
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {

          # ------------------------------------------------------------------
          # opencode-registration
          #
          # Provisions the wsOpenCodeRegistration fixture — skills, rules,
          # and MCP servers declared once through workspace.opencode.* and
          # once through workspace.agent.* fanned out via
          # workspace.harnesses — into a temporary target, then verifies
          # the deployment against the REAL OpenCode CLI (1.19.5):
          #
          #   - `opencode mcp list` reports every provisioned MCP server
          #     by name (the stdio commands fail the handshake instantly
          #     and the remote host does not resolve; offline every server
          #     still lists with a failed status and the command exits 0);
          #   - `opencode debug skill` reports both skills with locations
          #     under the provisioned .opencode/skills/;
          #   - `opencode debug config` resolves alice's generated
          #     .opencode/opencode.json: both rule paths in `instructions`
          #     (sorted) and both stdio servers with exact command arrays
          #     and environment, plus the remote url (header values are
          #     redacted by the CLI itself — only names are asserted);
          #   - replaying a fixture server through `opencode mcp add` in
          #     the scratch HOME yields a server entry structurally
          #     identical to the one alice rendered (OpenCode's own
          #     storage format);
          #   - the generated config sits at .opencode/opencode.json and
          #     no root opencode.json exists.
          #
          # OpenCode runs offline with a scratch HOME (it needs a
          # writable home for its state locks under
          # ~/.local/state/opencode) and reads the project config by
          # walking up from the cwd, so the check cds into the target.
          # ------------------------------------------------------------------
          opencode-registration =
            let ws = mkEngine {} "oc-reg" wsOpenCodeRegistration; in
            pkgs.runCommand "opencode-registration" {
              nativeBuildInputs = [ ws self.packages.${system}.opencode pkgs.python3 ];
            } ''
              set -euo pipefail
              target=$(mktemp -d)
              scratch=$(mktemp -d)
              export HOME="$scratch"
              cd "$target"

              workspace-oc-reg "$target" > /dev/null

              # File placement: alice's generated config lives inside the
              # .opencode/ tree; no root opencode.json is created.
              test -f "$target/.opencode/opencode.json"
              test ! -e "$target/opencode.json"

              # Skills and rules at the loader's canonical paths, deployed
              # by both declaration syntaxes, nested files included.
              test -f "$target/.opencode/skills/my-skill/SKILL.md"
              test -f "$target/.opencode/skills/my-skill/references/nested.md"
              test -f "$target/.opencode/skills/agent-skill/SKILL.md"
              test -f "$target/.opencode/skills/agent-skill/references/nested.md"
              grep -q 'namespaced rule text' "$target/.opencode/rule/namespaced-rule.md"
              grep -q 'agent rule text'     "$target/.opencode/rule/agent-rule.md"

              # MCP registration, reported by the real OpenCode CLI.
              list=$(opencode mcp list)
              printf '%s\n' "$list" | grep -qF 'namespaced-server'
              printf '%s\n' "$list" | grep -qF 'agent-server'
              printf '%s\n' "$list" | grep -qF 'remote-server'

              # Skills and config as loaded by the real OpenCode.
              opencode debug skill > skills.json
              opencode debug config > config.json
              python3 - skills.json config.json <<'PYEOF'
import json, sys
skills = json.load(open(sys.argv[1]))
by_name = {s["name"]: s for s in skills}
for name in ("my-skill", "agent-skill"):
    assert name in by_name, "skill %s not loaded: %r" % (name, sorted(by_name))
    # debug skill reports absolute locations.
    assert by_name[name]["location"].endswith(
        ".opencode/skills/%s/SKILL.md" % name), by_name[name]["location"]
config = json.load(open(sys.argv[2]))
assert config["instructions"] == [
    ".opencode/rule/agent-rule.md",
    ".opencode/rule/namespaced-rule.md",
], config["instructions"]
assert config["mcp"]["namespaced-server"] == {
    "type": "local",
    "command": ["/bin/sh", "-c", "exit 1"],
    "environment": {"OC_NAMESPACED": "yes"},
}, config["mcp"]["namespaced-server"]
assert config["mcp"]["agent-server"] == {
    "type": "local",
    "command": ["/bin/sh", "-c", "exit 1"],
    "environment": {"OC_AGENT": "yes"},
}, config["mcp"]["agent-server"]
assert config["mcp"]["remote-server"]["url"] == "https://example.invalid/mcp"
# Header values are redacted by debug config; the name survives.
assert "Authorization" in config["mcp"]["remote-server"]["headers"]
assert config["mcp"]["remote-server"]["headers"]["Authorization"] != "Bearer oc-secret"
print("debug skill + debug config assertions OK")
PYEOF

              # Round-trip: OpenCode's own `mcp add` writes the same server
              # structure alice rendered into .opencode/opencode.json.
              opencode mcp add namespaced-server --env OC_NAMESPACED=yes -- /bin/sh -c 'exit 1' > /dev/null
              python3 - "$target/.opencode/opencode.json" "$scratch/.config/opencode/opencode.jsonc" <<'PYEOF'
import json, sys
alice = json.load(open(sys.argv[1]))["mcp"]["namespaced-server"]
oc = json.load(open(sys.argv[2]))["mcp"]["namespaced-server"]
assert alice == oc, "structure mismatch:\nalice:     %r\nopencode: %r" % (alice, oc)
print("opencode mcp add output matches alice's rendering")
PYEOF

              echo "PASS: opencode-registration verified"
              touch $out
            '';

          # ------------------------------------------------------------------
          # claude-registration
          #
          # Provisions the wsClaudeRegistration fixture — skills, rules,
          # and MCP servers declared once through workspace.claude.* and
          # once through workspace.agent.* fanned out via
          # workspace.harnesses — into a temporary target, then verifies
          # the deployment against the REAL Claude Code CLI (2.1.318):
          #
          #   - `claude --version` prints the pinned version (proving the
          #     unmodified Bun ELF + glibc-loader wrapper runs here);
          #   - `claude mcp list` reports every provisioned MCP server
          #     with its command line or url (project servers in an
          #     untrusted folder are listed pending approval without any
          #     connection attempt — deterministic offline, exit 0; only
          #     names and commands are asserted, never the status glyph
          #     or prose, which vary by approval state);
          #   - `claude mcp get` reports the exact command, args, and env
          #     of the stdio servers and the remote url with header
          #     names;
          #   - replaying the fixture servers through
          #     `claude mcp add --scope project` in a scratch directory
          #     yields .mcp.json entries structurally identical to
          #     alice's rendering (Claude Code's writer marks stdio
          #     entries with an explicit `"type": "stdio"`; alice's
          #     typeless form is the documented stdio default, so the
          #     comparison drops the marker — http entries match
          #     exactly);
          #   - skills and rules sit at .claude/skills/ and .claude/rules/
          #     with the fixture content (Claude Code offers no
          #     non-authenticating skills or rules listing to ask —
          #     filesystem-only assertions, bob's precedent).
          #
          # Claude Code runs offline with a scratch HOME (it writes
          # ~/.claude.json and ~/.claude/backups/),
          # ANTHROPIC_API_KEY/ANTHROPIC_AUTH_TOKEN/
          # CLAUDE_CODE_OAUTH_TOKEN unset, and
          # CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 plus
          # DISABLE_TELEMETRY=1 pinning away nonessential traffic.  It
          # reads the project-scope .mcp.json by walking up from the
          # cwd, so the check cds into the target.
          # ------------------------------------------------------------------
          claude-registration =
            let ws = mkEngine {} "cl-reg" wsClaudeRegistration; in
            pkgs.runCommand "claude-registration" {
              nativeBuildInputs = [ ws self.packages.${system}.claude pkgs.python3 ];
            } ''
              set -euo pipefail
              target=$(mktemp -d)
              scratch=$(mktemp -d)
              export HOME="$scratch"
              unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN
              export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
              export DISABLE_TELEMETRY=1
              cd "$target"

              workspace-cl-reg "$target" > /dev/null

              # Version — proves the unmodified ELF + loader wrapper
              # runs in the sandbox.
              vout=$(claude --version)
              printf '%s\n' "$vout" | grep -q '2\.1\.318'

              # Skills and rules at the loader's canonical paths, deployed
              # by both declaration syntaxes, nested files included.
              test -f "$target/.claude/skills/my-skill/SKILL.md"
              test -f "$target/.claude/skills/my-skill/references/nested.md"
              test -f "$target/.claude/skills/agent-skill/SKILL.md"
              test -f "$target/.claude/skills/agent-skill/references/nested.md"
              grep -q 'namespaced rule text' "$target/.claude/rules/namespaced-rule.md"
              grep -q 'agent rule text'     "$target/.claude/rules/agent-rule.md"

              # MCP registration, reported by the real Claude Code CLI:
              # untrusted-folder project servers list pending approval
              # without connecting (offline-deterministic, exit 0).  Only
              # names and command lines are asserted — never the status
              # glyph or prose.
              list=$(claude mcp list)
              printf '%s\n' "$list" | grep -qF 'namespaced-server: /bin/sh -c exit 1'
              printf '%s\n' "$list" | grep -qF 'agent-server: /bin/sh -c exit 1'
              printf '%s\n' "$list" | grep -qF 'remote-server: https://example.invalid/mcp (HTTP)'

              # Exact server detail as loaded by the real Claude Code.
              get=$(claude mcp get namespaced-server)
              printf '%s\n' "$get" | grep -qF 'Command: /bin/sh'
              printf '%s\n' "$get" | grep -qF 'Args: -c exit 1'
              printf '%s\n' "$get" | grep -qF 'CL_NAMESPACED=yes'
              geta=$(claude mcp get agent-server)
              printf '%s\n' "$geta" | grep -qF 'Command: /bin/sh'
              printf '%s\n' "$geta" | grep -qF 'Args: -c exit 1'
              printf '%s\n' "$geta" | grep -qF 'CL_AGENT=yes'
              getr=$(claude mcp get remote-server)
              printf '%s\n' "$getr" | grep -qF 'https://example.invalid/mcp'
              printf '%s\n' "$getr" | grep -qF 'Authorization'

              # Round-trip: Claude Code's own `mcp add --scope project`
              # writes .mcp.json entries structurally identical to
              # alice's rendering.
              roundtrip=$(mktemp -d)
              cd "$roundtrip"
              claude mcp add --scope project namespaced-server -e CL_NAMESPACED=yes -- /bin/sh -c 'exit 1' > /dev/null
              claude mcp add --scope project --transport http remote-server https://example.invalid/mcp --header 'Authorization: Bearer claude-secret' > /dev/null
              python3 - "$target/.mcp.json" "$roundtrip/.mcp.json" <<'PYEOF'
import json, sys
alice = json.load(open(sys.argv[1]))["mcpServers"]
cc = json.load(open(sys.argv[2]))["mcpServers"]
# Claude Code's writer marks stdio entries with an explicit "type":
# "stdio"; alice's typeless form is the documented stdio default ("an
# entry with no type is a stdio server").  Compare with the marker
# dropped; http entries must match exactly.
cc_stdio = dict(cc["namespaced-server"]); cc_stdio.pop("type", None)
assert alice["namespaced-server"] == cc_stdio, (alice["namespaced-server"], cc_stdio)
assert alice["remote-server"] == cc["remote-server"], (alice["remote-server"], cc["remote-server"])
print("claude mcp add output matches alice's .mcp.json")
PYEOF

              echo "PASS: claude-registration verified"
              touch $out
            '';
        }
      );

      apps = forEachSystem (system: {
        # The alice CLI — imperative workspace provisioning.
        alice = {
          type    = "app";
          program = "${self.packages.${system}.alice}/bin/alice";
        };

        # The sample workspace app — the canonical starting point for new consumers.
        workspace-sample-workspace = {
          type    = "app";
          program = "${self.packages.${system}.workspace-sample-workspace}/bin/workspace-sample-workspace";
        };

        workspace-sample-workspace-print = {
          type    = "app";
          program = "${self.packages.${system}.workspace-sample-workspace-print}/bin/workspace-sample-workspace-print";
        };

        # The extended workspace app — shows override/extension in action.
        workspace-extended-workspace = {
          type    = "app";
          program = "${self.packages.${system}.workspace-extended-workspace}/bin/workspace-extended-workspace";
        };

        workspace-extended-workspace-print = {
          type    = "app";
          program = "${self.packages.${system}.workspace-extended-workspace-print}/bin/workspace-extended-workspace-print";
        };

        default = {
          type    = "app";
          program = "${self.packages.${system}.workspace-sample-workspace}/bin/workspace-sample-workspace";
        };
      });
    };
}
