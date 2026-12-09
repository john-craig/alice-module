## Context

See `proposal.md` for motivation. The alice CLI is a single `writeShellApplication` bash script
(`packages/alice/default.nix`) whose engine lives in `modules/workspaces.nix`. The current verbs are
`init` (write a starter or flake re-export `workspace.nix`), `switch` (evaluate + provision into a
target directory), and `clean` (re-evaluate in `--clean-only` mode). The closest prior art for
`alice add` is `init_from_flake` (`packages/alice/default.nix:225`): ref normalization, `nix_escape_string`
escaping discipline, and `nix eval --impure` introspection of the flake's `workspaceConfigurations` output
(flat vs `.<system>.<name>` layout detection, the `hasAttr`/`getAttr` pattern, the
single-module auto-select vs. "pass --name" error). The manifest approach replaces ad-hoc
text-surgery on the user's `workspace.nix` with a switch-time layer that already exists as the CLI's
`--harness`/`--no-native` overrides path.

## Goals / Non-Goals

**Goals:**

- Add modules from published flake `workspaceModules` outputs into a locally-checked-out workspace.
- Keep the user's `workspace.nix` untouched; keep the deployed workspace a pure function of the
  user's declarative file plus local CLI-time layers (same contract as today's switches).
- Preserve the `writeShellApplication` bash style, `nix eval --impure` patterns, and Nix
  indented-string escaping discipline already in use.

**Non-Goals:**

