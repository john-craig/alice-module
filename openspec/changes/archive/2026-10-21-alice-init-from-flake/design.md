# Design: alice-init-from-flake

## Context

`alice init` currently writes a generic commented-out starter (packages/alice/default.nix `cmd_init`). Workspaces are already publishable as flake outputs: `workspaceConfigurations.<name>` holds system-independent `wsCfg` objects (flake.nix:112-137, spec'd in `workspace-config-object`), and `wsCfg.configBlock` is documented as re-exportable under a new name (modules/workspaces.nix:1019-1022). However, `configBlock` has `extraModules` stripped (workspaces.nix:1085), so a faithful re-export needs the effective module list too. `alice switch` evaluates workspace files with `nix build --impure`, under which `builtins.getFlake` is already a blessed pattern (spec `extramodules-from-flake`). Checks run inside sandboxed derivations with no Nix daemon — no existing check invokes `nix` at runtime.

## Goals / Non-Goals

**Goals:**

- `alice init --flake <ref> [--name <name>]` generates a `.alice/workspace.nix` that recreates the published workspace as a **live re-export** (user decision): `alice switch` re-evaluates the upstream workspace on every run.
- Faithful recreation: `configBlock` **and** `extraModules` are re-exported.
- Good failure UX: validation before writing, errors list available workspace names.
- Hermetic flake checks despite the sandbox constraints.

**Non-Goals:**

- Static/detached copies of the workspace declaration (rejected by user decision; the print output is documented non-round-trippable — store paths, rendered MCP entries).
- Consuming `packages.<system>.workspace-<name>` outputs (baked derivations, not re-exportable).
- New flake output conventions (uses the existing `workspaceConfigurations`).
- Changes to `alice switch`, the engine's evaluation model, or the installers.
- `ref#workspace` fragment syntax (see Open Questions).

## Decisions

### D1: Generated file is a thin re-export via `builtins.getFlake`

The generated `.alice/workspace.nix`:

```nix
{ pkgs, utils, ... }:

let
  sourceFlake = builtins.getFlake "<ref>";
  wsCfg = sourceFlake.workspaceConfigurations."<name>";
in
{
  workspaces."<name>" =
    wsCfg.configBlock // { extraModules = wsCfg.extraModules; };

  # commented-out wsCfg.override customization example
}
```

`alice switch`'s name auto-detection and build path work unchanged on this file (single `workspaces` key; the module body's `getFlake` evaluates under the existing `--impure` switch evaluation, exactly like `examples/downstream-workspace`). The commented example shows `wsCfg.override (cfg: …)` followed by the same `configBlock // extraModules` re-export shape.

*Alternatives considered:* serializing the evaluated config into the file (lossy — store paths, rendered MCP entries; the archived workspace-print design explicitly rules out round-tripping); importing the upstream *module file* (would require calling it as a function and picking the key — awkward, and no flake output convention exists for module paths of whole workspaces).

### D2: Engine exposes `wsCfg.extraModules`

`buildWorkspaceConfig` already receives the combined module list; the returned wsCfg gains `extraModules = <effective list>` (one attribute plus comment, modules/workspaces.nix:1018-1037). This keeps `configBlock`'s existing semantics (stripped) untouched — the `workspace-config-object` delta adds this as a new requirement. The generated file's `configBlock // { extraModules = …; }` then round-trips through `mkWorkspace`/`mkWorkspaceConfig` exactly like the extended-workspace override example does today.

### D3: Validation and name selection via one `nix eval`

`cmd_init` runs (before any file is written):

```
nix eval --impure --raw --expr
  'builtins.concatStringsSep "\n" (builtins.attrNames
     ((builtins.getFlake "<escaped-ref>").workspaceConfigurations or {}))'
```

- Empty output → error explaining the `workspaceConfigurations` convention.
- `--name` given but absent from the list → error listing available names.
- No `--name` and exactly one name → use it; multiple → error listing names.

The ref and name are escaped (`\` and `"` → `\\`, `\"`) before being embedded in Nix string literals — both in the eval expression and in the generated file (whose heredoc is therefore unquoted, with only the ref/name variables interpolated). Flakes must be enabled for `getFlake` — already a requirement for `nix profile add …#alice` and `alice switch`.

### D4: Path reference normalization

`--flake` values without a URI scheme (`^[A-Za-z][A-Za-z0-9+.-]*:`) are local directories: resolved with `realpath` and embedded as `path:/absolute/path`. URI-style refs pass through verbatim. This makes `alice init --flake .` work in a checkout while keeping remote refs byte-identical in the generated file.

### D5: CLI wiring

`--flake <ref>` (long-only) and `--name <name>` / `-n` (matching `switch`'s flag). `--name` without `--flake` is a usage error. `--target`/`--force` keep their existing behavior; the existing-file refusal runs before validation (cheapest check first). Plain `alice init` writes the unchanged starter template, keeping `alice-init-creates-file` passing.

### D6: Checks — mocked `nix` for content, pure eval for the re-export shape

Checks run in a sandbox without the Nix daemon, so `alice init --flake`'s validation eval cannot run for real.

- **`alice-init-from-flake-creates-file`**: builds a test variant of the CLI via `pkgs.callPackage ./packages/alice { pkgs = pkgs // { nix = mockNix; }; }` where `mockNix` is a `writeShellScriptBin "nix"` that logs its arguments and prints the fixed workspace list. Replacing `pkgs.nix` at callPackage time (rather than PATH shadowing) is deterministic: `writeShellApplication` prepends `runtimeInputs` to `PATH`, so a PATH-shadow would lose to the real nix. The check runs init with and without `--name`, asserts the generated file's re-export content, and asserts the mock was invoked with an expression containing `getFlake` (validation actually ran). Error paths (unknown name, ambiguous flake without `--name`) are asserted via exit codes and stderr listing.
- **`alice-init-from-flake-reexport-evaluates`**: pure evaluation mirroring `downstream-workspace-evaluates` — an inline `writeText` module of exactly the generated shape, with the engine import, flake root, and sample workspace module paths baked in as store paths (no `getFlake`, no network). It asserts the module evaluates via `mkWorkspaceConfig`, and provisions both the re-exported and the direct workspace to temp dirs, comparing the trees with `diff -r` (the same style as the wsCfg.provision idempotence check).

## Risks / Trade-offs

- [Remote flake refs require network/SSH at `alice init` (validation) and at every `alice switch`] → inherent to live re-export and to alice's git+ssh distribution model; the generated file's header comment and the README state it.
- [Flakes must be enabled for `builtins.getFlake` in the switch path] → already required by `nix profile add <flake>#alice` and `alice switch` (nix-command); `install.sh` enables both features.
- [Quoting bugs when embedding ref/name into Nix literals] → central escaping helper used for both the eval expression and the template; workspace names land in quoted attr keys so arbitrary strings remain valid.
- [Mocked-`nix` check could drift from real `nix eval` behavior] → the mock only stands in for the single validation call whose contract (newline-separated name list) is also exercised for real by the re-export evaluation check's inputs; the generated file's Nix is validated for real by the pure check.
- [`workspaceConfigurations` uses `builtins.currentSystem` internally] → existing behavior, only reachable under `--impure` eval, unchanged by this change.

## Migration Plan

Additive change; no existing outputs or CLI behavior change (plain `alice init` is untouched). Rollback is reverting `packages/alice/default.nix`, the one-line engine addition, the new checks, and the README section.

## Open Questions

- Whether to also accept the workspace name as a `ref#name` fragment (e.g. `alice init --flake git+ssh://…#my-ws`); deferrable — the `--name` flag covers the need and a fragment parser can be added later without changing the generated output.
