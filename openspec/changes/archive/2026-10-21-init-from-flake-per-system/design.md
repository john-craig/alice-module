# Design: init-from-flake-per-system

## Context

`init_from_flake` (packages/alice/default.nix) validates the `--flake` reference with one impure eval — `attrNames flake.workspaceConfigurations` — and generates a re-export selecting `workspaceConfigurations."<name>"`. Publishers like nixpkgs-alice wrap the output in `forEachSystem` (`workspaceConfigurations.<system>.<name>`), so the enumeration yields system strings and valid names are rejected. `alice switch` already evaluates with `nix build --impure` and uses `builtins.currentSystem`, so per-system resolution at switch time is available. See proposal.md — Why.

## Goals / Non-Goals

**Goals:**

- `alice init --flake` works against both flat and system-keyed publishers.
- Flat-layout behavior — including the byte-exact generated file — is unchanged.
- System-keyed resolution is live: the generated file selects through `builtins.currentSystem`, so switching on a different machine re-exports that machine's workspace.

**Non-Goals:**

- Changing the flat convention, the workspace engine, or `alice switch`.
- Supporting system-keyed outputs that lack the current system (the output then behaves as before: names list whatever the top level exposes).
- Cross-system pinning (e.g. `--system` for `init`); the current machine is used.

## Decisions

### D1: One eval emits layout + names; detection via hasAttr/getAttr

The validation eval becomes a `let … in` expression that computes, without `${…}` interpolation syntax (the expression is embedded in a bash double-quoted string inside a Nix indented string — a literal `${` there would be captured by bash or Nix expansion, so `builtins.hasAttr`/`builtins.getAttr` are used instead of dynamic attributes):

```nix
let
  wcs = (builtins.getFlake "REF").workspaceConfigurations or {};
  sys = builtins.currentSystem;
  hasSys = builtins.hasAttr sys wcs;
  bucket = if hasSys then builtins.getAttr sys wcs else {};
  systemKeyed = hasSys && !(bucket ? configBlock);
  selected = if systemKeyed then bucket else wcs;
in
  (if systemKeyed then "system" else "flat") + "\n" +
  builtins.concatStringsSep "\n" (builtins.attrNames selected)
```

`--raw` output is a layout marker line followed by the names; bash splits on the first newline. The `? configBlock` guard keeps a flat flake with a workspace literally named like a system from being misdetected (forcing one wsCfg to test for `configBlock` is the same evaluation cost the system-keyed path pays anyway). For flat flakes without system-named workspaces, values are never forced — enumeration cost is unchanged.

### D2: Generated selection via a bash `sel_expr` heredoc variable

The template's selection line becomes `wsCfg = sourceFlake.workspaceConfigurations''${sel_expr}."''${name_escaped}";` where bash sets `sel_expr` to the empty string (flat — the generated line stays byte-identical) or `'.${builtins.currentSystem}'` (system-keyed). Heredoc expansion is single-pass, so the `${…}` inside the variable's *value* lands verbatim in the generated file and is evaluated by Nix at every `alice switch`. A trailing `''${sel_comment}` emits a short per-system explanation comment only in system-keyed mode. In the Nix indented string, the literal `$` is written with the `''$` escape; the embedded eval expression avoids `${` entirely (D1).

### D3: Extend the existing mocked check, don't add a new one

The mock in `alice-init-from-flake-creates-file` already `cat`s `$NIX_MOCK_NAMES` — the test data simply gains a first line holding the layout marker, matching the new eval output format, so the mock itself is unchanged. A new system-keyed scenario feeds `system` + `workspace-bootstrap` and asserts the generated file contains `workspaceConfigurations.${builtins.currentSystem}."workspace-bootstrap"` (written with the `''$` escape in the check source); the existing flat scenarios assert the unchanged selection. Real-world verification additionally runs the real CLI against the local nixpkgs-alice checkout and against this flake (flat), asserting the generated files evaluate.

## Risks / Trade-offs

- [Flat flake with a workspace named like a system forces that wsCfg during detection] → One extra evaluation, only in that pathological case; correctness is preserved by the `configBlock` guard.
- [System-keyed flake that does not list the current system] → Falls back to top-level enumeration (system strings listed), same as today; no new failure mode.
- [Layout marker as first output line] → `--raw` output is opaque to users; the marker is internal to the CLI and never printed.

## Migration Plan

Backwards compatible; flat publishers see no difference. Rollback is reverting the two files. nixpkgs-alice needs no change — `alice init --flake <nixpkgs-alice> --name workspace-bootstrap` starts working as-is.
