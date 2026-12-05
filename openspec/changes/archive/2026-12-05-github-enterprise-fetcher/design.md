# Design — github-enterprise-fetcher

## Context

The flake's lib outputs today are workspace-construction helpers
(`mkWorkspaceConfig`, `mkWorkspace`, and their `…In` variants); none of
them fetches anything. Fetching private source from GitHub Enterprise
needs credentials, and in a flake the two obvious places to get them are
both closed: pure evaluation forbids `builtins.getEnv` and running
external processes, and derivation inputs must be store paths — a netrc
containing a token must never become one. The remaining opening is the
fixed-output derivation itself: FODs may use the network, and under the
default `sandbox = relaxed` (or with `__noChroot`) they run outside the
sandbox namespaces as the invoking user — where the `gh` CLI's
authentication already works. That is where this fetcher puts the entire
gh → netrc → curl sequence.

### Empirical findings (probes under /tmp/opencode/ghe-fetcher-probe/, Nix 2.34.8, sandbox = relaxed)

- **FOD builders run as the invoking user with the real filesystem.**
  Both a `__noChroot = true` FOD and a plain FOD under
  `sandbox = relaxed` printed `uid=1000(jcraig)` and read
  `/home/jcraig/.config/gh/hosts.yml` (mode 0600, owner jcraig) — the
  build could reach the invoking user's gh config. `__noChroot` is kept
  in the design so the derivation also works where the sandbox is
  stricter; Nix permits `__noChroot` only on fixed-output derivations,
  which this is.
- **The builder environment is sanitized but the real fs is visible.**
  `HOME=/homeless-shelter`, no ambient `gh` on `PATH`, and `/usr/bin` is
  not on `PATH` — `getent` must be invoked by absolute path
  (`/usr/bin/getent passwd "$(id -un)"`) to resolve the invoking user's
  home and derive `GH_CONFIG_DIR`.
- **gh works inside the build.** With `GH_CONFIG_DIR` pointed at the
  real config and gh supplied as a `nativeBuildInput`: `gh auth status
  --json hosts` exits 0 and reports per-host `state` / `login` /
  `tokenSource` (gh 2.100 requires an explicit field — `--json hosts`,
  bare `--json` errors); `GH_HOST=<host> gh api user -q .login` and
  `gh auth token --hostname <host>` both succeed — including
  keyring-backed tokens (`tokenSource: keyring`) — because the build
  runs as the invoking user.
- **The enterprise tarball URL and netrc auth are confirmed.**
  `https://github.ibm.com/api/v3/repos/<owner>/<repo>/tarball/<rev>`
  (GHES path-prefix API) returned HTTP 200 fetched with the assembled
  netrc and HTTP 401 without it — the netrc is what authenticates.
- **curl CA configuration in the sandbox.** stdenv forces
  `NIX_SSL_CERT_FILE=/no-cert-file.crt` (the nixpkgs curl hard-fail
  default) and the patched binary ignores it; curl's native
  `CURL_CA_BUNDLE` env works — setting
  `CURL_CA_BUNDLE = "${cacert}/etc/ssl/certs/ca-bundle.crt"` makes HTTPS
  fetches succeed inside the build.
- **Hash pinning.** A deliberately wrong `outputHash` fails with the
  standard mismatch error printing `got: sha256-…` — the supported
  first-use pinning workflow (no need for a special mode).
- **Nix string gotcha.** bash `${#var}` collides with Nix interpolation
  inside `''` strings and must be written `''${#var}` (l21 family).

## Goals / Non-Goals

### Goals

- `lib.fetchFromGithubEnterprise { domain; owner; repo; rev; hash; }`
  returns a fetchzip-style FOD: repo content at the top level
  (stripRoot), pinned by SRI sha256.
- The prescribed gh-driven netrc method runs entirely inside the fetch
  derivation: host-auth check with bail, `gh api user` login,
  `gh auth token` password, temporary netrc, cleanup after the fetch.
- The token never reaches the Nix store, a derivation attribute, or a
  build log.
- Hermetic flake checks cover the happy path, the bail path, and the
  netrc lifecycle with a mock gh — no network, no credentials.
- The fetcher composes downstream: `utils.repo (fetchFromGithubEnterprise
  { … }) "skills/my-skill"` works wherever a store path works.

### Non-Goals

