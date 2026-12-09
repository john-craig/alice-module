## Why

Today a user who wants to add a published `workspaceModule` to an existing alice workspace has to hand-edit `.alice/workspace.nix` to splice an `extraModules` entry from `(builtins.getFlake "...").workspaceModules.<name>`, then run `alice switch` separately. `alice init --flake` solved the same problem at *creation* time — it resolves a flake ref and generates a live re-export — but there is no equivalent verb at *extension* time. `alice add` closes that gap: resolve a nix-consumable ref, append the module to the current workspace, and deploy in one step.

## What Changes

- New `alice add <flake-ref>[#<module>]` verb. Positional `<flake-ref>` is a flake URI or local path (same normalization as `init --flake`); optional `#<module>` selects a key from the flake's `workspaceModules` output. Resolution follows the existing `init --flake` UX: no `#name` and a single module auto-selects; multiple modules without an explicit name errors with the available choices; validation happens via `nix eval --impure` before any state is written.
- Alice-owned persistence: `.alice/extra-modules.nix` — a plain Nix list a user never has to hand-edit, read by the provisioning build at switch time (no mutation of the user's `workspace.nix`).
- `alice add` deploys immediately on success by invoking the existing switch flow (refactored to a shared `do_switch` helper), forwarding optional flags (`--dry-run`, `--harness`, `--native/--no-native`, `--force/--no-clean`). A `--no-switch` escape hatch skips the deploy and just updates the manifest.
- The provisioning build expression gains a manifest arg and calls `mkWorkspaceConfig ... { extraModules = import manifest; }.provision` instead of `mkWorkspace` (two existing call sites, `switch` and `clean`, are wired through). No engine-semantic change — `mkWorkspaceConfig`'s call-time `extraModules` is an established, documented feature.
- Existing verbs (`init`, `switch`, `clean`) are otherwise unaffected.

## Capabilities

### New Capabilities

- `alice-add`: CLI `alice add <flake-ref>[#<module>]` resolution, idempotence already-added detection, manifest persistence, and switch-then-deploy lifecycle.

### Modified Capabilities

- `alice-manifest`: Manifest file contract (`.alice/extra-modules.nix` existence, shape, update semantics, when it is read by the build expression, and how it interacts with `.alice/.gitignore` / VCS guidance).

## Impact

- Files: `packages/alice/default.nix` (new `cmd_add`, `normalize_flake_ref` reuse + `#name` handling, ref-resolution helper, shared `do_switch` extraction), `modules/workspaces.nix` build-wrapper call only — no option semantics change.
- UX note: the deployed workspace becomes a function of `workspace.nix` **plus** the manifest. This is intentional and consistent with the CLI's existing switch-time overrides (`--harness`, `--no-native`), which already make deployed state a local layer over the declarative file. Flake-level consumers (`lib.mkWorkspaceConfig` on the file) deliberately do not see local adds — those should be explicit in the publishing workspace itself.
- Remote `<flake-ref>` values require network at both `add` (validation) and `switch` time (re-evaluation via `builtins.getFlake` string), same as `init --flake` re-exports. Out of scope for v1: bare local module files (`./foo.nix`), `workspaceConfigurations` refs (adding a whole workspace), `alice remove`/`alice list` (defer to a follow-up change), and any GHE-specific handling beyond what `builtins.getFlake` already does.
