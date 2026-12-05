## Purpose

Defines the contract for `lib.fetchFromGithubEnterprise` — a flake library function that fetches private source from GitHub Enterprise hosts as a hash-pinned Nix derivation, authenticating through the invoking user's `gh` CLI by assembling a temporary `.netrc` that exists only for the duration of the fetch.

## ADDED Requirements

### Requirement: Flake exposes fetchFromGithubEnterprise
The flake SHALL expose `lib.fetchFromGithubEnterprise`, a function accepting an attrset with required `domain`, `owner`, `repo`, `rev`, and `hash` arguments, and optional `pkgs`, `gh`, and `ghConfigDir` arguments. It SHALL return a fixed-output derivation whose output is the fetched repository content.

#### Scenario: returns a hash-pinned unpacked source tree
- **WHEN** `fetchFromGithubEnterprise` is called with `{ domain = "https://github.ibm.com"; owner = "my-owner"; repo = "my-repo"; rev = <sha>; hash = "sha256-…"; }`
- **THEN** the result SHALL be a fixed-output derivation (recursive sha256) whose output contains the repository content at the top level, with GitHub's `<owner>-<repo>-<sha>` archive root directory stripped

#### Scenario: domain is normalized
- **WHEN** `domain` is passed with a scheme and/or a trailing slash (e.g. `https://github.ibm.com/`), or without a scheme (e.g. `github.ibm.com`)
- **THEN** the host SHALL be derived by stripping the scheme (defaulting to `https`) and trailing slash, and SHALL be used consistently as the gh hostname, the netrc `machine`, and the base of the fetch URL

#### Scenario: self-contained and caller-supplied pkgs
- **WHEN** called without `pkgs`
- **THEN** the flake's pinned nixpkgs for the current system SHALL be used, matching the `lib.mkWorkspaceConfig` precedent
- **WHEN** called with `pkgs` from a pure-evaluation context
- **THEN** the caller's package set SHALL be used

### Requirement: Fetcher verifies gh host authentication before fetching
The fetcher SHALL determine whether the `domain`'s host is an authenticated host in `gh` by invoking `gh auth status --json hosts`, and SHALL fail before performing any fetch when the host is not authenticated.

#### Scenario: unauthenticated host bails before fetching
- **WHEN** the host derived from `domain` is not present as an authenticated host in `gh auth status --json hosts` (or gh itself fails)
- **THEN** the fetch SHALL fail with a non-zero exit and an instructive error naming the host and the `gh auth login --hostname <host>` remedy, and no tarball request SHALL be made

#### Scenario: authenticated host proceeds
- **WHEN** the host is present with a successful auth state
- **THEN** the fetch SHALL proceed to netrc assembly

### Requirement: Temporary netrc assembled from gh credentials
The fetcher SHALL assemble the netrc inside the fetch derivation by obtaining the `login` from `gh api user -q .login` run against the host and the `password` from `gh auth token --hostname <host>`, writing `machine <host>`, `login`, and `password` lines to a temporary file.

#### Scenario: netrc content and permissions
- **WHEN** the netrc is assembled
- **THEN** it SHALL contain exactly the `machine <host>`, `login <gh api user login>`, and `password <gh auth token>` lines for the host, in a file created via `mktemp` with mode 0600

#### Scenario: token never persisted
- **WHEN** the fetch derivation is built
- **THEN** the token SHALL NOT appear in the derivation's output, in any derivation attribute, or in the build log

### Requirement: Netrc is cleaned up after the fetch
The temporary netrc SHALL be removed when the fetch derivation's builder exits — after the source is fetched — including when a step fails, via an exit trap.

#### Scenario: netrc removed after a successful fetch
- **WHEN** the source derivation has been fetched and the builder exits successfully
- **THEN** the netrc file SHALL no longer exist

#### Scenario: netrc removed when the fetch fails
- **WHEN** any step of the fetch fails
- **THEN** the netrc file SHALL nonetheless be removed

### Requirement: Source is fetched via the enterprise tarball API
The fetcher SHALL fetch `${domain}/api/v3/repos/${owner}/${repo}/tarball/${rev}` with curl using `--netrc-file` pointing at the temporary netrc, following redirects, then unpack the tarball and install the repository content to the output.

#### Scenario: tarball URL with netrc authentication
- **WHEN** the fetch is performed
- **THEN** curl SHALL request `${domain}/api/v3/repos/${owner}/${repo}/tarball/${rev}` with the netrc credentials supplied via `--netrc-file`, and the unpacked repository content SHALL be installed as the derivation output

### Requirement: Hash pinning workflow
The `hash` argument SHALL be a valid SRI sha256 hash. An empty hash SHALL be rejected at evaluation time with an instructive error, and a wrong hash SHALL fail with the standard fixed-output hash-mismatch error that reports the correct hash.

#### Scenario: empty hash yields an instructive error
- **WHEN** `fetchFromGithubEnterprise` is called with `hash = ""`
- **THEN** evaluation SHALL fail with an error explaining the pinning workflow (use a placeholder hash, read the `got:` hash from the mismatch error, and pin it)

#### Scenario: wrong hash reveals the correct hash
- **WHEN** the fetched content does not match the pinned `hash`
- **THEN** the build SHALL fail with a hash-mismatch error that includes the correct SRI hash for pinning

### Requirement: Hermetic checks exercise the fetcher with a mock gh
The flake's `checks` output SHALL include checks that exercise `fetchFromGithubEnterprise` end-to-end with a mocked `gh` CLI and a local fixture standing in for the enterprise host, without network access or real credentials.

#### Scenario: end-to-end check with mock gh and local fixture
- **WHEN** the end-to-end check is built
- **THEN** the fetcher SHALL be driven with a mock gh and a `file://` fixture shaped as the enterprise tarball API path, and the check SHALL assert the fixture's sentinel files are present at the top level of the fetched output (archive root stripped) with the pinned hash matching

#### Scenario: bail-path check with unauthenticated mock host
- **WHEN** the mock gh reports the host as not authenticated
- **THEN** the fetch SHALL exit non-zero with the instructive error naming the host and remedy

#### Scenario: netrc lifecycle is asserted
- **WHEN** the lifecycle check runs the fetch script directly with mock gh in a scratch `TMPDIR`
- **THEN** it SHALL assert the netrc content and 0600 permissions, that the netrc is removed after both successful and failed runs, and that the mock token never appears in captured output
