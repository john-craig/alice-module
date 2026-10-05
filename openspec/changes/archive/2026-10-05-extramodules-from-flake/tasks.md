## 1. Upstream Flake Example

- [x] 1.1 Create `examples/upstream-flake/modules/sample.nix` — a NixOS-style workspace module that declares `workspace.upstreamSample.enable` (bool, default false) and contributes a `.bob/rules/upstream-sample.md` rule file when enabled. Verify the file is importable as a Nix expression without errors (`nix eval --impure --expr 'import ./examples/upstream-flake/modules/sample.nix'` should not throw a parse error).
- [x] 1.2 Create `examples/upstream-flake/flake.nix` — a minimal flake with `nixpkgs` input that exposes `workspaceModules.sample = ./modules/sample.nix` as a system-independent output. Verify with `nix eval --impure .#workspaceModules.sample` from the `examples/upstream-flake` directory returning a store path.

## 2. Downstream Workspace Example

- [x] 2.1 Create `examples/downstream-workspace/workspace.nix` — a standard workspace module function `{ pkgs, workspaces, utils }:` that calls `builtins.getFlake` with a `path:` reference to `examples/upstream-flake`, passes `upstreamFlake.workspaceModules.sample` as an entry in `extraModules` via `mkWorkspaceConfig`, enables `workspace.upstreamSample.enable = true`, and returns `workspaces."downstream-workspace" = ...`. Verify the file parses without errors.

## 3. Flake Check

- [x] 3.1 Add a `downstream-workspace-evaluates` entry to `checks` in `flake.nix` (inside `forEachSystem`). The check SHALL call `engine.mkWorkspaceConfig` with the downstream `workspace.nix` and `extraModules` sourced from the upstream flake, then wrap the result in a `pkgs.runCommand` that touches `$out`. Verify `nix flake check --impure 2>&1 | grep downstream-workspace-evaluates` shows the check exists.
- [x] 3.2 Run `nix build --impure .#checks.<current-system>.downstream-workspace-evaluates` and confirm it exits zero
