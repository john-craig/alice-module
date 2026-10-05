## Context

See `proposal.md - Why` for motivation.

The alice-module engine already accepts arbitrary file paths and inline functions as `extraModules`. A `workspace.nix` file is an ordinary Nix expression executed at evaluation time, so it can call `builtins.getFlake` directly — no engine changes are needed. What is missing is a clear example demonstrating the pattern and a flake check that validates it.

The existing `workspaceModules` flake output (e.g., `workspaceModules.git-tools = ./examples/modules/git-tools.nix;`) is the intended distribution mechanism. A downstream workspace obtains a module path by evaluating `(builtins.getFlake <ref>).workspaceModules.<key>` and passing it into `extraModules`.

## Goals / Non-Goals

**Goals:**
- Add `examples/upstream-flake/` — a self-contained flake that publishes a `workspaceModules.sample` output.
- Add `examples/downstream-workspace/` — a `workspace.nix` that fetches the upstream flake via `builtins.getFlake` and uses its module as an `extraModule`.
- Add a `checks.downstream-workspace-evaluates` entry (per system) to `flake.nix` that builds successfully only if the downstream workspace evaluates without error.
- Keep the upstream and downstream examples structurally consistent with existing examples (`git-tools.nix`, `sample-workspace/default.nix`).

**Non-Goals:**
- Changing the engine (`modules/workspaces.nix`) or any existing flake outputs.
- Supporting registry-based or GitHub flake references in tests (local `path:` references only, for hermetic CI).
- Adding new option types or schema changes to the workspace module system.

## Decisions

### D1: upstream-flake is a standalone flake, not a subdirectory of examples/modules

**Chosen**: `examples/upstream-flake/flake.nix` is a complete, minimal flake with its own `inputs`, `outputs`, and a `modules/sample.nix` file alongside it.

**Why**: This mirrors real-world usage where a team publishes a separate repository. A module file alone (like `examples/modules/git-tools.nix`) cannot be fetched via `builtins.getFlake` — a flake.nix wrapper is required.

**Alternative considered**: Reuse `examples/modules/git-tools.nix` directly from a thin wrapper flake. Rejected: a purpose-built `sample.nix` in the upstream flake is clearer and keeps the upstream example self-contained.

### D2: downstream workspace.nix uses a path: flake reference

**Chosen**: The downstream `workspace.nix` references the upstream flake with a relative `path:` reference expressed as `builtins.getFlake "path:${builtins.dirOf (builtins.toString ./workspace.nix)}/../upstream-flake"` (or equivalent).

**Why**: `path:` references are hermetic, require no network access, and work in `nix flake check`. Registry or `github:` references would require network access and lock file management in the test environment.

**Alternative considered**: Hard-code an absolute path. Rejected: non-portable across machines.

### D3: The check uses builtins.tryEval pattern consistent with existing checks

**Chosen**: `downstream-workspace-evaluates` calls `mkWorkspaceConfig` directly and wraps the derivation in `pkgs.runCommand` (returning a `$out` touch), consistent with all other checks in `flake.nix`.

**Why**: Consistency with the existing check pattern; also validates that `.config` is accessible (a full evaluation, not just a parse check).

**Alternative considered**: A `nix eval` subprocess inside a `runCommand`. Rejected: adds a sandboxing dependency and is harder to debug.

### D4: upstream module declares a visible option used by downstream

**Chosen**: `examples/upstream-flake/modules/sample.nix` declares a `workspace.upstreamSample.enable` boolean option and contributes a small rule file when enabled. The downstream workspace sets `workspace.upstreamSample.enable = true`.

**Why**: A module that declares no options and contributes nothing is trivially accepted. A module that actively contributes configuration and whose contribution can be verified (rule file present in evaluated config) gives higher confidence that the full pipeline works.

## Risks / Trade-offs

- **`builtins.getFlake` requires `--impure` or `experimental-features = nix-command flakes` in user environments.** → Both are already required by the existing flake; the check in `flake.nix` runs under the same evaluation context, so no additional configuration is needed.
- **`path:` references in `builtins.getFlake` depend on the upstream directory being present on disk.** → Both examples live in the same repo, so the path is always resolvable in development and CI. The check derivation will fail clearly if the path is wrong.
- **`builtins.getFlake` inside a workspace.nix makes the workspace non-pure.** → This is an inherent characteristic of the pattern; the spec documents it as an accepted trade-off. Downstream consumers using this pattern in their own flakes will need `--impure` or a flake input approach if they want full purity.

## Migration Plan

No migrations needed — this adds new files only. Existing outputs are unchanged.
