# Proposal: init-from-flake-per-system

## Why

`alice init --flake` only understands the flat `workspaceConfigurations.<name>` layout. Real publishers — notably nixpkgs-alice — wrap the output in `forEachSystem` (`workspaceConfigurations.<system>.<name>`, mirroring `packages`/`apps`), so alice lists the system strings as "available workspaces" and rejects valid names like `workspace-bootstrap`. Supporting both layouts makes `init --flake` work with the ecosystem as it actually publishes.

## What Changes

- `alice init --flake` detects the layout of the referenced flake's `workspaceConfigurations` output during its validation eval: **flat** (values are workspace configuration objects, keyed by name) or **system-keyed** (values are per-system attrsets of workspace configuration objects, keyed by system then name).
- Detection: the output is treated as system-keyed when it has an attribute named after the current system (`builtins.currentSystem`, available because the validation eval is impure) whose value is not itself a workspace configuration object (no `configBlock`). This keeps flat flakes that happen to have a system-named workspace working.
- For system-keyed flakes, workspace enumeration, `--name` validation, single-workspace auto-selection, and the not-found listing operate on the current system's attrset.
- The generated `.alice/workspace.nix` selects the workspace through `workspaceConfigurations.${builtins.currentSystem}."name"` for system-keyed flakes (resolved per machine at every `alice switch`, matching the live re-export philosophy — `alice switch` already evaluates impure); flat flakes keep the existing `workspaceConfigurations."name"` selection, unchanged.
- README documents both publisher layouts.

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `alice-init-from-flake`: recreation and name selection/validation accept both flat and system-keyed `workspaceConfigurations` layouts; the generated re-export selects via `builtins.currentSystem` for system-keyed publishers; checks cover the system-keyed path with a mocked `nix`.

## Impact

- `packages/alice/default.nix`: the `init_from_flake` validation eval gains layout detection (hasAttr/getAttr on the current system, avoiding bash-unsafe syntax in the embedded expression) and emits a layout marker alongside the names; the generated-file template selects through the current system when the flake is system-keyed.
- `flake.nix`: the `alice-init-from-flake-creates-file` check gains a system-keyed mock scenario asserting the `${builtins.currentSystem}` selection in the generated file.
- `README.md`: "Recreating a workspace from a flake" documents both layouts.
- No changes to `alice switch`, the workspace engine, or the flat-layout behavior (backwards compatible).
