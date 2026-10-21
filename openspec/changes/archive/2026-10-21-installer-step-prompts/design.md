# Design: installer-step-prompts

## Context

`install.sh` currently gates the entire install with one interactive prompt, `confirm_approval()` (the manager-approval "Open Source Software Notice"), plus a bespoke `confirm_wsl_setup()` on the Windows path. `ASSUME_YES` (set by `--yes`) suppresses exactly those two. All other system modifications — the Nix install on every platform, the `nix.conf` experimental-features write, the alice profile install, and the Ubuntu-distribution install on the Windows path — run without any confirmation. See proposal.md — Why.

The script is stateless and idempotent: every step already begins by detecting whether its work is done and skipping with an informational message. Prompts must not break that property.

## Goals / Non-Goals

**Goals:**

- One uniform confirmation mechanism covering every system-modifying installation step on every platform.
- Prompts fire only for work that is actually about to happen (skip checks run first).
- `-y`/`--yes` auto-accepts all installation prompts, with a log line per auto-accepted step.
- Uninstall prompt behavior is completely unchanged.

**Non-Goals:**

- Changing what any step does — only the gate in front of it.
- Any progress persistence or resume bookkeeping beyond the existing detect-and-skip flow.
- Batch/"accept all remaining" interactive options; each prompt is answered individually.

## Decisions

### D1: One generic `confirm_step <label> <description>` helper

A single function replaces `confirm_approval()` and `confirm_wsl_setup()`. It checks `ASSUME_YES` first (logging `Auto-accepted with --yes: <label>.`), otherwise prints the description, asks `Proceed? [y/N]` reading from `/dev/tty` (matching the existing prompt convention), and dies with `Installation cancelled before <label>.` plus re-run guidance on anything but an explicit yes (default "no", like every other prompt in the script).

- *Label* is a short gerund phrase ("installing Nix (single-user) on Linux") reused verbatim in the `--yes` log line and the cancellation error, so unattended runs and declines are self-describing without duplicating text.
- *Description* is the full "This will …" text naming the concrete modification (mode, created paths, UAC/sudo involvement, flake reference).
- *Alternative considered:* keeping per-step bespoke prompt functions (as `confirm_wsl_setup` was). Rejected: eight near-identical copies of the read/case/die dance, and the `ASSUME_YES` handling would have to be repeated (or forgotten) in each.

### D2: Prompts sit inside each step function, after its skip/prerequisite checks

Each `install_*` / `ensure_*` function prompts at its own top, immediately before its first modifying command, after the already-installed detection and prerequisite failures (curl/sudo absence, WSL probes). Consequences:

- Satisfied steps and no-op re-runs never prompt (spec: "Already-satisfied steps are not prompted").
- Hard prerequisite errors surface before the user is asked anything, so a prompt is never immediately followed by a die.
- The Windows two-phase flow (WSL setup exits for a restart, re-run continues) needs no changes: each phase prompts only for the steps it actually performs, and the distro-install path — previously unprompted — gains its prompt for free.

*Alternative considered:* prompting centrally in `main()` before dispatching per platform. Rejected: the step set varies by detection results (single- vs multi-user Nix, distro present or not, alice skip), so `main()` would need to duplicate the detection logic to know what to ask about.

### D3: `-y` as an alias, `--yes` semantics narrowed

Flag parsing accepts `-y|--yes)` → `ASSUME_YES=1`. `--yes` previously suppressed the manager-approval and WSL prompts; it now means "auto-accept every per-step prompt", which is the natural generalization. The uninstall prompts (`confirm_uninstall`, `confirm_uninstall_wsl`) deliberately do not consult `ASSUME_YES`, preserving the existing invariant that silent uninstalls are impossible; this is now spec'd in `installer-confirmation-prompts` rather than only in comments.

### D4: Experimental-features config gets its own prompt

The `nix.conf` write (and possible daemon restart) is a distinct system modification that can fire when Nix is already installed — e.g. a pre-existing Nix without flakes — so folding it into the Nix-install prompt would leave a silent modification path. It gets its own prompt in both `ensure_flakes_enabled()` and `ensure_flakes_enabled_wsl()`.

## Risks / Trade-offs

- [More prompts on a fresh install — up to three per platform, four on Windows] → Each is skippable wholesale with `-y`, and idempotent re-runs prompt only for outstanding work.
- [`--yes` behavior change: it used to skip two prompts, now auto-accepts all install-path prompts] → This is the intended generalization; anyone passing `--yes` already consented to the full unattended install. Uninstall safety is unaffected.
- [Cancel-message claims "completed steps are skipped" but earlier same-run modifications are retained] → Stated explicitly in the message ("completed steps are skipped"), matching the stateless detect-and-skip design; no rollback of accepted steps is attempted.

## Migration Plan

Single-file change plus docs; no state or API migration. Rollback is reverting `install.sh` and the README section. Fresh installs see the new prompts; existing installs re-run prompt-free (all steps detected as satisfied).
