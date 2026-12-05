## Why

`fetchFromGithubEnterprise` has exactly one credential source today:
the invoking user's gh config directory — a stored login or keyring,
resolved through the real passwd entry inside the no-chroot build. A
machine that holds a *token* but has no gh login cannot use the fetcher
at all. CI pipelines that mint short-lived GitHub App user access
tokens (`ghu_…`) per run, or automation provisioned with a bare token
file, must today hand-assemble a netrc — precisely the toil the fetcher
exists to automate away — or fake a gh config directory.

gh itself has no such limitation: an environment-provided token takes
precedence over stored config, and `gh api user` identifies the token's
user with no config directory at all (probe-verified on both the locked
nixpkgs gh 2.93.0 and the ambient 2.100.0). The fetcher should accept
that credential shape: a user access token supplied as a file whose
path arrives, at build time, through a named impure environment
variable.

## What Changes

- **New optional parameter `userAccessTokenPathEnvVar`.** When set, it
  is the *name* of an impure environment variable for the path to a
  file containing a user access token. That token is used as the
  credential for the retrieval, and the user's name for the netrc is
  obtained from it — from the token itself, not from any stored gh
  config.
- **The impure variable reaches the builder through `impureEnvVars`.**
  The fetch derivation declares the named variable in `impureEnvVars` —
  Nix's sanctioned passthrough for fixed-output derivations (the
  nixpkgs `fetchurl` `http_proxy` precedent) — so the value from the
  environment of the process invoking the build (e.g.
  `GHE_TOKEN_FILE=/run/secrets/token nix build …`) is visible inside
  the otherwise-sanitized builder. Probe-verified on this Nix
  (2.34.8), including the pure-eval flake path with forced rebuilds.
- **Token-mode credential flow.** The builder resolves the path through
  the named variable, reads and trims the token, and bails with an
  instructive error before any fetch when the variable is unset, the
  file is missing/unreadable/empty, or the token belongs to a family
  that cannot identify a user (`ghs_` installation tokens, `ghr_`
  refresh tokens). It then asks gh to identify the token's user —
  `GH_HOST=<host> GH_ENTERPRISE_TOKEN=<token> gh api user -q .login`
  (env tokens take precedence over stored config; no config dir is
  resolved or consulted) — which doubles as validation: an invalid or
  expired token fails before any fetch. The netrc `password` is the
  token itself; `gh auth token` is not invoked.
- **The stored-config auth check is skipped in token mode.** The
  `gh auth status --json hosts` pre-check consults exactly the stored
  config that token mode does not use; the identification call
  replaces it as the before-fetch validation.
- **Mutual exclusivity.** `userAccessTokenPathEnvVar` and `ghConfigDir`
  together fail at evaluation time with an instructive error — they are
  competing credential sources.
- **Secret hygiene unchanged.** The token exists only as the 0600
  temporary netrc for the duration of one fetch, removed by the exit
  trap on success and failure alike; it is never a store path, a
  derivation attribute, or build-log output.
- **Hermetic check.** A new script-level check drives
  `passthru.fetchScript` with a mock token file and the existing
  mock-gh pattern (extended to assert gh received the token through
  `GH_ENTERPRISE_TOKEN`): netrc content, cleanup, every bail path, and
  absence of the token in captured output — no network, no
  credentials. The derivation-level `impureEnvVars` wiring is
  documented as a manual real-host recipe (its value comes from the
  invoking environment, which a check cannot hermetically provide).
- **Documentation.** README gains the parameter, the token-mode
  impurity contract, and token-family guidance (`gho_`/`ghu_` are
  suitable user credentials; `ghs_` is not a user identity; `ghu_`
  tokens are short-lived per-run CI credentials — and only the first
  build needs the credential, since hash-pinned rebuilds substitute
  without it); `docs/TESTING.md` documents the new check and the
  manual recipe.

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `github-enterprise-fetcher`: The argument surface gains
  `userAccessTokenPathEnvVar` (mutually exclusive with `ghConfigDir`);
  the before-fetch validation and netrc-assembly requirements gain
  their token-mode branches (login derived from the token itself,
  password = token, stored-config check skipped); a new requirement
  covers the token-file authentication contract end to end; the
  hermetic-checks requirement gains the token-mode scenarios.

## Impact

- `lib/fetchFromGithubEnterprise.nix` — the signature
  (`userAccessTokenPathEnvVar ? null`), the conditional `impureEnvVars`
  declaration, the token-mode branches of the fetch script, and
  eval-time validation (mutual exclusivity, identifier shape).
- `flake.nix` — the mock gh extended (env-token assertion,
  identification-failure switch) and one new check
  (`github-enterprise-fetcher-user-token`).
- `README.md` — signature table, token-mode impurity contract,
  token-family guidance.
- `docs/TESTING.md` — the new check and the manual real-host recipe.
- Behavior when the parameter is unset is byte-identical to today (the
  derivation carries no `impureEnvVars` attribute and evaluates to the
  same store path); the two existing fetcher checks are unchanged and
  must stay green.