- No `github.com` support — nixpkgs `fetchFromGitHub` already covers it.
- No git-clone semantics: no submodules, no `.git`, no `leaveDotGit` —
  the API tarball is the only source.
- No token caching or sharing between invocations — each build
  re-assembles the netrc from gh (the token is only materialized for the
  duration of one fetch).
- No new `workspace.*` options or engine changes — the fetcher is a lib
  output consumers compose with `utils.repo` themselves.
- No rev → hash bump tooling (a `nvfetcher`-style updater); the mismatch
  error is the pinning workflow.
- No aarch64/darwin special-casing — the recipe is platform-neutral.

## Decisions

### D1 — The impurity lives inside a `__noChroot` fixed-output derivation

Pure eval forbids `getEnv`/exec, and a netrc cannot be a derivation
input without putting the token in the store. A FOD is the one context
that may use the network; `__noChroot = true` (allowed only on FODs)
plus the probe-verified "builds run as the invoking user" behavior gives
the builder access to the user's gh config through the real filesystem.
The output stays content-addressed, so the impurity is confined to the
first fetch — afterwards the hash pins the content and any machine (or
CI with a cache) substitutes it without credentials.

Rejected alternatives:
- `builtins.fetchTree` with the daemon's `netrc-file` — pure flake eval
  forbids impure fetchers, and it moves the secret into global nix
  config.
- A pre-materialized `netrcFile` parameter (nixpkgs `fetchgit` style) —
  either the token becomes a store path or every caller re-implements
  the assembly; the `gh`-driven method is exactly what this change
  automates away.
- `git -c credential.helper='!gh auth git-credential'` — works for git
  URLs but the prescribed mechanism is a netrc, and curl's
  `--netrc-file` covers the tarball fetch with a single tool.

### D2 — Hermetic core, impure edges as parameters

