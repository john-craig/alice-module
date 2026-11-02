## Context

`alice switch` / `alice clean` evaluate the workspace and build the
provisioning derivation with `nix build --impure --no-link
--print-out-paths` (`packages/alice/default.nix`), then execute the
resulting `workspace-<name>` script against the target.  Because no link
or root survives the build, the output and its closure are unrooted the
moment the build completes.

What the deployed target then references from the store:

- `.local/bin/<name>` symlinks created from `workspace.packages` — the
  script contains the literal store paths as `ln -s` targets, so they are
  referenced by the script's derivation output.
- MCP server commands interpolated into generated configs
  (`command = "${pkgs.foo}/bin/foo"`).  File entries with `text` are
  materialised via `writeText` derivations that the script `install`s
  from; a store path inside the text carries string context, so Nix's
  reference scanning makes it a reference of that `writeText` output, and
  transitively of the script.
- `source`-based file entries — same mechanism.

So rooting the provisioning script's own output roots the entire deploy
dependency set.  See proposal.md — Why for the failure mode being fixed.

Empirically verified mechanics (nix-store 2.34.8, unprivileged user):

- `nix-store --add-root <path> -r <out>` creates `<path>` as a symlink to
  `<out>` and registers a uniquely-named symlink in
  `/nix/var/nix/gcroots/auto/` pointing at `<path>`; no extra flag is
  needed.
- The auto entry name is deterministic (derived from the path), so
  repeated registration does not accumulate entries.
- Re-invoking with the same path and a different store path re-points the
  symlink.
- When `<path>` disappears, the auto entry dangles and the collector
  ignores it.
- Roots cannot be moved or renamed: the auto entry pins the absolute
  path.
- `writeShellApplication` wrappers set
  `export PATH="<runtimeInputs>:$PATH"` — the ambient PATH survives, so
  the engine can locate the host's `nix-store` with `command -v`, and
  check sandboxes can supply a mock through the check's
  `nativeBuildInputs`.

## Goals / Non-Goals

**Goals:**

- Deployed workspaces survive garbage collection with zero user action.
- The root's lifecycle follows the target's — no central state, no prune
  command, no stale-root bookkeeping.
- One implementation site that covers every invocation path
  (`alice switch`, `alice clean`, direct script execution, flake
  consumers).
- Registration can never break provisioning.

**Non-Goals:**

- Rooting store paths whose Nix string context was dropped by the user
  (e.g. `builtins.toString` on a path, or paths assembled from
  `readFile`d text).  These are invisible to the closure by Nix
  semantics; the fix is documentation, not heuristics.
- Closing the pre-existing race where a GC runs between `nix build`
  completing and the script starting (the script itself is briefly
  unrooted).  The window is milliseconds and the failure is loud and
  self-explanatory (`no such file or directory`); a rerun fixes it.
- Any `alice` subcommand for root inspection or pruning.
- Per-workspace-option opt-outs: registration is always-on best-effort
  behavior, like the ignore file.

## Decisions

### D1: Root the provisioning script output (single root)

Rooting `<script-out>` protects its closure, which contains every store
dependency of the deploy (see Context).  Alternatives: rooting each
dependency individually (requires discovering deps — either grepping
generated configs, which is heuristic, or tracking them in the lock,
which duplicates Nix's own reference tracking); or rooting at the CLI
layer only (misses direct script invocation and duplicates logic).  A
single root re-pointed per run also gets switch semantics for free:
dropped dependencies lose their root automatically.

### D2: Root location `<target>/.alice/gcroot`

The symlink lives inside the target, and the indirect registration in
`gcroots/auto/` dangles harmlessly once the target is deleted — the
collector ignores unresolvable roots.  This makes the root's lifecycle
identical to the target's with zero bookkeeping.  Alternatives: a central
directory such as `~/.cache/alice/gcroots/<hash>` (survives target
deletion, so it needs stale-root detection and a pruning command);
`/nix/var/nix/gcroots/per-user/` (same problem, plus directory
management).  The known cost — roots cannot be moved — is accepted: a
moved target needs one re-run to re-register (scenario in the spec).

### D3: Engine-side registration, early in the run

The engine script registers before any asset is written.  This covers
all invocation paths from one site and shrinks the window in which a
concurrent GC could collect dependencies mid-provision.  The engine
derives the output to root from its own executable
(`readlink -f "$0"`, up two directories), guarded by a `/nix/store/`
prefix check; a script copied out of the store skips with a note
(becomes the spec's out-of-store scenario).  Alternative considered:
CLI-side registration immediately after `nix build` (would also close
the build→execute race) — rejected as the only mechanism because it
misses direct invocation; not added alongside because the race is
negligible (Non-Goals).

### D4: `nix-store` discovery via the ambient PATH

The engine resolves `nix-store` with `command -v nix-store`, falling
back to the well-known absolute locations
`/run/current-system/sw/bin/nix-store` (NixOS) and
`/nix/var/nix/profiles/default/bin/nix-store` (multi-user installer).
No `nix` package is added to the script's `runtimeInputs`: the wrapper
prefixes its runtimeInputs onto the ambient PATH, so the host's
`nix-store` is reachable without bloating (and re-rooting) the nix
closure in every workspace script.  A side benefit is the test seam:
hermetic checks put a mock `nix-store` on the check's PATH and the
engine finds it through the same ambient lookup.

### D5: Best-effort, non-fatal, distinct messages

- No `nix-store` found → informational note (expected in sandboxes;
  mirrors the not-a-git-repository note).
- Registration command fails → warning naming the failure (stderr), run
  continues.
- Success / dry-run → `registered .alice/gcroot` /
  `would register .alice/gcroot` on stdout, matching the message style
  of the ignore-file step.

Registration is not gated on `workspace.native`: in `native = false`
workspaces there are no store-path assets by definition, and rooting the
script is harmless (its runtime closure is shared with the system).

### D6: Derived state, ignore-file integration only

Like `.alice/.gitignore`, the root is rewritten every run and is not a
lock entry — the lock records deployed content, not anchors.  The ignore
file gains a `.alice/gcroot` self line exactly when the root exists after
the run, so a skipped or failed registration leaves no dangling line.
The line is added by the same self-lines mechanism `workspace-ignore-file`
introduced; that capability's requirements state which lines are listed
and permit more.

## Risks / Trade-offs

- [Store paths with dropped string context are not rooted] → Documented
  in the README: reference MCP binaries with normal interpolation
  (`"${pkgs.foo}/bin/foo"`), never `builtins.toString`-style assembly.
- [A moved target is unprotected until the next run] → Accepted; the
  spec pins one-rerun healing.  Stale dangling auto entries are ignored
  by the collector and cost nothing.
- [Registration could interfere with sandboxed checks] → It cannot: the
  note path triggers when `nix-store` is absent, and success-path checks
  use a mock.  Existing checks that grep run output are unaffected by an
  extra note line.
- [Users surprised by collector registrations under their target] → The
  README documents the file, its purpose, and its self-cleaning
  behavior; it is git-ignored like the rest of `.alice/`.
- [Auto-entry cruft] → Bounded: one entry per registered path; repeated
  runs reuse it (deterministic name).  Only moving targets leaves
  dangling entries, which the collector ignores.

## Migration Plan

No migration: the first run of the new engine against any existing target
registers the root; targets never provisioned again simply never get one.
Rollback is deleting `.alice/gcroot` (and the dangling auto entry is
ignored automatically); the previous engine never touches it.

## Open Questions

None — the mechanics were verified empirically before proposing (see
Context).
