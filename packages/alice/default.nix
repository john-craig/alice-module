# packages/alice/default.nix
#
# The `alice` command-line tool.
#
# Inspired by `home-manager` and `nixos-rebuild`, alice is the imperative
# front-end for the alice-module workspace system.  Rather than building a
# pre-baked workspace derivation at `nix build` time, it accepts a
# workspace.nix file and a target directory at *runtime* and provisions the
# directory on the spot — the workspace evaluation still happens in a Nix
# sandbox, but is driven by the user's local file.
#
# Usage
# -----
#   alice init [--target <dir>]
#   alice switch
#   alice switch --file ./my-workspace.nix --target /path/to/dir
#   alice switch --file ./my-workspace.nix --name my-ws --target .
#
# Subcommands
# -----------
#   init      Create a .alice/workspace.nix starter file in the target directory.
#             Options:
#               -t, --target    <dir>    Directory to initialise (defaults to .).
#               -f, --force              Overwrite an existing workspace.nix.
#
#   switch    Evaluate the workspace file and provision the target directory.
#             Defaults: --file .alice/workspace.nix  --target .
#             Options:
#               -f, --file      <file>   Path to the workspace.nix module file.
#               -t, --target    <dir>    Target directory to provision.
#               -n, --name      <name>   Workspace name key inside the file.
#                                        If omitted, the first key in
#                                        `workspaces` is used automatically.
#               -s, --system    <sys>    Nix system string (defaults to
#                                        builtins.currentSystem).
#
# How it works
# ------------
# The engine directory (modules/, containing workspaces.nix and its
# harnesses/ imports) is embedded into the derivation at build time via
# pkgs.writeText — the Nix string interpolation below copies the whole tree
# into the store, so the engine's relative imports keep working.  The store
# path of the embedded build-helper expression and engine tree are baked
# into the shell script.
#
# At runtime `alice switch`:
#   1. Resolves the workspace name (auto-detected or explicit).
#   2. Runs `nix build --impure -f alice-build-workspace.nix --arg workspaceFile …`
#      to produce the workspace provisioning derivation.  All variable data is
#      passed via --arg / --argstr so no shell variable appears inside a Nix
#      expression string.
#   3. Runs the produced `workspace-<name>` script against the target directory.

{ pkgs, workspacesDir }:

let
  lib = pkgs.lib;

  # ---------------------------------------------------------------------------
  # alice-build-workspace.nix
  #
  # Used at runtime as:
  #   nix build --impure --no-link --print-out-paths
  #       --arg    workspaceFile /abs/path/workspace.nix
  #       --argstr wsName        my-workspace
  #       --argstr system        x86_64-linux
  #       --argstr wsHarnessesJSON '["bob"]'    (optional; "" = module value)
  #       -f alice-build-workspace.nix
  #
  # The engine tree is baked in at build time via Nix string interpolation
  # here (inside a pkgs.writeText, which is a regular Nix string, so
  # ${workspacesDir} is valid Nix interpolation).  workspacesDir is the whole
  # modules/ directory — not just workspaces.nix — so the engine's relative
  # imports (modules/harnesses/*.nix) resolve inside the store copy.
  #
  # wsHarnessesJSON is a context-free JSON array of harness names passed via
  # --argstr, so builtins.fromJSON on it is safe (unlike strings carrying
  # derivation-output context).
  # ---------------------------------------------------------------------------
  buildWorkspaceExpr = pkgs.writeText "alice-build-workspace.nix" ''
    { workspaceFile, wsName, system, wsNative, wsHarnessesJSON ? "", extraModulesFile ? null, extraConfigFile ? null }:
    let
      pkgs   = import <nixpkgs> { inherit system; };
      native = wsNative == "1";
      harnessesOverride =
        if wsHarnessesJSON == "" then null else builtins.fromJSON wsHarnessesJSON;
      engine = import "${workspacesDir}/workspaces.nix" {
        inherit pkgs;
        flakeRoot      = builtins.dirOf workspaceFile;
        nativeOverride = native;
        inherit harnessesOverride;
      };
      extraModules =
        (if extraModulesFile == null then [] else import extraModulesFile)
        ++ (if extraConfigFile == null then [] else [ (import extraConfigFile) ]);
    in
    (engine.mkWorkspaceConfig wsName workspaceFile { inherit extraModules; }).provision pkgs
  '';

