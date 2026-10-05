## Why

Workspace authors in downstream projects need a way to share reusable workspace modules across repositories without vendoring them. By allowing `extraModules` in a `workspace.nix` file to reference modules published from an upstream flake's `workspaceModules` output (via `builtins.getFlake`), teams can distribute and consume shared workspace configuration as a Nix flake — the same composability model already used for NixOS modules.

## What Changes

- The `workspace.nix` module file format gains first-class support for sourcing `extraModules` entries from the result of `builtins.getFlake`, by consuming any attrset from a flake's `workspaceModules` output.
- A new example, `examples/upstream-flake/`, is added: a minimal flake that defines and exports a `workspaceModules.sample` output pointing to a workspace module file.
- A new example, `examples/downstream-workspace/`, is added: a workspace whose `workspace.nix` calls `builtins.getFlake` to reference the upstream flake and passes one of its `workspaceModules` entries as an `extraModule`.
- A new `checks` entry (`downstream-workspace-evaluates`) is added to `flake.nix` that validates the downstream workspace evaluates successfully.

## Capabilities

### New Capabilities

- `extramodules-from-flake`: Defines the contract by which a `workspace.nix` file may obtain `extraModules` from a flake's `workspaceModules` output using `builtins.getFlake`, and the structure requirements for flakes that publish workspace modules this way.

### Modified Capabilities

- `extra-modules`: Adds a requirement covering the upstream-flake distribution pattern — a flake that exposes `workspaceModules` and a downstream workspace that fetches it via `builtins.getFlake` SHALL evaluate successfully.

## Impact

- `examples/` directory: two new subdirectories added (`upstream-flake/`, `downstream-workspace/`).
- `flake.nix`: new `checks` entry for validating downstream workspace evaluation.
- No breaking changes to existing APIs or existing examples.
- No changes to `modules/workspaces.nix` or engine internals are expected; this capability is already latent given `extraModules` accepts arbitrary module paths/functions.
