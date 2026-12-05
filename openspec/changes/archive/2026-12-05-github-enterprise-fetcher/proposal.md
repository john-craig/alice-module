## Why

Workspace authors and this repository's own examples increasingly need to
pull assets (skill trees, rules, whole source repos) from GitHub Enterprise
hosts such as `github.ibm.com`. nixpkgs' `fetchFromGitHub` targets
`github.com`'s `api.github.com` endpoint and has no per-host credential
story beyond a pre-existing netrc file the caller must create and keep
secret. The only component that already knows a valid username and token
for every enterprise host a developer uses is the `gh` CLI — but nothing
in the flake ecosystem turns `gh`'s authentication into a Nix source
fetch. Today the only options are hand-maintained `~/.netrc` recipes or
vendoring, both of which leak secrets or drift.

## What Changes

- **New flake library output `lib.fetchFromGithubEnterprise`.** A fetcher
  factory matching the nixpkgs `fetchFromGitHub` shape, but for GitHub
  Enterprise hosts and authenticated through `gh`:

  ```nix
  alice-module.lib.fetchFromGithubEnterprise {
    domain = "https://github.ibm.com";
    owner   = "my-owner";
    repo    = "my-repo";
    rev     = "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef";
    hash    = "sha256-…";
  }
  ```

  It returns a fixed-output derivation (fetchzip semantics): the
  repository content unpacked at the top level — GitHub's
  `<owner>-<repo>-<sha>` archive root stripped — pinned by the SRI
  sha256 `hash`, and composable downstream (`utils.repo
  (fetchFromGithubEnterprise { … }) "skills/my-skill"`).
- **Impure netrc assembly inside the fetch derivation.** The derivation's
  builder invokes `gh` to assemble a temporary `.netrc`:
  1. `gh auth status --json hosts` checks that the `domain`'s host is an
     authenticated gh host, **bailing with an instructive error before any
     fetch** if it is not;
  2. the netrc `login` comes from `gh api user -q .login` (run against the
     host) and the `password` from `gh auth token --hostname <host>`;
  3. the netrc is written to a `mktemp` file in the build's `TMPDIR`,
     `chmod 600`, used by `curl --netrc-file` to fetch
     `${domain}/api/v3/repos/${owner}/${repo}/tarball/${rev}`, and
     **removed by an exit trap after the source is fetched** — it never
     enters the Nix store and never appears in build logs, including when
     a step fails.
- **Impurity contract made explicit and injectable.** The fetcher is
  inherently machine-local (it needs the invoking user's gh
  authentication); once fetched, the hash pins the content for anyone.
  The `gh` binary and the gh config directory are overridable parameters
  (`gh ? pkgs.gh`, `ghConfigDir`), which is what makes hermetic checks
  possible.
- **Hermetic flake checks.** Two new checks exercise the fetcher with a
  mocked `gh` (the `cleanupMockNix` / `mockNixStore` precedent) and a
  `file://` fixture standing in for the enterprise host — no network, no
  credentials: an end-to-end check (auth check → netrc → fetch → unpack →
  stripRoot → pinned hash) and a script-level check (bail path, netrc
  content and 0600 permissions, cleanup on success and failure, token
  never echoed).
- **Documentation.** README gains the `lib.fetchFromGithubEnterprise`
  flake-output section (signature, impurity contract, hash-pinning
  workflow); `docs/TESTING.md` documents the checks and the manual
  real-host validation recipe.

## Capabilities

### New Capabilities

- `github-enterprise-fetcher`: Defines the contract for
  `lib.fetchFromGithubEnterprise` — the argument shape and return
  semantics, the gh-driven temporary-netrc assembly and its cleanup, the
  enterprise tarball-URL fetch, the hash-pinning workflow, and the
  hermetic checks that exercise all of it with a mock gh.

### Modified Capabilities

(none)

## Impact

- `lib/fetchFromGithubEnterprise.nix` (new) — the fetcher function; a new
  `lib/` directory in the repository layout.
- `flake.nix` — new `lib.fetchFromGithubEnterprise` output; two new
  checks (fixtures: mock `gh`, fixture tarball, `file://` API tree).
- `README.md` — flake-outputs section, repository layout, impurity and
  pinning documentation.
- `docs/TESTING.md` — the two new checks and the manual real-host
  validation recipe.
- No changes to `modules/workspaces.nix`, existing lib outputs, or any
  existing check; purely additive.
