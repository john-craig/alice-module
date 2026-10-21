# Proposal: alice-init-from-flake

## Why

Workspaces can already be distributed as flake outputs (`workspaceConfigurations.<name>`), but consuming one still means hand-writing a `.alice/workspace.nix` re-export wrapper. `alice init` only produces a generic commented-out starter, so users wanting an existing published workspace have no guided entry point — the README's "Quick start" flow can't express "start from that workspace".

## What Changes

- `alice init` gains a `--flake <ref>` flag: instead of the generic starter template, the generated `.alice/workspace.nix` is a **recreation of a workspace published by that flake** — a thin re-export that selects `workspaceConfigurations."<name>"` via `builtins.getFlake` and re-exports `wsCfg.configBlock` together with its `extraModules` under `workspaces."<name>"`. `alice switch` then re-evaluates the upstream workspace on every run, so the local workspace stays in sync with the flake (live re-export, per user decision).
- `alice init` gains `--name <name>` (short `-n`) to select the workspace. When `--flake` is given without `--name` and the flake exposes exactly one workspace, that one is used; with multiple workspaces the command fails listing the available names.
- Before writing the file, init validates the flake reference (via `nix eval`): a flake without a `workspaceConfigurations` output, or a missing name, produces an error listing what is available (or explaining the convention).
- `--name` without `--flake` is a usage error. `--target`/`--force` keep their existing behavior on the from-flake path. Plain `alice init` (no `--flake`) is unchanged.
- A `--flake` value without a URI scheme (e.g. `.` or `/home/me/flake`) is resolved to an absolute `path:` reference; URI-style refs (git+ssh, github:, …) are passed through verbatim.
- The generated file includes a commented-out `wsCfg.override` example showing how to customize the re-exported workspace locally.
- Engine: `wsCfg` gains an `extraModules` attribute exposing the effective extra-modules list, so the re-export is faithful when the source workspace uses inline or call-time extra modules.
- New flake checks validate the from-flake path (generated file content with a mocked `nix` for the validation eval; a pure-evaluation check that the re-export shape evaluates and provisions identically to the source workspace).
- README: `alice init` flag table updated; new section documenting workspace recreation from a flake and the `workspaceConfigurations` convention for publishers.

## Capabilities

### New Capabilities

- `alice-init-from-flake`: `alice init --flake <ref> [--name <name>]` — recreating a published workspace as the initial `.alice/workspace.nix` (live re-export), including name selection/validation, path-reference normalization, flag interactions, and the validating flake checks.

### Modified Capabilities

- `workspace-config-object`: adds the `wsCfg.extraModules` attribute (effective extra-modules list) to the workspace configuration object, enabling faithful re-export of workspaces that use extra modules.

## Impact

- `packages/alice/default.nix`: `cmd_init` — new flags, ref normalization, `nix eval` validation, name defaulting, from-flake file template; usage text.
- `modules/workspaces.nix`: `buildWorkspaceConfig` returns `extraModules` (one line plus comment).
- `flake.nix`: new checks (`alice-init-from-flake-creates-file` and a re-export evaluation check).
- `README.md`: init flag table, "Recreating a workspace from a flake" section, publisher documentation for `workspaceConfigurations`.
- No changes to `alice switch`, the installers, or existing flake outputs (`workspaceConfigurations` itself already exists and is unchanged).
