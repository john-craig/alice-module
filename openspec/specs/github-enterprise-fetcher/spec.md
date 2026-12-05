# github-enterprise-fetcher Specification

## Purpose
Defines the contract for `lib.fetchFromGithubEnterprise` — a flake library function that fetches private source from GitHub Enterprise hosts as a hash-pinned Nix derivation, authenticating through the invoking user's `gh` CLI by assembling a temporary `.netrc` that exists only for the duration of the fetch.

## Requirements

### Requirement: Flake exposes fetchFromGithubEnterprise
The flake SHALL expose `lib.fetchFromGithubEnterprise`, a function accepting an attrset with required `domain`, `owner`, `repo`, `rev`, and `hash` arguments, and optional `pkgs`, `gh`, `ghConfigDir`, and `userAccessTokenPathEnvVar` arguments. It SHALL return a fixed-output derivation whose output is the fetched repository content.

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

#### Scenario: token path and config dir are mutually exclusive
- **WHEN** called with both `userAccessTokenPathEnvVar` and `ghConfigDir` set
- **THEN** evaluation SHALL fail with an instructive error naming both parameters as competing credential sources
- **WHEN** called with `userAccessTokenPathEnvVar` set to a value that is not a non-empty shell identifier
- **THEN** evaluation SHALL fail with an instructive error

### Requirement: Fetcher verifies gh host authentication before fetching
The fetcher SHALL validate its credential before performing any fetch. Unless `userAccessTokenPathEnvVar` is set, it SHALL determine whether the `domain`'s host is an authenticated host in `gh` by invoking `gh auth status --json hosts`, and SHALL fail before performing any fetch when the host is not authenticated. When `userAccessTokenPathEnvVar` is set, the stored-config check SHALL be skipped and the credential SHALL be validated by the token-identification call that derives the netrc login.

#### Scenario: unauthenticated host bails before fetching
- **WHEN** the host derived from `domain` is not present as an authenticated host in `gh auth status --json hosts` (or gh itself fails)
- **THEN** the fetch SHALL fail with a non-zero exit and an instructive error naming the host and the `gh auth login --hostname <host>` remedy, and no tarball request SHALL be made

#### Scenario: authenticated host proceeds
- **WHEN** the host is present with a successful auth state
- **THEN** the fetch SHALL proceed to netrc assembly

#### Scenario: token mode skips the stored-config check
- **WHEN** `userAccessTokenPathEnvVar` is set
- **THEN** the fetch script SHALL NOT invoke `gh auth status`, and the credential SHALL be validated by the token-identification call, which SHALL fail before any fetch when the token is invalid or expired

### Requirement: Temporary netrc assembled from gh credentials
The fetcher SHALL assemble the netrc inside the fetch derivation by obtaining the `login` and `password` and writing `machine <host>`, `login`, and `password` lines to a temporary file. Unless `userAccessTokenPathEnvVar` is set, the `login` SHALL come from `gh api user -q .login` run against the host and the `password` from `gh auth token --hostname <host>`. When `userAccessTokenPathEnvVar` is set, the `password` SHALL be the user access token read from the file named by the impure environment variable, and the `login` SHALL be obtained from the token itself — from `gh api user -q .login` run with `GH_HOST` set to the domain's host and `GH_ENTERPRISE_TOKEN` exported from the token, so gh authenticates with the token rather than any stored credentials.

#### Scenario: netrc content and permissions
- **WHEN** the netrc is assembled
- **THEN** it SHALL contain exactly the `machine <host>`, `login`, and `password` lines for the host, in a file created via `mktemp` with mode 0600

#### Scenario: token never persisted
- **WHEN** the fetch derivation is built
- **THEN** the token SHALL NOT appear in the derivation's output, in any derivation attribute, or in the build log

#### Scenario: token-mode netrc derives both fields from the token
- **WHEN** `userAccessTokenPathEnvVar` is set and the named environment variable points at a readable file containing a user access token
- **THEN** the netrc `password` SHALL be that token and the `login` SHALL be the login gh reports when identifying the token's user, and `gh auth token` SHALL NOT be invoked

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
The flake's `checks` output SHALL include checks that exercise `fetchFromGithubEnterprise` with a mocked `gh` CLI and a local fixture standing in for the enterprise host, without network access or real credentials, covering both the stored-config mode and the user-access-token mode.

#### Scenario: end-to-end check with mock gh and local fixture
- **WHEN** the end-to-end check is built
- **THEN** the fetcher SHALL be driven with a mock gh and a `file://` fixture shaped as the enterprise tarball API path, and the check SHALL assert the fixture's sentinel files are present at the top level of the fetched output (archive root stripped) with the pinned hash matching

#### Scenario: bail-path check with unauthenticated mock host
- **WHEN** the mock gh reports the host as not authenticated
- **THEN** the fetch SHALL exit non-zero with the instructive error naming the host and remedy

#### Scenario: netrc lifecycle is asserted
- **WHEN** the lifecycle check runs the fetch script directly with mock gh in a scratch `TMPDIR`
- **THEN** it SHALL assert the netrc content and 0600 permissions, that the netrc is removed after both successful and failed runs, and that the mock token never appears in captured output

#### Scenario: token-mode check with mock token file
- **WHEN** the token-mode check runs the fetch script with a mock token file, the mock gh, and a recording mock curl
- **THEN** it SHALL assert that gh was invoked for `api user` with the token from the file supplied through the environment, that the netrc carries that token as the `password` and the identified login as `login`, that the netrc is removed after the run, and that the token never appears in captured output

#### Scenario: token-mode bail paths
- **WHEN** the named environment variable is unset, the token file is missing or empty, the token begins with `ghs_` or `ghr_`, or the identification call fails
- **THEN** the fetch SHALL exit non-zero with the instructive error for that case, no tarball request SHALL be made, and the netrc SHALL nonetheless be removed

### Requirement: User access token file authentication
When `userAccessTokenPathEnvVar` is set, it SHALL be the name of an impure environment variable whose build-time value is the path to a file containing a user access token. The fetch derivation SHALL declare that variable in `impureEnvVars` so its value is taken from the environment of the process invoking the build. The token read from that file SHALL be used as the credential for the retrieval, and the netrc login SHALL be obtained from the token itself.

#### Scenario: impure environment variable reaches the builder
- **WHEN** the fetch derivation is built with the named variable set in the invoking environment
- **THEN** the builder SHALL observe the variable's value as the token file path
- **WHEN** the derivation is built without the named variable set
- **THEN** the fetch SHALL fail before any fetch with an instructive error naming the variable and the `userAccessTokenPathEnvVar` parameter that declared it

#### Scenario: token file provides the credential
- **WHEN** the named variable points at a readable file containing a user access token
- **THEN** the token SHALL be read as the netrc password and the login SHALL be resolved by identifying the token's user through gh

#### Scenario: missing or empty token file bails before fetching
- **WHEN** the named variable points at a missing or unreadable file, or the file's trimmed content is empty
- **THEN** the fetch SHALL fail before any fetch with an instructive error naming the path

#### Scenario: unsuitable token families are rejected with a targeted remedy
- **WHEN** the token begins with `ghs_` (a GitHub App installation token, not a user identity) or `ghr_` (a refresh token)
- **THEN** the fetch SHALL fail before any fetch with an instructive error explaining that a user access token is required
