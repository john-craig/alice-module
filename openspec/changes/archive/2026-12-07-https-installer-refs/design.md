## Context

- The extension's `https-source-urls` change (archived 2026-12-06) switched its bundled
  installer snapshot to `git+https://github.com/john-craig/alice-module.git` and named
  this repository's matching edit as pending follow-up. This change is that edit.
- Probes recorded there: the public mirror is anonymously fetchable over HTTPS
  (`git ls-remote` without credentials, `private: false`), its lock graph needs nothing
  internal (root plus one public `github:NixOS/nixpkgs`), and github.ibm.com denies
  anonymous git-over-HTTPS — SSH keys or a credential helper are unavoidable there.
- `install.sh` today: `FLAKE_REF_REMOTE` is `git+ssh://git@github.ibm.com/…`; the usage
  header says `git clone git@github.ibm.com:alice-workspaces/alice-module.git`; the WSL
  failure hint and Windows next-steps note explain SSH-key requirements; `README.md`
  repeats the clone URL, the SSH-keys prerequisite, and a `git+ssh` `nix run` line.
- Verified with Nix 2.34.8: `nix profile add <flake-B>#pkg` against a profile holding
  `<flake-A>#pkg` fails with `An existing package already provides the following file`
  — same-name elements from different flake URLs are distinct profile elements. Every
  existing internal alice entry was installed from the `git+ssh` URL, so switching the
  remote ref without healing the profile breaks the upgrade path for exactly the
  installed base.

## Goals / Non-Goals

**Goals:**

- Anyone — internal or external — can install alice from this repository's installer
  with no SSH keys and no credentials.
- Re-running the installer upgrades an existing alice profile entry regardless of
  which flake reference installed it (native and WSL paths).

**Non-Goals:**

- Changing where development happens: the internal origin stays authoritative, the
  public mirror stays the consumption endpoint (both-remotes convention).
- Pinning the remote install ref or adding rollback semantics — installs resolve the
  latest mirrored commit, as with the extension.
- The `alice init --flake` embedding examples and flake-input pins in `README.md` —
  `git+ssh` remains valid, user-chosen syntax there.
- The extension's bundled snapshot: it gets the same profile-replacement edit as its
  own change (`upgrade-stale-alice-entry`), keeping re-sync convergence.

## Decisions

**Remote reference: the public mirror over `git+https`.** The mirror is anonymous and
its lock graph is clean; the internal origin over `git+https` was rejected because the
instance denies anonymous git access and would impose a credential on every installer
run for a publicly mirrored artifact. The `github:` short scheme is not used for the
same reason the extension rejected it: it routes through api.github.com and this is an
unpinned "latest" runtime ref, not a locked input.

**Profile replacement: remove the existing alice entry before adding.** When
`should_install_alice` proceeds and an alice-owned provider is present, run
`nix profile remove alice` (absence tolerated with a warning) before
`nix profile add`. Rejected: reactive conflict-healing on nix's error text (fragile,
and unworkable inside the WSL path's dash `sh -c` without `PIPESTATUS`) and proactive
`nix profile list` parsing (a parser over nix output formats for no extra effect). The
replace window (removed, then the add fails) is self-healing on re-run. This matches
the extension's `upgrade-stale-alice-entry` change exactly, so a re-sync converges.

**Confirmation text follows the behavior.** The per-step confirmation for the alice
install says an existing installation "is replaced (including entries installed from
an older flake reference)" instead of "upgraded in place" — the replacement happens
after the confirmation, inside the confirmed step.

## Risks / Considerations

- **Mirror lag**: installs resolve the latest mirrored commit; a fix merged internally
  reaches installers only after the mirror sync. Accepted under the mirror convention
  (same acceptance as the extension's change).
- **Replace-then-fail window**: if the add fails after the removal, the profile
  temporarily has no alice; re-running retries (the removal is then a tolerated
  no-op) and the nix error names the failing step.
- **Stale element names**: the removal targets the element name `alice`; flake
  attr-path installs always produce it. A removal that finds nothing is tolerated —
  the add then surfaces nix's own conflict error with its manual remediation, which
  is no worse than today.
