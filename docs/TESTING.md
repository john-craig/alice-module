# Alice Module — Test Cases

---

## TEST 1 — Nix flake check

### What it does
Validates all Nix code without Docker. Checks that `flake.nix` and
`modules/workspaces.nix` are syntactically and semantically correct.

> **Note:** Nix is already installed on this Mac (`which nix` confirms it).

### Command
```bash
nix flake check --no-warn-dirty -L
echo "Exit code: $?"
```

### Expected output
```
warning: app '...' lacks attribute 'meta'    ← harmless, ignore
warning: The check omitted these systems...  ← harmless, ignore
Exit code: 0
```

> Exit code `0` = PASS. Exit code `1` = FAIL.
> Lines starting with `warning:` are safe to ignore.
> Only lines starting with `error:` indicate a real failure.

---

## Engine option checks

Checks for option-level behavior that is not cleanup-related — entry
coercions, the agent namespace fan-out, and the print serialisation — run as
part of TEST 1 as well.

| Check | Scenario | Passes when |
|---|---|---|
| `bare-path-entries` | declare `workspace.file` and `workspace.bob.skills` entries as bare paths (through `utils.repo` on the `checks/fixtures/skill-repo` fixture) alongside explicit `{ source = …; }` forms | the bare-path deployments are byte-identical to the explicit ones, nested files included |
| `agent-print-sections` | run the print derivation on a workspace mixing `workspace.agent.*` assets with a `workspace.bob.*` rule | the output carries an `agent` section (rules, skills, `mcpServers` rendered per target harness, e.g. `agent.mcpServers.bob.<server>`) and a `harnesses = [ "bob" ]` section |

---

## Cleanup reconciliation checks

The cleanup behavior (deployed-state lock + orphan removal on
`alice switch`) is exercised by a family of checks that run as part of
TEST 1. Each check provisions temporary directories by switching one target
between two test configurations — `cleanup-full` (files, rules, skills, MCP
config, a package link) and `cleanup-reduced` (a subset) — and asserts the
resulting tree and `.alice/workspace.lock`.

**Intent.** The safety model under test:

- assets the new configuration no longer declares are removed, together
  with their lines in alice's ignore file (`.alice/.gitignore`);
- files the user modified since provisioning, files that pre-existed
  before alice first wrote them (*adopted*, flagged `A` in the lock), and
  anything alice never recorded are never removed without `--force`;
- preserved orphans stay recorded in the lock so a later `--force` run
  (or `alice clean`) can still reconcile them — the lock describes the
  deployed tree, not just the desired one;
- the lock is deterministic and self-ignored.

Run one check in isolation (rebuild log on stdout):

```bash
nix build -L --no-link .#checks.x86_64-linux.cleanup-preserves-modified
```

| Check | Scenario | Passes when |
|---|---|---|
| `cleanup-removes-orphans` | switch `cleanup-full` → `cleanup-reduced` (the full config also declares `workspace.agent.rules`/`skills` with `workspace.harnesses = [ "bob" ]`) | dropped assets are gone, kept assets remain, agent-namespace assets are removed and de-ignored with the rest, lock names `cleanup-reduced` |
| `cleanup-preserves-modified` | modify a file, then switch to the reduced config | the modified orphan survives with a `preserved modified orphan` warning; a second switch with `--force` removes it |
| `cleanup-baseline-adoption` | pre-create a file alice will overwrite, then switch to an empty config | the file is flagged `A` in the baseline lock, preserved as an orphan, and removed by `--force` |
| `cleanup-dry-run` | switch with `--dry-run` | `would remove …` is printed; tree, lock, and ignore file are byte-identical afterwards |
| `cleanup-opt-outs` | `--no-clean`, `cleanup.enable = false`, `cleanup.record = false` | the first two keep orphans while updating the lock; the last writes no lock at all |
| `cleanup-unmanaged-and-gitignore` | add unmanaged files and a user `.gitignore` line, then switch | unmanaged content survives; the root `.gitignore` is byte-identical, removed assets drop their `.alice/.gitignore` lines |
| `cleanup-symlinks` | add a user link in `.local/bin/`, then switch | the orphaned package link is removed, the user link stays |
| `cleanup-lock-self-ignore` | provision once | `.alice/workspace.lock` exists, is versioned, and both it and `.alice/.gitignore` are listed in the ignore file |
| `cleanup-lock-determinism` | provision the same config twice and via both APIs (`mkWorkspaceConfig .provision` and `mkWorkspace`) | the three target trees, lock included, are byte-identical (`diff -r`) |
| `ignore-file-provisions` | provision into a real git repository | no root `.gitignore` is created, `core.excludesFile` points at `.alice/.gitignore`, and every line is honored by `git check-ignore` from the root and a subdirectory |
| `ignore-file-migration` | recreate a legacy deployment (alice lines in the root `.gitignore`), then switch | exactly the recorded lines leave the root file, user lines survive, the dedicated file and configuration take over, a second run is a no-op |
| `ignore-file-non-repo` | provision outside any git repository | the ignore file is maintained, an informational note replaces repository configuration |
| `ignore-file-symlinks` | provision with a package, then switch to a config without it | the `.local/bin/` link is ignored while deployed and its line disappears with the link |
| `ignore-file-determinism` | provision twice; `--dry-run` on fresh and legacy targets | ignore files are byte-identical; dry-run reports the rewrite and configuration without performing either |
| `alice-clean-cli` | `alice clean --dry-run --force` against a mocked `nix` | the provisioning script is invoked with `--clean-only --dry-run --force <target>` |