in
pkgs.writeShellApplication {
  name = "alice";

  runtimeInputs = [
    pkgs.nix
    pkgs.coreutils
    pkgs.gnugrep
  ];

  text = ''
    # ---------------------------------------------------------------------------
    # alice — workspace provisioning CLI
    # ---------------------------------------------------------------------------

    # Store path of the build-helper Nix expression, captured at build time.
    BUILD_WORKSPACE_NIX="${buildWorkspaceExpr}"

    usage() {
      cat <<'USAGE'
    alice — declarative workspace provisioning

    Usage:
      alice <subcommand> [OPTIONS]

    Subcommands:
      init          Create a .alice/workspace.nix starter file in a directory.
      switch        Evaluate a workspace.nix file and provision a target directory.
      clean         Remove assets the current configuration no longer includes.
      add           Extend the workspace with a workspaceModule from a flake.

    Options for init:
      -t, --target  <dir>    Directory to initialise (defaults to current directory).
      -f, --force            Overwrite an existing .alice/workspace.nix.
           --flake <ref>      Recreate a workspace published by a flake instead of
                              writing the starter template. <ref> is a flake URI
                              (git+ssh://…, github:…) or a local flake directory;
                              the flake must expose the workspace as a
                              workspaceConfigurations.<name> output (or
                              workspaceConfigurations.<system>.<name>).
      -n, --name <name>      Workspace to recreate (only valid with --flake).
                             Optional when the flake exposes exactly one workspace.
      -h, --help             Show this help message.

    Options for switch:
      -f, --file         <file>   Path to workspace.nix (default: .alice/workspace.nix).
      -t, --target       <dir>    Target directory to provision (default: current directory).
      -n, --name         <name>   Workspace name key inside the file.
                                  Defaults to the first key found in the file.
      -s, --system       <sys>    Nix system string (defaults to the running system).
          --native                Force workspace.native = true (overrides the module).
          --no-native             Force workspace.native = false (overrides the module).
          --harness <name>        Override workspace.harnesses — the target
                                  harnesses receiving workspace.agent.* assets —
                                  for this invocation only.  Repeatable;
                                  repeated names collapse.  Supported: bob,
                                  claude, opencode.
          --host-binaries <file>  Path to the host binaries manifest used when
                                  native = false (default: .alice/host-binaries inside
                                  the target directory).  The manifest is a plain text
                                  file with one executable name per line.
          --dry-run               Show planned writes, links, and removals; change nothing.
          --force                 Remove adopted or user-modified orphans that are
                                  otherwise preserved.
          --no-clean              Keep orphans; still provision and update the lock.
          --clean                 Enable cleanup even when the workspace disables it.
      -h, --help                  Show this help message.

    Options for clean:
      -f, --file         <file>   Path to workspace.nix (default: .alice/workspace.nix).
      -t, --target       <dir>    Target directory to clean (default: current directory).
      -n, --name         <name>   Workspace name key inside the file.
                                  Defaults to the first key found in the file.
      -s, --system       <sys>    Nix system string (defaults to the running system).
          --dry-run               Show planned removals; change nothing.
          --force                 Remove adopted or user-modified orphans.
      -h, --help                  Show this help message.

    Options for add:
      <flake-ref>[#<module>]      Flake URI or local directory whose
                                  workspaceModules output supplies the
                                  module. Optional #<module> selects a
                                  key; with a single module it may be
                                  omitted, with multiple it is required.
      -f, --file         <file>   Path to workspace.nix (default: .alice/workspace.nix).
      -t, --target       <dir>    Target directory to provision (default: current directory).
      -n, --name         <name>   Workspace name key inside the file
                                  (forwarded to the follow-on switch).
      -s, --system       <sys>    Nix system string (forwarded to switch).
          --native                Forwarded to switch.
          --no-native             Forwarded to switch.
          --harness <name>        Forwarded to switch (repeatable).
          --host-binaries <file>  Forwarded to switch.
          --dry-run               Forwarded to switch; still writes the manifest
                                  unless combined with --no-switch.
          --force                 Forwarded to switch.
          --no-clean              Forwarded to switch.
          --clean                 Forwarded to switch.
          --no-switch             Only update .alice/extra-modules.nix; do not
                                  provision.
      -h, --help                  Show this help message.

    Examples:
      alice init
      alice init --target ~/projects/my-project
      alice init --flake git+ssh://git@github.ibm.com/alice-workspaces/my-flake.git --name my-ws
      alice switch
      alice switch --file ./workspace.nix --target .
      alice switch -f ~/projects/my-ws/workspace.nix -t ~/projects/my-ws
      alice switch -f ./workspace.nix -t . --name my-workspace
      alice switch --no-native
      alice switch --no-native --host-binaries /etc/alice/host-binaries
      alice switch --native
      alice switch --harness bob --dry-run
      alice switch --harness opencode
      alice switch --harness claude
      alice switch --dry-run
      alice clean
      alice clean --dry-run --target ~/projects/my-project
    USAGE
    }

    # ---------------------------------------------------------------------------
    # init_from_flake — generate .alice/workspace.nix as a live re-export of a
    # workspace published by a flake (implements `alice init --flake`).
    #
    # The flake must expose the workspace under a workspaceConfigurations
    # output (wsCfg objects built with mkWorkspaceConfig), keyed either by
    # name directly (flat) or by system first
    # (workspaceConfigurations.<system>.<name>, like packages/apps). The
    # generated file re-exports wsCfg.configBlock together with
    # wsCfg.extraModules, so `alice switch` re-evaluates the upstream
    # workspace on every run; system-keyed workspaces are resolved through
    # builtins.currentSystem at switch time.
    # ---------------------------------------------------------------------------

    # Escape a string for embedding inside a Nix double-quoted string literal.
    nix_escape_string() {
      printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
    }

    # Normalize a --flake reference: values without a URI scheme are local
    # flake directories, resolved to absolute path: references; URI-style
    # references pass through verbatim.
    normalize_flake_ref() {
      local ref="$1"
      if [[ "$ref" == -* ]]; then
        echo "alice: invalid flake ref '$ref' (looks like a flag — quote refs containing '#', e.g. '\"$ref\"')" >&2
        echo "       usage: alice add <flake-ref>[#module] [--target DIR]" >&2
        exit 1
      fi
      if [[ "$ref" =~ ^[A-Za-z][A-Za-z0-9+.-]*: ]]; then
        printf '%s' "$ref"
      else
        if ! rp="$(realpath "$ref" 2>&1)"; then
          echo "alice: could not resolve flake path '$ref': $rp" >&2
          exit 1
        fi
        printf 'path:%s' "$rp"
      fi
    }

    init_from_flake() {
      local raw_ref="$1"
      local requested_name="$2"
      local dest="$3"

      local ref ref_escaped
      ref="$(normalize_flake_ref "$raw_ref")"
      ref_escaped="$(nix_escape_string "$ref")"

      echo "alice: looking up workspaces in ''${ref} ..."

      # Detect the layout of the flake's workspaceConfigurations output and
      # list the workspaces it publishes (newline-separated):
      #
      #   flat   — workspaceConfigurations.<name>: one wsCfg per name
      #   system — workspaceConfigurations.<system>.<name>: per-system
      #            attrsets of wsCfg objects, mirroring packages/apps
      #
      # A system-keyed output is recognized by an attribute named after the
      # current system whose value is not itself a wsCfg (no configBlock),
      # so a flat output with a system-named workspace is not misdetected.
      # The expression selects via hasAttr/getAttr instead of dynamic
      # attribute selection, because the embedded string is subject to
      # both bash and Nix interpolation.
      #
      # The first output line is the layout marker, the rest the names. A
      # flake without a workspaceConfigurations output yields no names.
      local layout_and_names layout names
      if ! layout_and_names="$(nix eval --impure --raw --expr \
          "let \
           wcs = ((builtins.getFlake \"''${ref_escaped}\").workspaceConfigurations or {}); \
           sys = builtins.currentSystem; \
           hasSys = builtins.hasAttr sys wcs; \
           bucket = if hasSys then builtins.getAttr sys wcs else {}; \
           systemKeyed = hasSys && !(bucket ? configBlock); \
           selected = if systemKeyed then bucket else wcs; \
           in \
           (if systemKeyed then \"system\" else \"flat\") + \"\\n\" + \
           builtins.concatStringsSep \"\\n\" (builtins.attrNames selected)" 2>/dev/null)"; then
        echo "alice init: could not evaluate flake reference: ''${raw_ref}" >&2
        echo "  Check the reference, and that the nix-command and flakes" >&2
        echo "  experimental features are enabled." >&2
        exit 1
      fi
      layout="''${layout_and_names%%$'\n'*}"
      names="''${layout_and_names#*$'\n'}"

      local -a available=()
      local line
      while IFS= read -r line; do
        if [ -n "$line" ]; then
          available+=("$line")
        fi
      done <<< "$names"

      if [ "''${#available[@]}" -eq 0 ]; then
        echo "alice init: flake ''${ref} does not expose any workspaces under a" >&2
        echo "  workspaceConfigurations output." >&2
        echo "  For a workspace to be recreatable with 'alice init --flake', the" >&2
        echo "  publishing flake must expose it as workspaceConfigurations.<name>" >&2
        echo "  (or workspaceConfigurations.<system>.<name>), built with" >&2
        echo "  alice-module's mkWorkspaceConfig." >&2
        exit 1
      fi

      # Resolve the workspace name: explicit --name, single-workspace default,
      # or an error listing the choices.
      local name="$requested_name"
      if [ -z "$name" ]; then
        if [ "''${#available[@]}" -eq 1 ]; then
          name="''${available[0]}"
          echo "alice: flake exposes a single workspace: ''${name}"
        else
          echo "alice init: flake ''${ref} exposes multiple workspaces — pass --name to select one:" >&2
          printf '  %s\n' "''${available[@]}" >&2
          exit 1
        fi
      else
        local found=0
        for line in "''${available[@]}"; do
          if [ "$line" = "$name" ]; then
            found=1
            break
          fi
        done
        if [ "$found" -eq 0 ]; then
          echo "alice init: workspace ''${name} not found in flake ''${ref}." >&2
          echo "  Available workspaces:" >&2
          printf '  %s\n' "''${available[@]}" >&2
          exit 1
        fi
      fi

      local name_escaped
      name_escaped="$(nix_escape_string "$name")"

      # Selection into the flake's workspaceConfigurations output. Flat
      # publishers are keyed by name directly; system-keyed publishers
      # (workspaceConfigurations.<system>.<name>) are selected through
      # builtins.currentSystem in the generated file, so every `alice
      # switch` re-exports the workspace of the machine it runs on.
      local sel_expr="" sel_comment=""
      if [ "$layout" = "system" ]; then
        # The current-system selector in sel_expr must reach the generated
        # file literally — it is expanded by Nix at switch time, not by
        # bash here.
        # shellcheck disable=SC2016
        sel_expr='.''${builtins.currentSystem}'
        sel_comment=" # per-system flake: resolved for the current system on every switch"
      fi

      cat > "$dest" <<WORKSPACE_NIX_FROM_FLAKE
    # .alice/workspace.nix
    #
    # Recreation of the "''${name_escaped}" workspace, re-exported from:
    #   ''${ref}
    #
    # This file re-exports the workspace published by the flake above via
    # builtins.getFlake: 'alice switch' re-evaluates the upstream workspace
    # on every run, so this workspace stays in sync with the flake.  Fetching
    # remote flake references requires network (and, for git+ssh, SSH key)
    # access at switch time.
    #
    # To customize the workspace locally, override the re-exported
    # configuration instead of editing it in place — see the commented
    # example at the bottom.

    { pkgs, utils, ... }:

    let
      sourceFlake = builtins.getFlake "''${ref_escaped}";
      wsCfg = sourceFlake.workspaceConfigurations''${sel_expr}."''${name_escaped}";''${sel_comment}
    in
    {
      workspaces."''${name_escaped}" =
        wsCfg.configBlock // { extraModules = wsCfg.extraModules; };

      # Local customization example — uncomment and edit:
      #
      # workspaces."''${name_escaped}" = let
      #   customized = wsCfg.override (cfg: cfg // {
      #     workspace.file."LOCAL.md".text = "# Added locally";
      #   });
      # in customized.configBlock // { extraModules = customized.extraModules; };
    }
    WORKSPACE_NIX_FROM_FLAKE
    }

    # ---------------------------------------------------------------------------
    # Shared helpers for `alice add` / manifest-aware `switch`
    # ---------------------------------------------------------------------------

    # Resolve an absolute path for .alice/extra-modules.nix given a
    # workspace.nix file and a target dir already resolved to realpaths above.
    # Echoes the candidate path if the manifest exists, empty line otherwise.
    alice_manifest_path_for() {
      local workspace_file="$1"
      local target_dir="$2"
      # Mirrors the CLI convention: the manifest lives beside the
      # provisioned target (i.e. <target>/.alice/extra-modules.nix)
      # regardless of where --file points.
      local cand="$target_dir/.alice/extra-modules.nix"
      if [ -f "$cand" ]; then printf '%s' "$cand"; fi
    }

    # Split <flake-ref>[#<module>] into (flake_part, module_part).
    # Flake URIs may themselves carry query params and a '#', so the
    # conventional fragment boundary inside Nix is the *last* '#'.
    # Prints two lines: the flake portion and the module portion (empty if
    # absent). Caller is responsible for normalize/escape.
    alice_split_flake_fragment() {
      local raw="$1" flake_part module_part
      if [[ "$raw" == *"#"* ]]; then
        flake_part="''${raw%#*}"
        module_part="''${raw##*#}"
      else
        flake_part="$raw"
        module_part=""
      fi
      if [ -z "$flake_part" ]; then
        echo "alice add: empty flake reference before '#': $raw" >&2
        exit 1
      fi
      printf '%s\n%s\n' "$flake_part" "$module_part"
    }

    # Probe the flake's workspaceModules output via `nix eval --impure`:
    # echoes newline-separated dotted paths to every leaf module, fully
    # traversing nested attrsets (e.g. "alice.mcpServers.patent-mcp-server").
    # Exits non-zero if the flake cannot be evaluated at all.
    alice_list_flake_workspace_modules() {
      local ref_escaped="$1"
      # shellcheck disable=SC2046,SC2154
      nix eval --impure --raw --expr \
        'let m = ((builtins.getFlake "'"$ref_escaped"'").workspaceModules or {}); isLeaf = v: builtins.isFunction v || (builtins.isAttrs v && (v ? imports || v ? options || v ? config)); collect = prefix: set: builtins.concatLists (map (k: let v = builtins.getAttr k set; path = if prefix == "" then k else prefix + "." + k; in if isLeaf v then [ path ] else if builtins.isAttrs v then collect path v else []) (builtins.attrNames set)); in builtins.concatStringsSep "\n" (collect "" m)'
    }

    # Resolve (<flake-ref>[#<module>] string, requested module or "") into the
    # manifest entry text for .alice/extra-modules.nix (one list element)
    # and the tuple's canonical identity used for duplicate detection.
    # Sets globals (shellcheck: caller consumes these):
    #   ALICE_ADD_MANIFEST_EXPR    - "(builtins.getFlake \"…\").workspaceModules.\"name\""
    #   ALICE_ADD_CANON            - "<normalized-ref>#<name>" (identity)
    #   ALICE_ADD_MODULE_NAME      - "<name>"
    #   ALICE_ADD_NORMALIZED_REF   - normalized ref (without fragment)
    alice_resolve_add_target() {
      local raw_ref="$1"  # may carry #module
      local split flake_part module_part
      split="$(alice_split_flake_fragment "$raw_ref")"
      flake_part="$(printf '%s' "$split" | sed -n '1p')"
      module_part="$(printf '%s' "$split" | sed -n '2p')"

      local ref ref_escaped
      ref="$(normalize_flake_ref "$flake_part")"
      ref_escaped="$(nix_escape_string "$ref")"

      echo "alice: looking up workspaceModules in ''${ref} ..."

      local names
      if ! names="$(alice_list_flake_workspace_modules "$ref_escaped" 2>/dev/null)"; then
        echo "alice add: could not evaluate flake reference: ''${raw_ref}" >&2
        echo "  Check the reference, and that the nix-command and flakes" >&2
        echo "  experimental features are enabled." >&2
        exit 1
      fi

      local -a available=()
      local line
      while IFS= read -r line; do
        if [ -n "$line" ]; then available+=("$line"); fi
      done <<< "$names"

      if [ "''${#available[@]}" -eq 0 ]; then
        echo "alice add: flake ''${ref} does not expose any modules under a" >&2
        echo "  workspaceModules output." >&2
        echo "  The publishing flake must expose modules as workspaceModules.<name>." >&2
        exit 1
      fi

      local name="$module_part"
      if [ -z "$name" ]; then
        if [ "''${#available[@]}" -eq 1 ]; then
          name="''${available[0]}"
          echo "alice: flake exposes a single workspaceModule: ''${name}"
        else
          echo "alice add: flake ''${ref} exposes multiple workspaceModules — pass #<name> to select one:" >&2
          printf '  %s\n' "''${available[@]}" >&2
          exit 1
        fi
      else
        local found=0
        for line in "''${available[@]}"; do
          if [ "$line" = "$name" ]; then found=1; break; fi
        done
        if [ "$found" -eq 0 ]; then
          echo "alice add: workspaceModule ''${name} not found in flake ''${ref}." >&2
          echo "  Available workspaceModules:" >&2
          printf '  %s\n' "''${available[@]}" >&2
          exit 1
        fi
      fi

      # Build dotted-path access like .workspaceModules."alice"."mcpServers"."patent-mcp-server"
      local name_path=""
      local part part_esc
      IFS='.' read -ra _parts <<< "$name"
      for part in "''${_parts[@]}"; do
        part_esc="$(nix_escape_string "$part")"
        name_path+="\"''${part_esc}\"."
      done
      name_path="''${name_path%.}"  # strip trailing dot
      # shellcheck disable=SC2034
      ALICE_ADD_NORMALIZED_REF="$ref"
      # shellcheck disable=SC2034
      ALICE_ADD_MODULE_NAME="$name"
      ALICE_ADD_NAME_PATH="$name_path"
      ALICE_ADD_CANON="''${ref}#''${name}"
      ALICE_ADD_MANIFEST_EXPR="(builtins.getFlake \"''${ref_escaped}\").workspaceModules.''${name_path}"
    }

    # Idempotent manifest append: create .alice/extra-modules.nix on first
    # add as "header + [ entry ]", otherwise insert before the closing ]
    # after validating it is still a parseable Nix list. Duplicate tuples
    # (same normalized-ref#name identity) are a no-op with a message.
    # Writes are guarded to happen only after resolve succeeds.
    alice_manifest_append() {
      local manifest_path="$1"
      local manifest_expr="$2"
      local canon="$3"

      # Duplicate key: entry canon marker anywhere in the file.
      if [ -f "$manifest_path" ] && grep -qF "# canon: ''${canon}" "$manifest_path" 2>/dev/null; then
        echo "alice: already added (''${canon}) — nothing to do"
        return 0
      fi

      if [ ! -f "$manifest_path" ]; then
        mkdir -p "$(dirname "$manifest_path")"
        cat > "$manifest_path" <<ALICE_MANIFEST
    # Managed by \`alice add\` — local additions to the workspace.
    # Commit this file so teammates recover the same workspace with \`alice switch\`.
    # Remote flake refs (including git+ssh://) require network/credentials at switch time,
    # just like \`init --flake\` re-exports.

    [
      # canon: ''${canon}
      ''${manifest_expr}
    ]
    ALICE_MANIFEST
        echo "alice: created ''${manifest_path}"
        return 0
      fi

      # Existing manifest: validate it still evaluates as a list before mutating.
      if ! nix eval --impure --raw --expr "builtins.toString (builtins.length (import ''${manifest_path}))" >/dev/null 2>&1; then
        echo "alice add: existing manifest at ''${manifest_path} does not evaluate as a Nix list." >&2
        echo "  Fix or remove the file and re-run." >&2
        exit 1
      fi

      # Rewrite by re-emitting the list with an appended element, preserving
      # existing entries verbatim except for inserting the new one before ].
      local tmp
      tmp="$(mktemp)"
      {
        # Every line up to but not including the final ] (so comments/header are kept).
        sed '$d' "$manifest_path"
        printf '  # canon: %s\n' "$canon"
        printf '  %s\n' "$manifest_expr"
        printf ']\n'
      } > "$tmp"
      mv "$tmp" "$manifest_path"
      echo "alice: updated ''${manifest_path}"
    }

    # Auto-enable the added module: most alice workspaceModules expose
    # options.workspace.<path>.enable (e.g. alice.mcpServers.*). We write
    # workspace.<path>.enable = true into .alice/extra-config.nix and feed
    # it as an extra module. If the module has no such option, the next
    # switch will fail with a clear unknown-option error — user can delete
    # the line from extra-config.nix.
    alice_enable_config_append() {
      local target="$1" ref="$2" name_path="$3" canon="$4" ref_escaped="$5"
      local cfg="$target/.alice/extra-config.nix"
      # Deduplicate by canon marker
      if [ -f "$cfg" ] && grep -qF "# canon: ''${canon}" "$cfg" 2>/dev/null; then
        return 0
      fi
      if [ ! -f "$cfg" ]; then
        mkdir -p "$(dirname "$cfg")"
        cat > "$cfg" <<ALICE_CFG_EOF
    # Managed by \`alice add\` — auto-enable for added modules.
    # Commit this file so teammates recover the same workspace with \`alice switch\`.
    {
      # canon: ''${canon}
      workspace.''${name_path}.enable = true;
    }
    ALICE_CFG_EOF
        echo "alice: created ''${cfg} (enabled ''${name_path})"
        return 0
      fi
      # Append to existing: replace closing } with new entry + }
      local tmp
      tmp="$(mktemp)"
      {
        sed '$d' "$cfg"
        printf '  # canon: %s\n' "$canon"
        printf '  workspace.%s.enable = true;\n' "$name_path"
        printf '}\n'
      } > "$tmp"
      mv "$tmp" "$cfg"
      echo "alice: updated ''${cfg} (enabled ''${name_path})"
    }

    # Shared build/provision helper used by `switch`/`clean`/`add`.
    # Expects globals: workspace_file, target_dir, ws_name, nix_system,
    # ws_native_resolved, ws_harnesses_json already populated, plus
    # an extra flag array from the caller for the provisioning script.
    alice_build_and_provision() {
      local -a extra_prov_args=("$@")
      local extraModulesArg=()
      local cand
      cand="$(alice_manifest_path_for "$workspace_file" "$target_dir")"
      if [ -n "$cand" ]; then
        extraModulesArg=(--arg extraModulesFile "$cand")
      fi
      local extraCfg="$target_dir/.alice/extra-config.nix"
      if [ -f "$extraCfg" ]; then
        extraModulesArg+=(--arg extraConfigFile "$extraCfg")
      fi

      echo "alice: building workspace '$ws_name' for $nix_system ..."
      result="$(nix build --impure --no-link --print-out-paths \
        --arg    workspaceFile "$workspace_file" \
        --argstr wsName        "$ws_name" \
        --argstr system        "$nix_system" \
        --argstr wsNative      "$ws_native_resolved" \
        --argstr wsHarnessesJSON "$ws_harnesses_json" \
        "''${extraModulesArg[@]}" \
        -f "$BUILD_WORKSPACE_NIX")"

      local -a prov_args=()
      prov_args+=("''${extra_prov_args[@]}")

      echo "alice: provisioning '$target_dir' ..."
      "$result/bin/workspace-$ws_name" "''${prov_args[@]}" "$target_dir"
      echo "alice: done."
    }

    # ---------------------------------------------------------------------------
    # cmd_add — implement `alice add <flake-ref>[#<module>]`
    # ---------------------------------------------------------------------------
    cmd_add() {
      local workspace_file=""
      local target_dir=""
      local ws_name=""
      local nix_system=""
      local ws_native=""
      local -a ws_harnesses=()
      local host_binaries_file=""
      local dry_run=0
      local force=0
      local no_clean=0
      local clean_flag=0
      local no_switch=0
      local add_ref=""

      while [ "$#" -gt 0 ]; do
        case "$1" in
          -f|--file)         if [ "$#" -lt 2 ]; then echo "alice add: $1 requires an argument" >&2; exit 1; fi; workspace_file="$2";    shift 2 ;;
          -t|--target)       if [ "$#" -lt 2 ]; then echo "alice add: $1 requires an argument" >&2; exit 1; fi; target_dir="$2";        shift 2 ;;
          -n|--name)         if [ "$#" -lt 2 ]; then echo "alice add: $1 requires an argument" >&2; exit 1; fi; ws_name="$2";           shift 2 ;;
          -s|--system)       if [ "$#" -lt 2 ]; then echo "alice add: $1 requires an argument" >&2; exit 1; fi; nix_system="$2";        shift 2 ;;
          --native)          ws_native="1";          shift   ;;
          --no-native)       ws_native="0";          shift   ;;
          --harness)         if [ "$#" -lt 2 ]; then echo "alice add: $1 requires an argument" >&2; exit 1; fi; ws_harnesses+=("$2");   shift 2 ;;
          --host-binaries)   if [ "$#" -lt 2 ]; then echo "alice add: $1 requires an argument" >&2; exit 1; fi; host_binaries_file="$2"; shift 2 ;;
          --dry-run)         dry_run=1;              shift   ;;
          --force)           force=1;                shift   ;;
          --no-clean)        no_clean=1;             shift   ;;
          --clean)           clean_flag=1;           shift   ;;
          --no-switch)       no_switch=1;            shift   ;;
          -h|--help)         usage; exit 0 ;;
          --)                shift; if [ "$#" -gt 0 ]; then add_ref="$1"; shift; fi; break ;;
          -*)                echo "alice add: unknown option: $1" >&2; usage >&2; exit 1 ;;
          *)
            if [ -z "$add_ref" ]; then add_ref="$1"; shift
            else echo "alice add: unexpected argument: $1" >&2; usage >&2; exit 1; fi
            ;;
        esac
      done

      # Trailing positional after --.
      if [ -z "$add_ref" ] && [ "$#" -gt 0 ]; then add_ref="$1"; shift; fi
      if [ "$#" -gt 0 ]; then
        echo "alice add: unexpected argument: $1" >&2; usage >&2; exit 1
      fi

      if [ -z "$add_ref" ]; then
        echo "alice add: missing <flake-ref>[#<module>] argument" >&2
        usage >&2
        exit 1
      fi

      if [ -z "$target_dir" ]; then target_dir="."; fi
      if [ -z "$workspace_file" ]; then workspace_file="$target_dir/.alice/workspace.nix"; fi

      if [ ! -d "$target_dir" ]; then
        echo "alice add: target directory does not exist: $target_dir" >&2
        exit 1
      fi
      target_dir="$(realpath "$target_dir")"

      # Auto-init: if the workspace file doesn't exist, initialize a minimal
      # workspace at that location so `alice add` works in a fresh directory.
      if [ ! -f "$workspace_file" ]; then
        echo "alice: no workspace at $workspace_file — initializing"
        mkdir -p "$(dirname "$workspace_file")"
        printf '%s\n' '{ pkgs, ... }: { workspaces."my-workspace" = {}; }' > "$workspace_file"
        mkdir -p "$target_dir/.alice"
      fi
      workspace_file="$(realpath "$workspace_file")"

      # Validate target workspace and resolve its name before mutating anything.
      if [ -z "$ws_name" ]; then
        ws_name="$(nix eval --impure --raw --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
          in
          builtins.head (builtins.attrNames mod.workspaces)
        " 2>/dev/null)" || true
        if [ -z "$ws_name" ]; then
          echo "alice add: could not auto-detect workspace name from $workspace_file" >&2
          echo "           Pass --name <name> explicitly." >&2
          exit 1
        fi
        echo "alice: detected workspace name '$ws_name'"
      fi
      if [ -z "$nix_system" ]; then
        nix_system="$(nix eval --impure --raw --expr 'builtins.currentSystem')"
      fi

      # Resolve the ref → manifest expression, before touching disk.
      alice_resolve_add_target "$add_ref"

      local manifest_path="$target_dir/.alice/extra-modules.nix"
      alice_manifest_append "$manifest_path" "$ALICE_ADD_MANIFEST_EXPR" "$ALICE_ADD_CANON"
      alice_enable_config_append "$target_dir" "$ALICE_ADD_NORMALIZED_REF" "$ALICE_ADD_NAME_PATH" "$ALICE_ADD_CANON" "$(nix_escape_string "$ALICE_ADD_NORMALIZED_REF")"

      if [ "$no_switch" -eq 1 ]; then
        echo "alice: --no-switch set — manifest updated, not provisioning."
        return 0
      fi

      # Resolve switch-time overrides (reuse switch semantics).
      local ws_native_resolved
      if [ -n "$ws_native" ]; then
        ws_native_resolved="$ws_native"
      else
        ws_native_resolved="$(nix eval --impure --raw --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
            ws = mod.workspaces.\"$ws_name\" or {};
            native = (ws.workspace or {}).native or true;
          in
          if native then \"1\" else \"0\"
        " 2>/dev/null)" || true
        if [ -z "$ws_native_resolved" ]; then ws_native_resolved="1"; fi
      fi

      # Harness overrides + host-binaries validation (mirrors cmd_switch).
      local -a supported_harnesses=(bob claude opencode)
      local -a harness_list=()
      local -A harness_seen=()
      local harness
      for harness in "''${ws_harnesses[@]}"; do
        if ! printf '%s\n' "''${supported_harnesses[@]}" | grep -qxF "$harness"; then
          echo "alice add: unsupported harness: $harness" >&2
          echo "           supported: ''${supported_harnesses[*]}" >&2
          exit 1
        fi
        if [ -z "''${harness_seen[$harness]+x}" ]; then
          harness_seen["$harness"]=1
          harness_list+=("$harness")
        fi
      done
      local ws_harnesses_json=""
      if [ "''${#harness_list[@]}" -gt 0 ]; then
        ws_harnesses_json="["
        local first=1
        for harness in "''${harness_list[@]}"; do
          if [ "$first" = 1 ]; then first=0; else ws_harnesses_json+=","; fi
          ws_harnesses_json+="\"$harness\""
        done
        ws_harnesses_json+="]"
        echo "alice: harnesses overridden to: ''${harness_list[*]}"
      fi

      if [ "$ws_native_resolved" = "0" ]; then
        local manifest_path_hb
        if [ -n "$host_binaries_file" ]; then manifest_path_hb="$host_binaries_file"
        else manifest_path_hb="$target_dir/.alice/host-binaries"; fi
        local assert_binaries_json
        assert_binaries_json="$(nix eval --impure --json --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
            ws = mod.workspaces.\"$ws_name\" or {};
          in
          (ws.workspace or {}).assertHostBinaries or []
        " 2>/dev/null)" || assert_binaries_json="[]"
        if [ "$assert_binaries_json" != "[]" ] && [ -n "$assert_binaries_json" ]; then
          if [ ! -f "$manifest_path_hb" ]; then
            echo "alice add: host binaries manifest not found: $manifest_path_hb" >&2
            exit 1
          fi
          local assert_binaries_list
          assert_binaries_list="$(nix eval --impure --raw --expr "
            let
              pkgs = import <nixpkgs> {};
              mod  = import $workspace_file {
                inherit pkgs;
                utils      = { root = p: p; repo = _: p: p; };
                workspaces = {};
              };
              ws = mod.workspaces.\"$ws_name\" or {};
              bins = (ws.workspace or {}).assertHostBinaries or [];
            in
            pkgs.lib.concatStringsSep \"\n\" bins
          " 2>/dev/null)" || assert_binaries_list=""
          local missing_binaries=""
          while IFS= read -r bin_name; do
            [ -z "$bin_name" ] && continue
            if ! grep -qxF "$bin_name" "$manifest_path_hb"; then
              missing_binaries="$missing_binaries $bin_name"
            fi
          done <<< "$assert_binaries_list"
          if [ -n "$missing_binaries" ]; then
            echo "alice add: missing host binaries in $manifest_path_hb:$missing_binaries" >&2
            exit 1
          fi
        fi
      fi

      local -a prov_args=()
      [ "$dry_run" = 1 ]    && prov_args+=(--dry-run)
      [ "$force" = 1 ]      && prov_args+=(--force)
      [ "$no_clean" = 1 ]   && prov_args+=(--no-clean)
      [ "$clean_flag" = 1 ] && prov_args+=(--clean)

      # Provisioning reads the manifest we just wrote.
      local workspace_file_bak="$workspace_file"
      local target_dir_bak="$target_dir"
      local ws_name_bak="$ws_name"
      local nix_system_bak="$nix_system"
      workspace_file="$workspace_file_bak"
      target_dir="$target_dir_bak"
      ws_name="$ws_name_bak"
      nix_system="$nix_system_bak"
      alice_build_and_provision "''${prov_args[@]}"
    }

    # ---------------------------------------------------------------------------
    # cmd_init — implement `alice init`
    # ---------------------------------------------------------------------------
    cmd_init() {
      local target_dir="."
      local force=0
      local flake_ref=""
      local ws_name=""

      while [ "$#" -gt 0 ]; do
        case "$1" in
          -t|--target) target_dir="$2"; shift 2 ;;
          -f|--force)  force=1;         shift   ;;
          -n|--name)   ws_name="$2";    shift 2 ;;
          --flake)     flake_ref="$2";  shift 2 ;;
          -h|--help)   usage; exit 0 ;;
          *) echo "alice init: unknown option: $1" >&2; usage >&2; exit 1 ;;
        esac
      done

      if [ -n "$ws_name" ] && [ -z "$flake_ref" ]; then
        echo "alice init: --name is only valid together with --flake" >&2
        usage >&2
        exit 1
      fi

      if [ ! -d "$target_dir" ]; then
        echo "alice init: target directory does not exist: $target_dir" >&2
        exit 1
      fi

      local dest
      dest="$(realpath "$target_dir")/.alice/workspace.nix"

      if [ -f "$dest" ] && [ "$force" -eq 0 ]; then
        echo "alice init: $dest already exists (use --force to overwrite)" >&2
        exit 1
      fi

      mkdir -p "$(dirname "$dest")"

      if [ -n "$flake_ref" ]; then
        init_from_flake "$flake_ref" "$ws_name" "$dest"
      else
        cat > "$dest" <<'WORKSPACE_NIX'
    # .alice/workspace.nix
    #
    # Alice workspace configuration for this repository.
    #
    # Run `alice switch` from this directory to provision the workspace.
    #
    # Every option below is commented out — uncomment and fill in the sections
    # you need.  The workspace name ("my-workspace") is used as the key passed
    # to `alice switch --name`; it defaults to the first key found in this file
    # so you do not normally need to pass it explicitly.

    { pkgs, utils, ... }:

    {
      workspaces."my-workspace" = {

        # -----------------------------------------------------------------------
        # workspace.file
        #
        # Arbitrary files written into the root of the target directory.
        #
        # The attribute name is the relative destination path.  Values are either
        # a plain string (coerced to { text = …; }) or a submodule:
        #
        #   { text = "…"; }              — inline content
        #   { source = /nix/store/path; } — copy a file from the Nix store
        #
        # Set dontIgnore = true to keep a file trackable in git rather than
        # ignoring it in .alice/.gitignore automatically.
        # -----------------------------------------------------------------------
        # workspace.file."README.md" = {
        #   dontIgnore = true;
        #   text = '''
        #     # my-workspace
        #
        #     This directory was provisioned by Alice.
        #   ''';
        # };
        #
        # workspace.file."config/settings.json" = builtins.toJSON {
        #   theme    = "dark";
        #   autosave = true;
        # };

        # -----------------------------------------------------------------------
        # workspace.bob.rules
        #
        # Markdown rule files written under .bob/rules/ in the target directory.
        # Bob reads these automatically as project-specific instructions.
        # -----------------------------------------------------------------------
        # workspace.bob.rules."my-rules.md" = '''
        #   # My rules
        #
        #   - Always write tests.
        #   - Prefer explicit over implicit.
        # ''';

        # -----------------------------------------------------------------------
        # workspace.bob.skills
        #
        # Skill files written under .bob/skills/ in the target directory.
        #
        # Skills can be defined inline (text = ) or pulled from an upstream
        # repository using utils.repo (see the fetchGit example in the let block
        # below).
        # -----------------------------------------------------------------------
        # workspace.bob.skills."MySkill.md" = '''
        #   ---
        #   name: my-skill
        #   description: Describe what this skill does in one sentence.
        #   ---
        #
        #   Detailed skill instructions go here.
        # ''';
        #
        # — or pull a skill file from an upstream repo (uncomment the
        #   `my-skills-repo` fetchGit block in the let section below first) —
        #
        # workspace.bob.skills."UpstreamSkill.md" = {
        #   source = utils.repo my-skills-repo "skills/UpstreamSkill.md";
        # };

        # -----------------------------------------------------------------------
        # workspace.bob.mcpServers
        #
        # MCP server registrations written into .bob/mcp.json.
        #
        # Stdio server  — launched as a local subprocess:
        #   command     = absolute path to the executable
        #   args        = list of CLI arguments
        #   env         = environment variables for the subprocess
        #   alwaysAllow = tool names auto-approved without user confirmation
        #
        # HTTP server   — contacted over the network:
        #   type        = "streamable-http"  (or "http" for legacy SSE)
        #   url         = server base URL
        #   headers     = HTTP headers sent with every request (e.g. auth tokens)
        #   alwaysAllow = tool names auto-approved without user confirmation
        # -----------------------------------------------------------------------
        # workspace.bob.mcpServers."my-stdio-server" = {
        #   command     = "/path/to/server";
        #   args        = [ "/path/to/server.js" ];
        #   env         = { LOG_LEVEL = "info"; };
        #   alwaysAllow = [ "read" ];
        # };
        #
        # workspace.bob.mcpServers."my-http-server" = {
        #   type    = "streamable-http";
        #   url     = "https://mcp.example.com/";
        #   headers = { Authorization = "Bearer ''${env:MY_TOKEN}"; };
        # };

        # -----------------------------------------------------------------------
        # Other agent harnesses
        #
        # Every harness namespace offers the same three options with the same
        # entry shapes as workspace.bob.*; each provisions that harness's
        # native files in the target directory:
        #
        #   workspace.claude.*   — .claude/rules/, .claude/skills/, .mcp.json
        #   workspace.opencode.* — .opencode/rule/, .opencode/skills/,
        #                          opencode.json
        #   workspace.codex.*    — AGENTS.md (concatenated), .codex/skills/,
        #                          .codex/config.toml (stdio servers only)
        #   workspace.piagent.*  — AGENTS.md (concatenated), .pi/skills/,
        #                          .pi/mcp.json
        #   workspace.hermes.*   — .hermes.md (concatenated),
        #                          .hermes/skills/, .hermes/mcp-servers.yaml
        #                          (merge fragment for ~/.hermes/config.yaml)
        #
        # Example — Claude Code:
        #
        # workspace.claude.rules."my-rules.md" = '''
        #   # My Claude rules
        # ''';
        #
        # workspace.claude.skills."my-skill".source = ./skills/my-skill;
        #
        # workspace.claude.mcpServers."my-server" = {
        #   command = "npx";
        #   args    = [ "-y" "my-server@latest" ];
        # };
        #
        # For HTTP servers under the new namespaces, set `url` (and optional
        # `headers`) instead of `command`. Note: `alwaysAllow` is only
        # supported by workspace.bob.mcpServers.
        # -----------------------------------------------------------------------

        # -----------------------------------------------------------------------
        # workspace.packages
        #
        # Nix packages whose binaries are symlinked into .local/bin/ in the
        # target directory, making them available without altering $PATH globally.
        # -----------------------------------------------------------------------
        # workspace.packages = [ pkgs.ripgrep pkgs.jq ];

        # -----------------------------------------------------------------------
        # workspace.native
        #
        # Set to false when provisioning an environment where the Nix store is
        # not available (containers, restricted CI runners, etc.).  In non-native
        # mode the engine rejects workspace.packages, source-based file entries,
        # and MCP server commands that start with /nix/store/.
        #
        # Default: true
        # -----------------------------------------------------------------------
        # workspace.native = true;

        # -----------------------------------------------------------------------
        # workspace.assertHostBinaries
        #
        # Short executable names that must be present on the target host when
        # workspace.native = false.  At provision time alice checks each name
        # against a host binaries manifest file (default: .alice/host-binaries in
        # the target directory; override with --host-binaries <file>).
        #
        # Produce the manifest by running, e.g.:
        #   ls /usr/local/bin /usr/bin /bin | sort -u > .alice/host-binaries
        #
        # Ignored (with a warning) when workspace.native = true.
        # -----------------------------------------------------------------------
        # workspace.assertHostBinaries = [ "node" "npx" ];

      };
    }

    # ---------------------------------------------------------------------------
    # To pull files from an external git repository, add a fetchGit call in a
    # let block and reference it with utils.repo:
    #
    # { pkgs, utils, ... }:
    #
    # let
    #   my-skills-repo = builtins.fetchGit {
    #     url = "ssh://git@github.com/your-org/your-skills-repo.git";
    #     ref = "main";
    #     # Pin to a specific commit for reproducibility:
    #     # rev = "abc1234...";
    #   };
    # in
    # {
    #   workspaces."my-workspace" = {
    #     workspace.bob.skills."UpstreamSkill.md" = {
    #       source = utils.repo my-skills-repo "skills/UpstreamSkill.md";
    #     };
    #   };
    # }
    # ---------------------------------------------------------------------------
    WORKSPACE_NIX
      fi

      echo "alice: created $dest"
    }

    # ---------------------------------------------------------------------------
    # cmd_switch — implement `alice switch`
    # ---------------------------------------------------------------------------
    cmd_switch() {
      local workspace_file=""
      local target_dir=""
      local ws_name=""
      local nix_system=""
      local ws_native=""           # "" = defer to module; "1" = native; "0" = non-native
      local -a ws_harnesses=()     # --harness accumulates here; empty = defer to module
      local host_binaries_file=""  # "" = use default (.alice/host-binaries in target dir)
      local dry_run=0
      local force=0
      local no_clean=0
      local clean_flag=0

      # Parse options
      while [ "$#" -gt 0 ]; do
        case "$1" in
          -f|--file)           workspace_file="$2";    shift 2 ;;
          -t|--target)         target_dir="$2";        shift 2 ;;
          -n|--name)           ws_name="$2";           shift 2 ;;
          -s|--system)         nix_system="$2";        shift 2 ;;
          --native)            ws_native="1";          shift   ;;
          --no-native)         ws_native="0";          shift   ;;
          --harness)           ws_harnesses+=("$2");   shift 2 ;;
          --host-binaries)     host_binaries_file="$2"; shift 2 ;;
          --dry-run)           dry_run=1;              shift   ;;
          --force)             force=1;                shift   ;;
          --no-clean)          no_clean=1;             shift   ;;
          --clean)             clean_flag=1;           shift   ;;
          -h|--help)           usage; exit 0 ;;
          *) echo "alice switch: unknown option: $1" >&2; usage >&2; exit 1 ;;
        esac
      done

      # Apply defaults
      if [ -z "$workspace_file" ]; then
        workspace_file=".alice/workspace.nix"
      fi
      if [ -z "$target_dir" ]; then
        target_dir="."
      fi

      # Resolve to absolute paths so Nix can reference them as path literals
      workspace_file="$(realpath "$workspace_file")"

      if [ ! -f "$workspace_file" ]; then
        echo "alice switch: workspace file not found: $workspace_file" >&2
        exit 1
      fi

      if [ ! -d "$target_dir" ]; then
        echo "alice switch: target directory does not exist: $target_dir" >&2
        exit 1
      fi

      target_dir="$(realpath "$target_dir")"

      # Determine system string
      if [ -z "$nix_system" ]; then
        nix_system="$(nix eval --impure --raw --expr 'builtins.currentSystem')"
      fi

      # Auto-detect workspace name if not supplied.
      #
      # The workspace file path is an absolute path produced by `realpath`, so
      # it is safe to splice directly into a Nix --expr string as a bare path
      # literal (e.g. /home/user/workspace.nix is valid unquoted Nix syntax).
      # This avoids the need for a separate helper .nix file and bypasses the
      # `nix eval -f <func>` limitation where --arg is not applied automatically.
      if [ -z "$ws_name" ]; then
        ws_name="$(nix eval --impure --raw --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
          in
          builtins.head (builtins.attrNames mod.workspaces)
        " 2>/dev/null)" || true

        if [ -z "$ws_name" ]; then
          echo "alice switch: could not auto-detect workspace name from $workspace_file" >&2
          echo "              Pass --name <name> explicitly." >&2
          exit 1
        fi
        echo "alice: detected workspace name '$ws_name'"
      fi

      # Auto-detect workspace.native if not overridden on the command line.
      local ws_native_resolved
      if [ -n "$ws_native" ]; then
        ws_native_resolved="$ws_native"
      else
        ws_native_resolved="$(nix eval --impure --raw --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
            ws = mod.workspaces.\"$ws_name\" or {};
            native = (ws.workspace or {}).native or true;
          in
          if native then \"1\" else \"0\"
        " 2>/dev/null)" || true
        # Default to native if eval fails or returns nothing
        if [ -z "$ws_native_resolved" ]; then
          ws_native_resolved="1"
        fi
      fi

      # ---------------------------------------------------------------------------
      # Host binaries manifest check (non-native mode only)
      # ---------------------------------------------------------------------------
      if [ "$ws_native_resolved" = "0" ]; then
        # Resolve manifest path
        local manifest_path
        if [ -n "$host_binaries_file" ]; then
          manifest_path="$host_binaries_file"
        else
          manifest_path="$target_dir/.alice/host-binaries"
        fi

        # Read assertHostBinaries from the workspace module
        local assert_binaries_json
        assert_binaries_json="$(nix eval --impure --json --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
            ws = mod.workspaces.\"$ws_name\" or {};
          in
          (ws.workspace or {}).assertHostBinaries or []
        " 2>/dev/null)" || assert_binaries_json="[]"

        # Only proceed with manifest check if assertHostBinaries is non-empty
        if [ "$assert_binaries_json" != "[]" ] && [ -n "$assert_binaries_json" ]; then
          if [ ! -f "$manifest_path" ]; then
            echo "alice switch: host binaries manifest not found: $manifest_path" >&2
            echo "              Create the manifest with one binary name per line, e.g.:" >&2
            echo "                ls /usr/local/bin /usr/bin /bin | sort -u > $manifest_path" >&2
            echo "              Or pass --host-binaries <file> to specify a different path." >&2
            exit 1
          fi

          # Check each asserted binary is present in the manifest.
          # nix eval --json gives us a JSON array; we iterate with a simple
          # approach using nix itself to print newline-separated names.
          local assert_binaries_list
          assert_binaries_list="$(nix eval --impure --raw --expr "
            let
              pkgs = import <nixpkgs> {};
              mod  = import $workspace_file {
                inherit pkgs;
                utils      = { root = p: p; repo = _: p: p; };
                workspaces = {};
              };
              ws = mod.workspaces.\"$ws_name\" or {};
              bins = (ws.workspace or {}).assertHostBinaries or [];
            in
            pkgs.lib.concatStringsSep \"\n\" bins
          " 2>/dev/null)" || assert_binaries_list=""

          local missing_binaries=""
          while IFS= read -r bin_name; do
            [ -z "$bin_name" ] && continue
            if ! grep -qxF "$bin_name" "$manifest_path"; then
              missing_binaries="$missing_binaries $bin_name"
            fi
          done <<< "$assert_binaries_list"

          if [ -n "$missing_binaries" ]; then
            echo "alice switch: the following host binaries are declared in workspace.assertHostBinaries" >&2
            echo "              but are not listed in the manifest ($manifest_path):" >&2
            for b in $missing_binaries; do
              echo "                - $b" >&2
            done
            echo "              Add the missing names to the manifest, or fix workspace.assertHostBinaries." >&2
            exit 1
          fi
        fi
      else
        # Native mode: warn if assertHostBinaries is non-empty (it will be ignored)
        local native_assert_check
        native_assert_check="$(nix eval --impure --raw --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
            ws = mod.workspaces.\"$ws_name\" or {};
            bins = (ws.workspace or {}).assertHostBinaries or [];
          in
          if bins != [] then \"nonempty\" else \"\"
        " 2>/dev/null)" || native_assert_check=""

        if [ "$native_assert_check" = "nonempty" ]; then
          echo "alice: warning: workspace.assertHostBinaries is set but workspace.native = true; host binary assertions will not be checked." >&2
        fi
      fi

      # ---------------------------------------------------------------------------
      # --harness <name> (repeatable): override workspace.harnesses for this
      # invocation.  Validated before invoking nix so an unsupported name
      # fails fast with a clear message.  Keep this list in sync with
      # modules/harnesses/ — the engine's workspace.harnesses enum is the
      # authoritative set and re-checks every name at evaluation time.
      # ---------------------------------------------------------------------------
      local -a supported_harnesses=(bob claude opencode)
      local -a harness_list=()
      local -A harness_seen=()
      local harness
      for harness in "''${ws_harnesses[@]}"; do
        if ! printf '%s\n' "''${supported_harnesses[@]}" | grep -qxF "$harness"; then
          echo "alice switch: unsupported harness: $harness" >&2
          echo "              supported: ''${supported_harnesses[*]}" >&2
          exit 1
        fi
        if [ -z "''${harness_seen[$harness]+x}" ]; then
          harness_seen["$harness"]=1
          harness_list+=("$harness")
        fi
      done

      # JSON array of the effective harness list; the empty string defers
      # to the module's workspace.harnesses value.  Harness names come from
      # the validated set above, so quoting needs no escaping.
      local ws_harnesses_json=""
      if [ "''${#harness_list[@]}" -gt 0 ]; then
        ws_harnesses_json="["
        local first=1
        for harness in "''${harness_list[@]}"; do
          if [ "$first" = 1 ]; then first=0; else ws_harnesses_json+=","; fi
          ws_harnesses_json+="\"$harness\""
        done
        ws_harnesses_json+="]"
        echo "alice: harnesses overridden to: ''${harness_list[*]}"
      fi

      local -a prov_args=()
      [ "$dry_run" = 1 ]    && prov_args+=(--dry-run)
      [ "$force" = 1 ]      && prov_args+=(--force)
      [ "$no_clean" = 1 ]   && prov_args+=(--no-clean)
      [ "$clean_flag" = 1 ] && prov_args+=(--clean)

      alice_build_and_provision "''${prov_args[@]}"
    }

    # ---------------------------------------------------------------------------
    # cmd_clean — implement `alice clean`
    #
    # Re-evaluate the workspace and run the provisioning script in
    # --clean-only mode: only assets recorded in .alice/workspace.lock that
    # the configuration no longer declares are removed.
    # ---------------------------------------------------------------------------
    cmd_clean() {
      local workspace_file=""
      local target_dir=""
      local ws_name=""
      local nix_system=""
      local dry_run=0
      local force=0

      while [ "$#" -gt 0 ]; do
        case "$1" in
          -f|--file)   workspace_file="$2"; shift 2 ;;
          -t|--target) target_dir="$2";     shift 2 ;;
          -n|--name)   ws_name="$2";        shift 2 ;;
          -s|--system) nix_system="$2";     shift 2 ;;
          --dry-run)   dry_run=1;           shift ;;
          --force)     force=1;             shift ;;
          -h|--help)   usage; exit 0 ;;
          *) echo "alice clean: unknown option: $1" >&2; usage >&2; exit 1 ;;
        esac
      done

      if [ -z "$workspace_file" ]; then
        workspace_file=".alice/workspace.nix"
      fi
      if [ -z "$target_dir" ]; then
        target_dir="."
      fi

      workspace_file="$(realpath "$workspace_file")"

      if [ ! -f "$workspace_file" ]; then
        echo "alice clean: workspace file not found: $workspace_file" >&2
        exit 1
      fi
      if [ ! -d "$target_dir" ]; then
        echo "alice clean: target directory does not exist: $target_dir" >&2
        exit 1
      fi

      target_dir="$(realpath "$target_dir")"

      if [ -z "$nix_system" ]; then
        nix_system="$(nix eval --impure --raw --expr 'builtins.currentSystem')"
      fi

      if [ -z "$ws_name" ]; then
        ws_name="$(nix eval --impure --raw --expr "
          let
            pkgs = import <nixpkgs> {};
            mod  = import $workspace_file {
              inherit pkgs;
              utils      = { root = p: p; repo = _: p: p; };
              workspaces = {};
            };
          in
          builtins.head (builtins.attrNames mod.workspaces)
        " 2>/dev/null)" || true

        if [ -z "$ws_name" ]; then
          echo "alice clean: could not auto-detect workspace name from $workspace_file" >&2
          echo "             Pass --name <name> explicitly." >&2
          exit 1
        fi
      fi

      local ws_native_resolved
      ws_native_resolved="$(nix eval --impure --raw --expr "
        let
          pkgs = import <nixpkgs> {};
          mod  = import $workspace_file {
            inherit pkgs;
            utils      = { root = p: p; repo = _: p: p; };
            workspaces = {};
          };
          ws = mod.workspaces.\"$ws_name\" or {};
          native = (ws.workspace or {}).native or true;
        in
        if native then \"1\" else \"0\"
      " 2>/dev/null)" || true
      if [ -z "$ws_native_resolved" ]; then
        ws_native_resolved="1"
      fi

      local ws_harnesses_json=""

      local -a clean_args=(--clean-only)
      [ "$dry_run" = 1 ] && clean_args+=(--dry-run)
      [ "$force" = 1 ]   && clean_args+=(--force)

      alice_build_and_provision "''${clean_args[@]}"
    }

    # ---------------------------------------------------------------------------
    # Entry point — dispatch on subcommand
    # ---------------------------------------------------------------------------
    if [ "$#" -eq 0 ]; then
      usage
      exit 1
    fi

    subcommand="$1"
    shift

    case "$subcommand" in
      init)      cmd_init   "$@" ;;
      switch)    cmd_switch "$@" ;;
      clean)     cmd_clean  "$@" ;;
      add)       cmd_add    "$@" ;;
      -h|--help) usage; exit 0 ;;
      *)
        echo "alice: unknown subcommand: $subcommand" >&2
        usage >&2
        exit 1
        ;;
    esac
  '';
}
