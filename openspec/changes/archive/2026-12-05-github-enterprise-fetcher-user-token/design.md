# Design — github-enterprise-fetcher-user-token

## Context

The fetcher's credential story is the invoking user's gh config: the
builder resolves the real home through getent, checks the host with
`gh auth status`, and assembles the netrc from `gh api user` and
`gh auth token`. That fails exactly where CI runs: pipeline machines
have no gh login, but they do have tokens — commonly a short-lived
GitHub App user access token (`ghu_…`) minted for the run.

gh's own auth model already covers this shape. A token supplied through
the environment takes precedence over stored config, and the
GHES-specific pair is `GH_HOST=<host>` + `GH_ENTERPRISE_TOKEN=<token>`
(`GH_TOKEN` serves `github.com`). User-anchored token families —
`gho_` (OAuth app user token, what `gh auth login` itself mints) and
`ghu_` (GitHub App user access token, the web/device flow) — answer
`GET /user`; `ghs_` installation tokens are server identities and do
not; `ghr_` are refresh tokens, not access tokens.

The remaining question is plumbing: pure evaluation forbids
`builtins.getEnv`, and the builder environment is sanitized — so
neither the derivation attributes nor a plain `$VAR` in the script can
carry a machine-local path. Nix's sanctioned opening is `impureEnvVars`
on the fixed-output derivation: the listed variables are passed from
the environment of the process invoking the build into the builder
(the nixpkgs `fetchurl` `http_proxy` precedent). That is where this
change puts the token-file path.

### Empirical findings (probes under /tmp/opencode/ghe-token-probe/, Nix 2.34.8, sandbox = relaxed)

- **`impureEnvVars` reaches a `__noChroot` FOD builder.** A probe FOD
  (`impureEnvVars = [ "GHE_PROBE_TOKEN_FILE" ]`) observed the
  variable's value from the invoking environment
  (`observed=/…/token.txt`) and `observed=MISSING` when unset — pinned
  via the mismatch error in both directions, so both builds genuinely
  ran rather than reusing a store path.
- **Pure evaluation accepts it, and each build re-reads the invoking
  environment.** The same FOD behind a flake output: `nix build
  .#flake-probe --rebuild` succeeds with the variable set and fails
  with a hash mismatch (content `observed=MISSING`) when it is unset —
  the passthrough is a genuine build-time read of the invoking
  process's environment, not an eval-time capture.
- **gh identifies a user from an env token with no config.** With
  `GH_CONFIG_DIR` pointing at an empty directory,
  `GH_HOST=github.ibm.com GH_ENTERPRISE_TOKEN=<token> gh api user -q
  .login` returns the login — verified on both the locked nixpkgs gh
  2.93.0 and the ambient 2.100.0.
- **Both gh versions also report env tokens in `auth status`.** The
  host appears with `tokenSource: "GH_ENTERPRISE_TOKEN"` and state
  `success` even with an empty config dir. The design does not depend
  on this reporting (D4): the identification call is the validation.

## Goals / Non-Goals

### Goals

- `userAccessTokenPathEnvVar`: the name of an impure environment
  variable for the path to a file containing a user access token. The
  token is the credential for the retrieval; the netrc login is
  obtained from the token itself.
- Token mode needs no gh config directory: no stored login, no
  keyring, no getent resolution.
- Secret hygiene identical to stored-config mode (D4 of the original
  change): the token only ever exists in the 0600 temp netrc for one
  fetch, exit-trap cleanup on success and failure, never echoed, never
  a store path or derivation attribute.
- Hermetic, credential-free checks for every token-mode path.
- An unset parameter means byte-identical behavior — the same
  derivation store path as today.

### Non-Goals

- No `ghs_` installation-token support — they are not user identities;
  they get a targeted bail, not a code path.
- No refresh-token exchange (`ghr_` → access token) — it needs the
  App's client secret and an OAuth round trip; out of scope.
- No secret-manager integration, no token caching between builds, no
  changes to the fetch/unpack/install pipeline or the hash-pinning
  workflow.
- No `github.com` support (unchanged non-goal of the fetcher).

## Decisions

### D1 — The env var reaches the builder via `impureEnvVars`

The builder environment is sanitized (probe finding of the original
change), so the token-file path must come through Nix's explicit
passthrough: `impureEnvVars = [ userAccessTokenPathEnvVar ]`, declared
only when the parameter is set so that an unset parameter yields the
byte-identical derivation of today (no attribute, same store path,
existing checks unaffected). `impureEnvVars` is FOD-only in Nix — this
is a FOD, and `__noChroot` already relies on the same FOD-only escape.
Probe-verified including the pure-eval flake path.

Rejected alternatives:
- Baking the path into the derivation at eval time (`builtins.getEnv`)
  — forbidden in pure evaluation and would cache a machine-local path
  into the store.
- Reading the token at eval time — the token would enter the store.
- A fixed conventional variable name without the parameter — removes
  caller flexibility and collides namespaces; naming it is one
  argument.

### D2 — The parameter names the variable; the script resolves it by indirection

`buildCommand` exports `GHE_TOKEN_PATH_ENV_VAR='<name>'` (the *name*,
not the value), and the fetch script resolves the path with bash
indirection — `${!GHE_TOKEN_PATH_ENV_VAR:-}` — keeping the script
decoupled from the caller's variable name. The script alone embodies
the "name of a variable" semantics, so hermetic checks drive exactly
what the derivation runs, via the existing `GHE_*` environment
contract.