The derivation takes `gh ? pkgs.gh` and `ghConfigDir ? null`. By default
`gh` comes from the flake's pinned nixpkgs (the sanitized build PATH has
no ambient gh — probe-verified) and the builder resolves the invoking
user's config via `/usr/bin/getent passwd "$(id -un)"` →
`$HOME/.config/gh`. Checks override both: a mock gh script and a fixture
config dir, no real credentials anywhere. This also gives multi-user
Nix deployments (where no-chroot FODs may run as a `nixbld` user that
cannot read the invoking user's 0600 gh config) an explicit escape
hatch: pass `ghConfigDir` pointing at a readable config.

### D3 — URL shape and domain normalization

`domain` accepts `https://github.ibm.com`, `github.ibm.com`, or a value
with a trailing slash; it is normalized by stripping the scheme
(default `https` when absent) and trailing slash. The host part feeds
the gh hostname (`GH_HOST`, `--hostname`), the netrc `machine` line, and
`${domain}/api/v3/repos/${owner}/${repo}/tarball/${rev}` — the GHES
path-prefix API form, probe-verified (200 with netrc, 401 without).
`rev` accepts anything the tarball endpoint accepts (full or short SHA,
tag, branch); full SHAs are documented as the reproducible choice.

### D4 — Netrc lifecycle

The builder writes the netrc with `mktemp` (respecting the build's
`$TMPDIR`), `chmod 600`, `printf 'machine %s\nlogin %s\npassword %s\n'`,
and registers `trap 'rm -f "$netrc"' EXIT` before any use — so the file
is removed after the source is fetched, on success or failure. The
builder never echoes the token (no `set -x`; gh's own status output
redacts). The netrc path lives only in the build's private temp dir;
nothing token-bearing is ever interpolated into a derivation attribute
(l1 context rules).

### D5 — fetchzip semantics implemented in place, not by wrapping fetchzip

nixpkgs `fetchzip` is itself a FOD whose inputs must exist at eval
time — it cannot consume a netrc assembled during its own build. The
fetcher therefore implements the equivalent directly: `curl -sSfL
--netrc-file` → `tar xzf` → strip the single GitHub archive root
directory (fallback: keep as-is when the archive has multiple roots) →
install to `$out`, with `outputHashMode = "recursive"` and
`outputHashAlgo = "sha256"` from the `hash` argument. `CURL_CA_BUNDLE`
is set to nixpkgs `cacert` (D-probe finding; `NIX_SSL_CERT_FILE` is
forced to the hard-fail default by stdenv and ignored by the patched
curl).

### D6 — Check strategy: mock gh + `file://` fixture, plus a directly drivable script

The FOD's builder is factored so its core is a standalone script
(exposed as a `passthru` attribute) parameterized by environment
(`GH`, `GH_CONFIG_DIR`, URL parts, `out`, `TMPDIR`); the derivation
invokes it and checks can run it directly. Two checks:

- **`github-enterprise-fetcher` (end-to-end).** A mock `gh`
  (`writeShellScriptBin`, argv logged to a file — the
  `cleanupMockNix`/`mockNixStore` precedent) answers `auth status
  --json hosts` (host authenticated), `GH_HOST=… api user -q .login`,
  and `auth token --hostname`. The "enterprise host" is a `file://`
  tree fixture shaped `api/v3/repos/<owner>/<repo>/tarball/<rev>`
  containing a fixture tarball with a single `<owner>-<repo>-<rev>/`
  root and sentinel files. The check builds the fetcher with
  `domain = "file://<fixture>"`, `gh = mockGh`, and the pinned fixture
  hash, then asserts the sentinel files sit at the top level of the
  fetched output (stripRoot) — proving auth check → netrc → fetch →
  unpack → hash with zero network.
- **`github-enterprise-fetcher-netrc-lifecycle` (script-level).** Runs
  the passthru script directly against mock gh variants in a scratch
  `TMPDIR`: asserts the netrc content (`machine`/`login`/`password`
  lines) and 0600 permissions; that it is gone after both successful
  and failed runs (trap); that a mock reporting the host
  unauthenticated makes the script exit non-zero with an instructive
  message naming the host and the `gh auth login` remedy; and that the
  (fake) token never appears in captured output.

Real-host validation stays manual — CI has no enterprise credentials by
design; the recipe (probe against `github.ibm.com`, pin via the
mismatch error, rebuild) is documented in `docs/TESTING.md`.

### D7 — Surface and naming

`lib.fetchFromGithubEnterprise` mirrors the `lib.mkWorkspaceConfig`
precedent: callable self-contained (defaults to the flake's pinned
nixpkgs at `builtins.currentSystem`, an impure-eval-context default),
with an optional `pkgs` argument for pure-eval callers who already have
a set. The implementation lives in a new
`lib/fetchFromGithubEnterprise.nix`. The name follows the requester's
spelling (`Github`, not nixpkgs' `GitHub`) to match the requested call
site. `hash = ""` is rejected at evaluation time with an instructive
error explaining the fake-hash → `got:` mismatch pinning workflow
(probe-verified) rather than a cryptic SRI parse failure.

## Risks / Trade-offs

- **Machine-local first fetch.** Building the FOD requires the invoking
  user's gh authentication for the host; the bail error names the
  remedy. Hash-pinned rebuilds substitute from any cache without
  credentials.
- **Multi-user Nix where no-chroot builds run as `nixbld`.** The
  getent-resolved config would be the build user's; the `ghConfigDir`
  parameter is the documented escape hatch (D2). The probe machine runs
  no-chroot FODs as the invoking user, so this is a documented caveat,
  not a validated path.
- **Keyring-backed tokens.** gh resolved `tokenSource: keyring` inside
  the probe builds (same-user, no-chroot). Setups requiring an
  interactive keyring at fetch time would fail the `gh auth token` step;
  the failure surfaces as a non-zero fetch with gh's own error.
- **`sandbox = true` deployments.** `__noChroot` is documented as
  FOD-only and should apply; validation under strict sandboxing is a
  task (5.2) rather than a probe-verified fact. If refused, the README
  documents the `sandbox = relaxed` (default) requirement.
- **Tarball determinism.** GitHub archives are the same substrate
  nixpkgs `fetchFromGitHub` pins; content is hash-pinned regardless.
- **Secret hygiene.** The token exists only as a 0600 temp file during
  one build, read by curl; never a store path, never a derivation
  attribute, never echoed (D4). The lifecycle check asserts cleanup and
  log absence with a fake token.

## Migration Plan

None. The change is purely additive: a new lib output, two new checks,
and documentation. No existing output, check, or engine behavior
changes.

## Open Questions

None — the fetch pipeline, the gh inspection surface, the sandbox
behavior, and the pinning workflow are pinned by the probes under
`/tmp/opencode/ghe-fetcher-probe/`; the residual sandbox=true and
multi-user questions are framed as validation tasks (5.2) with the
`ghConfigDir` escape hatch already designed in.
