# mkCredentialedMcpServer — stdio MCP wrapper that populates env from a helper.
#
# Curried over the pkgs that will build the launcher:
#
#   fn = import ./mkCredentialedMcpServer.nix pkgs;
#   fn { mcpServer = { command = "…"; args = []; env = {}; alwaysAllow = []; }
#      ; credentialHelper = { helperCommand = "op read"; credentials = [ {
#                              name = "USPTO_API_KEY";
#                              identifier = "op://Vault/Item/key";
#                            } ]; }
#      ; helperPackage ? pkgs._1password-cli
#      ; wrapperName  ? "credentialed-mcp-server" }
#   →   mcpServerType-shaped attrset (command = launcher, args/env passthrough)
#
pkgs:
let lib = pkgs.lib; in
{ mcpServer
, credentialHelper
, helperPackage ? pkgs._1password-cli
, wrapperName   ? "credentialed-mcp-server"
, }:

let
  fail = msg: throw "alice mkCredentialedMcpServer: ${msg}";

  # Validate helperCommand is non-empty, normalize to list of words.
  helperWords =
    if !(credentialHelper ? helperCommand) then
      fail "credentialHelper.helperCommand is required and must be a non-empty string or list."
    else let raw = credentialHelper.helperCommand; in
    if builtins.isString raw then
      if raw == "" then fail "credentialHelper.helperCommand must not be empty."
      else lib.splitString " " (lib.trim raw)
    else if builtins.isList raw then
      let words = builtins.filter (s: s != "") raw; in
      if builtins.length words == 0 then
        fail "credentialHelper.helperCommand must not be empty."
      else words
    else fail "credentialHelper.helperCommand must be a string or a list of strings.";

  creds =
    if !(credentialHelper ? credentials) then
      fail "credentialHelper.credentials is required and must be a non-empty list."
    else credentialHelper.credentials;

  # -- validation of mcpServer and creds ------------------------------------

  # url stdio check: mcpServer may carry url (HTTP) or command (stdio).
  # The engine enforces "exactly one". Here we only credential-wrap stdio,
  # so url must be absent.
  _checkUrl =
    if (mcpServer ? url) && mcpServer.url != null && mcpServer.url != "" then
      fail "only stdio (command) servers can be credentialed; set command, not url."
    else null;

  # command must be non-empty.
  _checkCommand =
    let cmd = mcpServer.command or null; in
    if cmd == null || (builtins.isString cmd && cmd == "") then
      fail "mcpServer.command is required and must be a non-empty string."
    else null;

  _checkCredsNonEmpty =
    if !builtins.isList creds then
      fail "credentialHelper.credentials must be a list."
    else if builtins.length creds == 0 then
      fail "credentialHelper.credentials must not be empty."
    else null;

  _checkCredsShape =
    let
      bad = lib.findFirst
        (c:
          let nm = c.name or ""; id = c.identifier or ""; in
          (!builtins.isString nm || nm == "") || (!builtins.isString id || id == ""))
        null creds;
    in if bad != null then
         fail "each credential must have a non-empty name and identifier (string), got name=${builtins.toJSON (bad.name or null)} identifier=${builtins.toJSON (bad.identifier or null)}."
       else null;

  # Collision: credential name collides with a key in mcpServer.env — reject.
  _checkEnvCollision =
    let
      envKeys = builtins.attrNames (mcpServer.env or {});
      bad = lib.findFirst (c: lib.elem c.name envKeys) null creds;
    in if bad != null then
         fail "credential name '${bad.name}' collides with a key already in mcpServer.env — remove the static env entry and let the credential provide it."
       else null;

  # Duplicate credential names — reject.
  _checkDupNames =
    let
      names = map (c: c.name) creds;
      uniq  = lib.unique names;
    in if builtins.length names != builtins.length uniq then
         let firstDup = lib.findFirst (n: builtins.length (builtins.filter (m: m == n) names) > 1) null names; in
         fail "duplicate credential name '${firstDup}'."
       else null;

  # Force all checks.
  _ok = _checkUrl == null && _checkCommand == null && _checkCredsNonEmpty == null
        && _checkCredsShape == null && _checkEnvCollision == null && _checkDupNames == null;

  command = mcpServer.command;

  # One --escape block per credential.
  # Use lib.escapeShellArg for every interpolated token.
  credBlocks = builtins.concatStringsSep "\n" (map (c: let
    helperInvocation = builtins.concatStringsSep " "
      ((map lib.escapeShellArg helperWords) ++ [ (lib.escapeShellArg c.identifier) ]);
  in ''
    if ! value=$(${helperInvocation}); then
      printf 'alice: credential helper failed for %s (identifier: %s)\n' ${lib.escapeShellArg c.name} ${lib.escapeShellArg c.identifier} >&2
      exit 1
    fi
    export ${c.name}="$value"
    unset value
  '') creds);

  launcherText = ''
    set -euo pipefail
    ${credBlocks}
    exec ${lib.escapeShellArg command} "$@"
  '';

  launcher =
    assert _ok;
    pkgs.writeShellApplication {
      name = wrapperName;
      runtimeInputs = [ helperPackage ];
      text = launcherText;
    };
in
  assert _ok;
  {
    command = "${launcher}/bin/${wrapperName}";
    args  = mcpServer.args or [];
    env   = mcpServer.env  or {};
    alwaysAllow = mcpServer.alwaysAllow or [];
  }