---

## GC-root checks

Every run that modifies a target registers an indirect GC root at
`<target>/.alice/gcroot` pointing at the provisioning script's own store
output, so a garbage collection run cannot delete the deployed workspace's
store dependencies (package links, `source` content, MCP command
executables — the script's closure covers them all).

The success path is exercised hermetically: `flake.nix` defines a mock
`nix-store` (`mockNixStore`, a `writeShellScriptBin`) that implements the
`--add-root <path> -r <out>` shape by creating or re-pointing the symlink
and records its argv to `$NIX_STORE_MOCK_LOG`.  The engine discovers it
through the ambient `PATH` that the provisioning scripts'
`writeShellApplication` wrappers preserve.  Inside the build sandbox no real
`nix-store` is reachable — neither on `PATH` nor through the fallback
locations the engine probes — which is what the skip check relies on.

| Check | Scenario | Passes when |
|---|---|---|
| `gcroot-registers` | provision with the mock on `PATH` | the run reports `registered .alice/gcroot`, the symlink points at the invoked script's own output, the mock saw the exact `--add-root`/`-r` arguments, the lock has no `gcroot` entry, and `.alice/.gitignore` carries the line |
| `gcroot-graceful-skip` | provision with no `nix-store` reachable | the run succeeds, prints the informational note, creates no root, and omits the ignore line |
| `gcroot-dry-run` | `--dry-run` with the mock on `PATH` | `would register .alice/gcroot` is printed, the mock is never invoked, and no `.alice/` appears |
| `gcroot-repoint` | switch `cleanup-full` → `cleanup-reduced` with the mock | the symlink target changes to the new script output, the mock sees one call per run, repeated runs keep it stable |

---

## Bob registration check

`checks.x86_64-linux.bob-registration` provisions a fixture workspace with
skills, rules, and stdio MCP servers — declared once through the
`workspace.bob.*` namespace and once through `workspace.agent.*` with
`workspace.harnesses = [ "bob" ];` — into a temporary target, then asks the
**real Bob CLI** (`packages.bob`, `@ibm/bob` 2.0.9) what it sees there.

### Pinned inspection surface (`@ibm/bob` 2.0.9)

Empirically pinned against the packaged CLI — offline, no `BOB_API_KEY`,
fresh `HOME` (Bob needs a writable home because it creates
`~/.bob/settings`):

| Command | Reports | Notes |
|---|---|---|
| `bob --version` | `2.0.9 / commit: …` | smoke: the ESM entry loads under node 22 |
| `bob mcp -w <dir> list` | every server in `<dir>/.bob/mcp.json`, one per line: `<name>: <command> <args…> \| enabled \| stdio \| workspace` | `-w` must precede the subcommand; an empty or unparsable config degrades to `No MCP servers configured` (exit 0) |
| `bob mcp -w <dir> add <name> <cmd> [-- <args…>]` | writes `<dir>/.bob/mcp.json` in exactly the `{"mcpServers": …}` shape alice renders | round-trip proof of the file format |

`bob run`, `bob chat`, and `bob acp` all require `BOB_API_KEY` before any
session state is built (`Error: Bob API key is required.`), so they cannot
serve as check commands, and no 2.0.9 command lists skills or rules. Their
registration contract comes from Bob's own loader code (`dist/bob.js`):

- **Skills** — `WorkspaceSkillsManager` watches `.bob/skills` (plus
  `.bob/plugins/*/skills`, `.agents/skills`, `.claude/skills`, and the
  global `~/.bob` / `~/.agents` / `~/.claude` trees). A skill is a
  directory containing `SKILL.md`; its name is the directory name.
- **Rules** — `RuleLoader` reads `AGENTS.md` at the workspace root and
  every file under `.bob/rules/` recursively (depth ≤ 5, name-sorted,
  skipping `.DS_Store` / `Thumbs.db` / `.gitkeep` / `.gitignore` /
  `.bobignore`) as common rules, plus `.bob/rules-<mode>/` trees as
  mode-specific rules.
- **MCP servers** — `.bob/mcp.json` holds a `mcpServers` map; Bob's own
  `mcp add` writes the same structure alice's renderer emits.

| Check | Scenario | Passes when |
|---|---|---|
| `bob-registration` | provision the fixture into a temp target, run `bob mcp -w <target> list`, and replay the same servers through `bob mcp add` in a scratch dir | every provisioned MCP server is reported with its command, args, `enabled`, `stdio`, and `workspace` scope; Bob's own `mcp add` output is structurally identical to alice's `.bob/mcp.json`; both skills and both rules sit at the loader's canonical paths with the expected content |

---

## OpenCode registration check

`checks.x86_64-linux.opencode-registration` (x86_64-linux only — it drives
`packages.opencode`, a Bun-compiled x86_64-linux ELF) provisions a fixture
workspace with skills, rules, and MCP servers — stdio and remote — declared
once through the `workspace.opencode.*` namespace and once through
`workspace.agent.*` with `workspace.harnesses = [ "opencode" ];` — into a
temporary target, then asks the **real OpenCode CLI** (`packages.opencode`,
`opencode-ai` 1.19.5) what it sees there. OpenCode discovers the project
config by walking up from the cwd, so the check `cd`s into the target and
runs with a scratch `HOME` (it needs a writable home for its state locks
under `~/.local/state/opencode`).

### Pinned inspection surface (`opencode-ai` 1.19.5)

Empirically pinned against the packaged CLI — offline, no credentials, fresh
`HOME`:

| Command | Reports | Notes |
|---|---|---|
| `opencode --version` | `1.19.5` | smoke: the unmodified Bun ELF runs through the nix glibc loader |
| `opencode mcp list` | every server in the merged config, with status | offline, the stdio commands fail the handshake instantly and the remote host does not resolve — every server still lists with a `failed` status and the command exits 0, so the check asserts names only |
| `opencode debug skill` | JSON array of loaded skills: `name`, `description`, `location` (absolute), `content` | discovery requires SKILL.md YAML frontmatter; the skill name comes from the frontmatter, not the directory (identical names shadow) |
| `opencode debug config` | JSON of the resolved config: the `instructions` rule paths and the `mcp` server entries | exact command arrays and `environment` are asserted; **header values are redacted by the CLI itself** (`***`), so only header names are asserted |
| `opencode mcp add <name> --env K=V -- <cmd> <args…>` | writes `~/.config/opencode/opencode.jsonc` (user-level global config) as pretty JSON with `$schema` and a `mcp` map | round-trip proof of the server-entry structure — the written entry is structurally identical to alice's rendered one |

Notes on placement and the version pin:

- alice's generated config sits at `.opencode/opencode.json`; OpenCode
  deep-merges it with the user-owned root `opencode.json` and
  `~/.config/opencode/opencode.jsonc`. `AGENTS.md` and a root
  `opencode.json` stay user-owned — the harness options never create or
  modify them.
- 1.19.5 is the v1 npm line. OpenCode v2 is not published to npm and depends
  on a background service, which would break hermetic offline checks; the
  config contract alice renders (`mcp` key, `instructions` array,
  `.opencode/opencode.json` placement) is shared via the live schema.

| Check | Scenario | Passes when |
|---|---|---|
| `opencode-registration` | provision the fixture into a temp target, `cd` into it, run `opencode mcp list`, `opencode debug skill`, `opencode debug config`, and replay a fixture server through `opencode mcp add` in the scratch HOME | every provisioned MCP server is listed by name (offline `failed` statuses, exit 0); both skills appear in `debug skill` with locations under `.opencode/skills/`; `debug config` resolves both rule paths in `instructions` (sorted) and the stdio servers with exact command arrays and environment plus the remote url (header values redacted, names only); OpenCode's own `mcp add` entry is structurally identical to alice's rendered one; the generated config sits at `.opencode/opencode.json` with no root `opencode.json` |

---

## Claude Code registration check

`checks.x86_64-linux.claude-registration` (x86_64-linux only — it drives
`packages.claude`, a Bun-compiled x86_64-linux ELF) provisions a fixture
workspace with skills, rules, and MCP servers — stdio and remote — declared
once through the `workspace.claude.*` namespace and once through
`workspace.agent.*` with `workspace.harnesses = [ "claude" ];` — into a
temporary target, then asks the **real Claude Code CLI** (`packages.claude`,
`@anthropic-ai/claude-code` 2.1.318) what it sees there. Claude Code
discovers the project-scope `.mcp.json` by walking up from the cwd, so the
check `cd`s into the target and runs with a scratch `HOME` (it writes
`~/.claude.json` and `~/.claude/backups/`), with
`ANTHROPIC_API_KEY` / `ANTHROPIC_AUTH_TOKEN` / `CLAUDE_CODE_OAUTH_TOKEN`
unset and `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` plus
`DISABLE_TELEMETRY=1` pinning away nonessential traffic.

### Pinned inspection surface (`@anthropic-ai/claude-code` 2.1.318)

Empirically pinned against the packaged CLI — offline, no credentials, fresh
`HOME`:

| Command | Reports | Notes |
|---|---|---|
| `claude --version` | `2.1.318 (Claude Code)` | smoke: the unmodified Bun ELF runs through the nix glibc loader |
| `claude mcp list` | every server in the project `.mcp.json`, one per line: `<name>: <command> <args…> - ⏸ Pending approval …` for stdio, `<name>: <url> (HTTP) - …` for remote | project servers in an untrusted folder are listed **pending approval without any connection attempt** — deterministic offline, exit 0 (despite the `Checking MCP server health…` preamble); the check asserts names and command lines only, never the `⏸` glyph or status prose, which vary by approval state |
| `claude mcp get <name>` | scope, status, type, then `Command:` / `Args:` / env lines for stdio servers, url and headers for HTTP ones | works for pending-approval project servers; the check asserts the exact command, args, and env values, and url plus header names for the remote (header *values* are redacted by the `mcp add` console output as `[REDACTED]`; `mcp get` prints them, but name-only assertions keep the check robust) |
| `claude mcp add --scope project <name> -e K=V -- <cmd> <args…>` and `claude mcp add --scope project --transport http <name> <url> --header "K: V"` | writes `./.mcp.json` in exactly the `{"mcpServers": …}` shape alice renders | round-trip proof of the file format; Claude Code's stdio writer adds an explicit `"type": "stdio"` marker that alice's typeless form omits (the documented default — an entry with no type is a stdio server), so the structural comparison drops the marker; http entries match exactly |

Notes on skills/rules assertions and the license:

- Claude Code 2.x offers no non-authenticating skills or rules listing
  (starting a session requires auth), so skills and rules are asserted
  **filesystem-only** at `.claude/skills/` and `.claude/rules/` — bob's
  precedent. The loader contract is Anthropic-documented: a skill is a
  directory containing `SKILL.md`, named by the frontmatter or — when the
  frontmatter is absent — the directory name (the fixture exercises both);
  rules are the files under `.claude/rules/`.
- `packages.claude` is **unfree** ("© Anthropic PBC. All rights
  reserved."), but the flake's nixpkgs imports already set `allowUnfree`
  (the bob package set the precedent), so `nix flake check` is unaffected.

| Check | Scenario | Passes when |
|---|---|---|---|
| `claude-registration` | provision the fixture into a temp target, `cd` into it, run `claude --version`, `claude mcp list`, `claude mcp get` for all three servers, and replay the fixture servers through `claude mcp add --scope project` in a scratch dir | the pinned version prints; every provisioned MCP server is listed with its command line or url (pending-approval semantics, exit 0); `mcp get` reports the exact command/args/env and the remote url with header names; Claude Code's own `mcp add` output is structurally identical to alice's `.mcp.json` (stdio `"type": "stdio"` marker dropped, http exact); both skills — nested references included — and both rules sit at the loader's canonical paths with the expected content |

---

## GitHub Enterprise fetcher checks

`checks.<system>.github-enterprise-fetcher`, `checks.<system>.github-enterprise-fetcher-netrc-lifecycle`,
and `checks.<system>.github-enterprise-fetcher-user-token`
(all systems — platform-neutral) exercise `lib.fetchFromGithubEnterprise`
without any network or credentials.  The impurity — reading the invoking
user's gh credentials, a real token file, or hitting the real enterprise
host — stays **manual** (recipes below): flake checks must build offline
in the sandbox, so the checks drive the exact same production code with
mocks:

- **Mock gh** (`mkMockGh host`, a `writeShellScriptBin "gh"` — the
  `cleanupMockNix`/`mockNixStore` precedent): answers exactly the
  invocations the fetch script makes, keying `auth status --json hosts`
  to a host baked in at write time (the mock cannot discover the host
  from the invocation).  `GH_MOCK_UNAUTH` switches it to reporting an
  unrelated authenticated host (the bail path); `GH_MOCK_LOG` records
  argv for assertion.  On `api user`, `GH_MOCK_EXPECT_TOKEN` asserts
  the caller supplied that token through `GH_ENTERPRISE_TOKEN` —
  proving the script exported the token it read from the file (the
  token itself is never logged) — and `GH_MOCK_API_USER_FAIL` makes
  the identification fail (the invalid/expired-token bail).
- **`file://` fixture tree** shaped like the GHES tarball API path
  (`api/v3/repos/my-owner/my-repo/tarball/<rev>`): a deterministic
  tarball (`tar --sort=name --mtime='@0' --owner=0 --group=0` piped
  through `gzip -n`, single `<owner>-<repo>-<rev>/` root with sentinel
  `README.md` and `skills/demo/SKILL.md`) served from the store.  The
  fetcher accepts a `file://` domain precisely so this stand-in works.
- **Mock curl** (lifecycle check only): parses the exact
  `curl -sSfL --netrc-file <f> -o <out> <url>` invocation, records argv,
  url, netrc permissions (`stat -c %a`), and netrc content to a log,
  then serves the fixture tarball — or exits 1 (`CURL_MOCK_FAIL`) to
  simulate a failed fetch.

| Check | Scenario | Passes when |
|---|---|---|
| `github-enterprise-fetcher` | build the fetcher's fixed-output derivation with `domain = "file://<fixture tree>"`, `gh = mkMockGh <fixture host>`, `ghConfigDir = "/var/empty"` (skips invoking-user resolution so the check never depends on the build user), and the pinned fixture hash | the FOD builds — the whole pipeline (auth check → netrc assembly → curl fetch → unpack → archive-root strip → hash pinning) runs offline with no credentials — and the sentinel files sit at the top level of the fetched output |
| `github-enterprise-fetcher-netrc-lifecycle` | run `passthru.fetchScript` directly (the same script the derivation runs) with the mock gh and mock curl in scratch `TMPDIR`s: happy path, failed fetch (`CURL_MOCK_FAIL=1`), and unauthenticated host (`GH_MOCK_UNAUTH=1`) | gh was asked exactly `auth status --json hosts`, `api user -q .login`, and `auth token --hostname <host>`; curl got the right url with `--netrc-file` pointing at a `0600` netrc whose `machine`/`login`/`password` lines match the gh answers; the fixture tarball unpacks with the archive root stripped; every run's `TMPDIR` is empty afterwards (exit-trap cleanup); the failed fetch and the bail exit non-zero, the bail message names the host and the `gh auth login --hostname` remedy, and no fetch happens after a bail; the fake token never appears in captured script output |
| `github-enterprise-fetcher-user-token` | run `passthru.fetchScript` directly in token-file mode: `GHE_TOKEN_PATH_ENV_VAR` names an exported variable (`GHE_TEST_TOKEN_FILE`) holding the path to a scratch token file, with the mock gh (asserting `GH_ENTERPRISE_TOKEN`) and mock curl; bail paths cover the named variable unset, the token file missing or empty, `ghs_`/`ghr_` token families (`GH_MOCK_API_USER_FAIL` covers identification failure) | happy path: gh is asked only `api user -q .login` — never `auth status` or `auth token` — under the token from the file; curl gets the right url with a `0600` netrc whose `login` is the identification answer and whose `password` is the token from the file; the fixture tarball unpacks; the `TMPDIR` is empty afterwards; the token never appears in captured script output; every bail exits non-zero with its instructive message and no tarball request |

The lifecycle and user-token checks' fixed-output derivations carry a
placeholder hash — they are never built; only their `fetchScript`
passthru is used.

### Manual real-host validation

The pinned behavior against a real enterprise host (verified against
`github.ibm.com` with `John-Craig/godel` @
`b391ab04ba65ee8486b35259dede3de2a35dfe87`; the locked nixpkgs gh 2.93.0
supports `auth status --json hosts` including keyring-sourced tokens):

```bash
# Prereq: gh authenticated for the host — gh auth login --hostname github.ibm.com
# and Nix's default sandbox = relaxed (a machine-wide sandbox = true refuses
# the fetcher's __noChroot fixed-output derivation).

# 1) Placeholder hash → the mismatch error prints the real one
nix build --impure --no-link --print-out-paths --expr \
  '(builtins.getFlake "git+file://$PWD").lib.fetchFromGithubEnterprise
   { domain = "https://github.ibm.com"; owner = "John-Craig"; repo = "godel";
     rev = "b391ab04ba65ee8486b35259dede3de2a35dfe87";
     hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="; }'
#    got: sha256-8rZhnyitM63VGOczcruKl8mqL9fN1Df9j0JSRlF1wWc=

# 2) Rebuild with that hash pinned — succeeds, no re-download if cached
#    …same call with hash = "sha256-8rZhnyitM63VGOczcruKl8mqL9fN1Df9j0JSRlF1wWc="
# 3) Inspect: repo content at the top level (archive root stripped)
ls "$out"   # AGENTS.md  Cargo.toml  flake.nix  … — no godel-<sha>/ wrapper
```

### Manual real-host validation — token-file mode

The `impureEnvVars` wiring (the named variable passing from the
invoking environment into the builder) cannot be exercised by a flake
check — the value comes from the environment of the process invoking
the build — so it is validated manually (verified against
`github.ibm.com`; the token file held the invoking user's `gho_` token
from `gh auth token --hostname`):

```bash
# Prereq: same sandbox = relaxed default; NO gh login needed on the
# machine — the token file is the whole credential.

# 1) A token file with a user access token (gho_/ghu_; ghs_/ghr_ bail)
umask 077
gh auth token --hostname github.ibm.com > ~/.local/tmp/ghe-token

# 2) Placeholder hash → the mismatch error prints the real one.
#    The variable must be present in the INVOKING environment:
GHE_TOKEN_FILE=~/.local/tmp/ghe-token nix build --impure \
  --no-link --print-out-paths --expr \
  '(builtins.getFlake "git+file://$PWD").lib.fetchFromGithubEnterprise
   { domain = "https://github.ibm.com"; owner = "John-Craig"; repo = "godel";
     rev = "b391ab04ba65ee8486b35259dede3de2a35dfe87";
     hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
     userAccessTokenPathEnvVar = "GHE_TOKEN_FILE"; }'
#    got: sha256-8rZhnyitM63VGOczcruKl8mqL9fN1Df9j0JSRlF1wWc=

# 3) Rebuild with that hash pinned — succeeds, and the pinned output
#    substitutes WITHOUT the variable (only the first build needs the
#    credential):
#    …same call with the real hash, then:
nix build --impure --no-link --print-out-paths --expr \
  '… hash = "sha256-8rZhnyitM63VGOczcruKl8mqL9fN1Df9j0JSRlF1wWc="; …'
#    (no GHE_TOKEN_FILE in the environment — instant store hit)

# 4) Negative: without the variable the derivation cannot fetch —
#    nix build --rebuild without GHE_TOKEN_FILE bails with the
#    instructive "environment variable 'GHE_TOKEN_FILE' … is not set"
#    error before any network access.

rm ~/.local/tmp/ghe-token
```

---

## Docker tests

Tests covering Docker image build and runtime (Tests 2–9) have moved to
[`alice-image/TESTING.md`](https://github.ibm.com/alice-workspaces/alice-image/blob/main/TESTING.md).

---

## Test summary

| # | Test | Docker | SSH | What it validates |
|---|---|---|---|---|
| 1 | Nix flake check | ❌ | ❌ | Nix code is valid |