Rejected alternative: generating the expansion in `buildCommand` by
nested Nix interpolation (`''${${name}}`) so the script would see a
flat `GHE_TOKEN_FILE`. It works, but it is the l21
nested-indented-string fragility in a security-relevant path, and it
gives the script two ways to receive the path (the generated variable
or a direct export) with no way to tell them apart.

### D3 — Token-mode credential flow

When `GHE_TOKEN_PATH_ENV_VAR` is set, the script (1) resolves the path
by indirection and bails instructively if the variable is unset, the
file is missing/unreadable, or the trimmed content is empty; (2) bails
on `ghs_`/`ghr_` prefixes (D6); (3) identifies the user with
`GH_HOST="$GHE_HOST" GH_ENTERPRISE_TOKEN="$token" gh api user -q
.login` — a per-command export matching the existing per-command
`GH_HOST` pattern, so the token never enters the wider script
environment; (4) writes the netrc with that login and the token as the
`password` — `gh auth token` is not invoked, the token is already in
hand. Everything downstream (netrc lifecycle, curl fetch, unpack,
install) is unchanged. `GH_ENTERPRISE_TOKEN` is chosen over `GH_TOKEN`
because the fetcher is enterprise-only and `GH_HOST` +
`GH_ENTERPRISE_TOKEN` is the documented GHES pair — probe-verified on
both gh versions.

### D4 — The stored-config auth check is skipped; the identification call is the validation

`gh auth status --json hosts` consults the stored config — exactly
what token mode does not use (and CI machines do not have). Skipping it
also removes the config-dir resolution step entirely. The
identification call replaces it as the before-fetch validation: an
invalid or expired token fails `gh api user`, which bails before any
fetch with an instructive message. Notably, both probed gh versions
report env tokens in `auth status` anyway (`tokenSource:
"GH_ENTERPRISE_TOKEN"`) — but relying on that reporting would couple
the check to gh's introspection surface rather than the token's actual
validity.

### D5 — Mutual exclusivity and parameter validation at evaluation time

`userAccessTokenPathEnvVar` and `ghConfigDir` together throw at
evaluation time: they are competing credential sources, and
`ghConfigDir`'s purpose — pointing at stored credentials — contradicts
token mode. A non-null value must be a non-empty shell identifier
(`[A-Za-z_][A-Za-z0-9_]*`) because the script expands it by name; the
empty string is the one call-site mistake worth a dedicated message,
mirroring the `hash = ""` precedent.

### D6 — Token-family prefix sniff

`ghs_` (installation token — a server identity, `/user` fails) and
`ghr_` (refresh token — not an access token) get a targeted bail
*before* the identification call, because their remedies differ from
"token invalid": use a user access token (`gho_`/`ghu_`), or use the
access token rather than the refresh token. All other families —
`gho_`, `ghu_`, classic and fine-grained PATs, GHES-internal formats —
pass through to the identification call, which is the authoritative
validation.

### D7 — Hermetic check strategy: script-level, like the netrc-lifecycle precedent

A new check, `github-enterprise-fetcher-user-token`, drives
`passthru.fetchScript` directly with a scratch token file,
`GHE_TOKEN_PATH_ENV_VAR` naming an exported variable, the mock gh, and
the recording mock curl. The mock gh is extended to assert that `api
user` arrives with `GH_ENTERPRISE_TOKEN` matching the token-file
content (proving the script exported the token it read) and gains a
`GH_MOCK_API_USER_FAIL` switch for the identification-failure bail.
The check asserts the happy path (no `auth status` invocation; netrc
`login` from the mock's identification answer and `password` from the
token file; fixture tarball unpacked; TMPDIR cleaned; token never in
captured output) and every bail path.

Derivation-level `impureEnvVars` coverage stays a manual recipe
(docs/TESTING.md): the values are read from the environment of the
process invoking the build, which a check derivation cannot
hermetically provide. A check that required the developer's shell to
export a variable would break `nix flake check` greenness on machines
without it — rejected.

## Risks / Trade-offs

- **Short-lived tokens.** `ghu_` user access tokens expire (~8h
  default) and carry App-manifest permissions — the tarball endpoint
  needs Contents: read, and the App must be installed on the org. They
  are per-run CI credentials, which composes with the FOD model: only
  the first build needs the credential; hash-pinned rebuilds
  substitute from any cache without it.
- **`impureEnvVars` provenance.** The value is read from the
  environment of the process invoking the build — probe-verified on
  this machine (single-user local Nix, and the flake/pure-eval path
  with forced rebuilds). Documented, not special-cased.
- **Token in memory during the build.** The same exposure as the
  stored-config mode's netrc assembly; the exit trap and no-echo rules
  apply unchanged, and the token-mode check asserts them with a fake
  token.
- **Coupling to gh's env-token precedence.** Probe-verified on the
  locked gh 2.93.0; env-token precedence is long-standing documented
  gh behavior.

## Migration Plan

None. The parameter is optional and defaults to null; an unset
parameter produces the byte-identical derivation (no `impureEnvVars`
attribute, same store path). Consumers adopt it by passing one
argument.

## Open Questions

None — the `impureEnvVars` passthrough (including pure evaluation),
the config-less token identification, and the mutual-exclusivity
surface are pinned by the probes under /tmp/opencode/ghe-token-probe/.