- Adding an entire `workspaceConfigurations` workspace into the current one (that's `init --flake`).
- Bare local module paths (`alice add ./foo.nix`) — solvable, but reserved; the chosen `#name`
  grammar leaves room.
- `alice remove` / `alice list` — reserved for a follow-up change.
- GHE-specific fetching beyond what `builtins.getFlake` already does with `git+ssh://` URIs.
- Any change to the evaluation shape (`evalModules` merge, `workspaceOptions`, engine option
  schema). This affects only the build-expression wiring and the CLI.

## Decisions

- **Persistence as an alice-owned Nix list (`.alice/extra-modules.nix`), not a user-file rewrite.**
  Alternatives considered: a generated wrapper around `workspace.base.nix` (the `init --flake`
  re-export pattern ported to extension time) and textual `extraModules = [ ... ]` surgery. The wrapper
  requires a one-time file restructure that breaks muscle memory and existing consumers that expect
  `.alice/workspace.nix` to be the sole source of truth; text surgery on an arbitrary
  hand-authored Nix list has no safe bash implementation with markers. The manifest
  generalizes the existing switch-time layer pattern — `wsHarnessesJSON` and `wsNative` are already
  CLI-time arguments injected into the build expression; `wsExtraModulesFile` (or equivalent arg)
  is the third instance. Tradeoff accepted: the deployed workspace is no longer a pure function of
  `workspace.nix` alone, so flake-level `lib.mkWorkspaceConfig` consumers of the *file* won't
  see local adds — which is correct: working-copy customization of a published workspace
  shouldn't automatically leak into every downstream consumer.
- **Ref grammar: `<flake-ref>[#<module>]` resolved via `workspaceModules`, reusing `init_from_flake`
  mechanics.** `normalize_flake_ref` and `nix_escape_string` are extracted/reused; ref-to-layout
  detection is re-pointed from `workspaceConfigurations` to `workspaceModules`. A single `workspaceModules`
  key auto-selects; multiple require `#name`; an absent `#name` for a multi-key flake errors listing
  the choices. Alternative considered: accepting a positional module name as a second word
  (`alice add <flake-ref> <name>`) — dropped in favor of the `flake#attr` convention
  that maps naturally to Nix attribute selection and composes with flake URIs containing slashes/colons.
- **Ref resolution before any write.** A wrapper helper `inspect_flake_workspaceModules`
  collects the available keys into a bash array (same `layout_and_names`-split pattern), then
  a `resolve_flake_workspaceModule <raw_ref>` function validates and returns the
  `(normalized_ref_escaped, module_name_escaped, module_name)` tuple; only then does
  `cmd_add` call the manifest writer. This keeps the manifest as the atomic commit point.
- **Build-expression change: `mkWorkspace` → `mkWorkspaceConfig ... .provision`.**
  `mkWorkspace` (`modules/workspaces.nix:1995`) passes *no* call-time extraModules; the new
  `buildWorkspaceExpr` takes an optional `extraModulesFile` path-or-null and does
  `engine.mkWorkspaceConfig wsName workspaceFile { extraModules = import extraModulesFile; }.provision pkgs`
  (using the same `BUILD_WORKSPACE_NIX`-interpolation pattern as the current
  `workspacesDir`). Two sites wire this: `switch` (`packages/alice/default.nix:888`)
  and `clean` (`:998`). A helper `locate_workspace` + shared `switch_flow_target`
  extraction is preferred so `add` → `do_switch` doesn't duplicate flag threading; fallback
  is to duplicate the two call-site blocks with the extra arg. Either is acceptable; the wrapper-level
  argument is the non-negotiable part. The legacy `mkWorkspace` entry point
  itself is *not* removed — it merely becomes dead code for this CLI path, which is explicit
  and reviewable.
- **Deploy semantics: `add` then `switch`, forwarded flags, `--no-switch`.**
  `add` is definitionally "extend, then deploy". Forwarded flags are kept to
  (`--dry-run`, `--harness`, `--native`/`--no-native`, `--host-binaries`) because the
  CLI already supports them and there is no ambiguity about target/file/name: `add`
  and the follow-on `switch` apply to the *same* workspace. A clean-slate helper
  `provision_workspace` (extracted from `cmd_switch`) is the shared seam. Alternative
  considered: make `add` always deploy and never accept a `--no-switch` flag — rejected;
  batch `add` scripts need a way to stack several manifests before a single provision.

## Risks / Trade-offs

- **Remote refs require network at both `add` (validate) and `switch` time (re-evaluate).**
  Mitigation: same failure UX as `init --flake` re-exports (explicit note in docs/man
  and the capability, plus early probe before manifest write). Tests for adds
  must use local `path:` fixture flakes (`examples/upstream-flake` is the canonical fixture).
- **Manifest is alice-owned but hand-editable; appends must tolerate drift.**
  A future hand-edit that corrupts the list parses would break `switch`. Mitigation:
  `add` validates the file is a Nix list before appending (a single failing `nix eval --impure`
  probe on the manifest file); on failure, emit a fix-it error and refuse to append. Document
  hand-edit expectations alongside the VCS guidance.
- **`l12` stale-engine failure mode: a rebuilt CLI still carries the prior `modules/` copy.**
  Mitigation: mention `nix build .#alice`/`alice switch`-time surfacing in the task notes and
  in reviewer guidance; never rely on `nix build .#alice` passing to claim engine correctness.
- **Duplicate module effects from layered `extraModules` (inline + manifest + call-time).**
  Purely additive; Nix's `evalModules` concatenation is order-stable. No special deduplication
  beyond "same `<normalizedRef, module>` tuple is considered already-added"; different refs
  that *happen* to yield the same module value are treated as distinct adds (rare; correct).
- **No upward `.alice/` discovery: `add` uses the same `--file`/`--target` defaults as `switch`
  (strictly cwd-relative).** Mitigation: preserve parity rather than introducing a new discovery
  rule — upward search is a separate change if ever wanted.

## Migration Plan

- No data migrations: absent manifest → no behavior change on existing checkouts.
- Rollback: delete `.alice/extra-modules.nix` (or a specific list element), `alice switch`.
- Docs migration: `README.md` quick-start and `docs/` workspace-provisioning pages add the
  `alice add` example and the `.alice/extra-modules.nix` VCS guidance.
