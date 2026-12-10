## 1. Library function

- [x] 1.1 Create `lib/mkCredentialedMcpServer.nix` with the curried signature
      `pkgs: { mcpServer, credentialHelper, helperPackage ? pkgs._1password-cli, wrapperName ? "credentialed-mcp-server" }`
      building the `writeShellApplication` launcher per design D1–D3
      (literal `export` lines, `lib.escapeShellArg` on every interpolated
      token, `exec <command> "$@"`, helper words from string-or-list
      `helperCommand` with the identifier appended as final argument,
      helper on `runtimeInputs`). Verify by evaluating a test call with
      `nix eval --expr` (import the file, apply a pkgs and a sample
      declaration) and confirming the returned entry is an attrset whose
      `command` is a store path and whose `args`/`env`/`alwaysAllow` pass
      through unchanged.
- [x] 1.2 Add the evaluation-time validation from design D5 (reject `url`
      servers, missing `command`, empty `helperCommand`, empty
      `credentials`, empty `name`/`identifier`, credential-name collision
      with `mcpServer.env`, duplicate credential names; messages prefixed
      `alice mkCredentialedMcpServer:`). Verify each rejection and each
      acceptance by forcing the result inside `builtins.tryEval`
      (`nix eval --expr`) — option/function results are lazy, so the
      probe must force the entry.

## 2. Exposure

- [x] 2.1 Add `lib.mkCredentialedMcpServer = import ./lib/mkCredentialedMcpServer.nix;`
      to the flake's lib outputs (pkgs-curried, documented comment block in
      the style of the `fetchFromGithubEnterprise` entry). Verify with
      `nix eval` that `.#lib.mkCredentialedMcpServer` applied to a pkgs and
      a sample declaration returns an MCP server entry.
- [x] 2.2 Extend the `_module.args` injection in `buildWorkspaceConfig`
      (`modules/workspaces.nix`) to provide
      `aliceLib.mkCredentialedMcpServer` pre-applied to the engine's `pkgs`,
      importing the function via `../lib/mkCredentialedMcpServer.nix`
      (sibling-import pattern like `./harnesses/*.nix`). Verify with a
      scratch workspace config block that references
      `aliceLib.mkCredentialedMcpServer` with no other wiring and evaluates
      successfully via `mkWorkspaceConfig`.

## 3. Flake checks

- [x] 3.1 Add an eval-level check (`checks.<system>.credentialed-mcp-server-eval`
      or equivalent naming consistent with existing checks) asserting the
      accept/reject matrix from design D6: a valid call yields a store-path
      `command` with `args`/`env`/`alwaysAllow` preserved, and each invalid
      declaration (url server, env collision, duplicate name, empty helper
      command) throws. Verify with
      `nix build .#checks.x86_64-linux.<check-name>`.
- [x] 3.2 Add the end-to-end mocked-helper check from design D6: mock
      helper package emitting a sentinel with a trailing newline, workspace
      declaring the credentialed server via `aliceLib` under
      `workspace.agent.mcpServers` with `harnesses = [ "bob" "claude" "opencode" ]`,
      provision into a temp dir, assert identifiers appear in the launcher,
      the sentinel appears in no provisioned/rendered file, then execute the
      rendered launch line and assert the credential equals the
      newline-stripped sentinel, declared args and static env reach the
      server process, and a failing helper aborts with the named
      credential/identifier message. Verify with
      `nix build .#checks.x86_64-linux.<check-name>`.
- [x] 3.3 Run the full `nix flake check` and confirm every pre-existing
      check stays green alongside the new ones (engine change is additive —
      no existing evaluation or rendered output may change).

## 4. Documentation

- [x] 4.1 Document `mkCredentialedMcpServer` in `README.md` alongside the
      existing library functions: usage sketch (the patent-mcp-server
      example from the design), the helper contract (`helperCommand` +
      identifier, 1Password `op read` as the primary pattern), the
      secret-safety guarantee, and the `workspace.native = true`
      requirement. Verify the README renders and matches the implemented
      option names exactly.
- [x] 4.2 Update `docs/TESTING.md` with the new checks and what each
      asserts (mocked helper, sentinel-absence scan, launch-line
      execution). Verify the documented check names match the flake output
      names.
