# alice-module

**Alice Nix Module** — a Nix flake that provides a declarative harness for
setting up agent workspaces (Bob, Claude Code, OpenCode, and other coding-agent harnesses).
It ships two complementary usage modes:

| Mode | How | When to use |
|---|---|---|
| **`alice switch`** | Runtime CLI — runs against `.alice/workspace.nix` in the current directory by default, or any file you point it at | One-off provisioning; no flake boilerplate needed |
| **`lib.mkWorkspace`** | Build-time library — declare workspaces as flake outputs | Reproducible, version-pinned workspace derivations in your own flake |

---

## Installation

The [`install.sh`](install.sh) script bootstraps Nix and installs the `alice`
CLI into your Nix profile:

```bash
git clone https://github.com/john-craig/alice-module.git
bash alice-module/install.sh
```

The script is idempotent — re-running it after a successful install is safe
(completed steps are detected and skipped). Each step that modifies your
system (WSL setup, Nix install, experimental-features config, alice
install) asks for confirmation before it runs; pass `-y`/`--yes` to
auto-accept these prompts. To remove alice and Nix again, run
`bash alice-module/install.sh --uninstall`.

Platform notes:

- **Linux** — installs single-user Nix by default (multi-user if a daemon
  install is already present).
- **WSL** — running the script inside any WSL distro installs plain
  single-user Nix, exactly like native Linux. A preinstalled Nix (e.g. in
  NixOS-WSL) is detected and skipped.
- **macOS** — installs multi-user Nix via <https://nixos.org/download/>.
- **Windows** — run the script from **Git Bash**. It sets up WSL 2 with the
  Ubuntu distribution as a prerequisite (an elevated
  `wsl --install -d Ubuntu` — a UAC prompt appears), then installs Nix
  (single-user) and alice *inside* the Ubuntu WSL distribution:

  ```bash
  # from Git Bash on Windows
  bash alice-module/install.sh
  ```

  A system restart may be required after the WSL setup; simply re-run the
  script afterwards to continue (nothing is persisted between runs — the
  script detects what is already done). On first launch of the Ubuntu
  terminal, create your Linux user when prompted.

  Two things to note about the Windows flow:

  - alice is installed over HTTPS from the public alice-module mirror on
    github.com, so no SSH keys or credentials need to be set up inside the
    Ubuntu WSL distribution (re-running the script after an older install
    replaces the stale profile entry).
  - `--uninstall` can also be run from Git Bash: it removes alice and Nix
    inside the Ubuntu distribution. It asks whether to also uninstall the
    Ubuntu distribution itself — this **defaults to no**, since
    unregistering deletes the entire distribution and everything in it.
    Pass `--uninstall-wsl` (together with `--uninstall`) to answer yes
    without prompting.

---

## Quick start — `alice switch`

The fastest path.  No downstream flake required.

**Step 1** — create a `.alice/workspace.nix` starter file in your project:

```bash
alice init
```

To start from a workspace published by another flake instead of the starter
template, see [Recreating a workspace from a flake](#recreating-a-workspace-from-a-flake).

Or, if running directly from this flake without installing:

```bash
nix run git+https://github.com/john-craig/alice-module.git#alice -- init
```

**Step 2** — edit `.alice/workspace.nix` to declare your workspace, then
provision the current directory:

```bash
alice switch
```

`alice switch` with no arguments defaults to `--file .alice/workspace.nix`
and `--target .`.  The workspace name is auto-detected from the first key in
`workspaces`; pass `--name` to be explicit when a file defines multiple
workspaces.

```bash
# Explicit form — all flags optional if the defaults suit you
alice switch \
  --file   ~/projects/my-ws/workspace.nix \
  --target ~/projects/my-ws \
  --name   my-workspace
```

### `alice init` options

| Flag | Short | Description |
|---|---|---|
| `--flake <ref>` | | Recreate a workspace published by a flake instead of writing the starter template (see below). |
| `--name <name>` | `-n` | Workspace to recreate (only valid with `--flake`). Optional when the flake exposes exactly one workspace. |
| `--target <dir>` | `-t` | Directory to initialise. Defaults to `.`. |
| `--force` | `-f` | Overwrite an existing `.alice/workspace.nix`. |
| `--help` | `-h` | Show usage. |

#### Recreating a workspace from a flake

A flake that publishes workspaces can be used as the starting point for a
project instead of the starter template:

```bash
alice init --flake git+ssh://git@github.ibm.com/alice-workspaces/my-flake.git --name my-ws
```

The generated `.alice/workspace.nix` is a **live re-export**: it pulls the
named workspace from the flake's `workspaceConfigurations` output via
`builtins.getFlake`, so every `alice switch` re-evaluates the upstream
workspace and the local project stays in sync with the flake. (Fetching
remote references needs network access at switch time — `git+ssh`
references additionally need SSH keys.) A local flake directory works too
and is embedded as an absolute `path:` reference:

```bash
alice init --flake ~/src/my-flake --name my-ws
```

The flake must expose the workspace under a `workspaceConfigurations`
output, built with `mkWorkspaceConfig`. Two layouts are supported — keyed
by name directly:

```nix
# in the publishing flake's outputs
workspaceConfigurations.my-ws =
  alice-module.lib.mkWorkspaceConfigIn pkgs self "my-ws" ./workspaces/my-ws/default.nix {};
```

or keyed by system first, mirroring the `packages`/`apps` convention:

```nix
workspaceConfigurations = forEachSystem (system:
  { my-ws = /* mkWorkspaceConfig … */; });
```

For a system-keyed flake, the generated file selects the workspace through
`builtins.currentSystem`, so it is resolved for the machine you run
`alice switch` on.

When `--name` is omitted and the flake exposes exactly one workspace, that
workspace is selected automatically; with several workspaces the command
lists them and asks for `--name`. To customize a recreated workspace
locally, use the commented `wsCfg.override` example in the generated file —
it overrides the re-exported configuration without losing the upstream
link.

### `alice switch` options

| Flag | Short | Description |
|---|---|---|
| `--file <file>` | `-f` | Path to the `workspace.nix` module file. Defaults to `.alice/workspace.nix`. |
| `--target <dir>` | `-t` | Target directory to provision. Defaults to `.`. |
| `--name <name>` | `-n` | Workspace name key. Defaults to the first key in `workspaces`. |
| `--system <sys>` | `-s` | Nix system string. Defaults to `builtins.currentSystem`. |
| `--native` | | Force `workspace.native = true`, overriding the module declaration. |
| `--no-native` | | Force `workspace.native = false`, overriding the module declaration. |
| `--harness <name>` | | Override `workspace.harnesses` — the target harnesses receiving `workspace.agent.*` assets — for this invocation only. Repeatable; repeated names collapse. Currently supported: `bob`, `claude`, `opencode`. |
| `--host-binaries <file>` | | Path to the host binaries manifest. Defaults to `.alice/host-binaries` in the target directory. |
| `--dry-run` | | Show planned writes, links, and removals; change nothing. |
| `--force` | | Replace non-alice artifacts that occupy desired asset paths. |
| `--no-clean` | | Keep orphans for this run; still provision included assets. |
| `--clean` | | Enable cleanup even when the workspace sets `workspace.cleanup.enable = false`. |
| `--help` | `-h` | Show usage. |

### Cleaning up removed assets

Provisioning is not just additive.  In native mode every file alice deploys is
a **symlink into the Nix store** — content lives in the store, and the target
directory holds links to it.  That makes alice's deployed state
self-describing: a symlink whose target text points under the store root
(`readlink` starts with `/nix/store/`) is one of alice's assets, no matter
which configuration put it there.  Cleanup is therefore **scan-based** — no
lock file, no recorded state:

**Switching configurations.**  When a switch runs, alice scans the target for
alice-owned symlinks and removes the ones the new configuration no longer
declares: files, package links in `.local/bin/`, and directories that become
empty as a result.  Everything else — user files, user symlinks, unmanaged
directories — is never touched, because cleanup only ever removes
store-resolving symlinks.

**Exclusions.**  A few places are never treated as alice's own even when they
resolve into the store: the `.git/` and `.alice/` subtrees, and top-level
`result` / `result-*` Nix build-output links (so a user's `nix build` output
survives every run).

**Safety at desired paths.**  Alice's own symlinks at desired paths are
replaced unconditionally.  Any other artifact occupying a desired path — a
user file, a user symlink, a directory — is foreign: it is preserved with a
warning and the asset is skipped.  Pass `--force` to take the path over:

```bash
alice switch --force
```

`--force` only affects provisioning at desired paths; cleanup never removes
foreign artifacts under any flag.

**Preview.**  `--dry-run` prints the planned writes, links, and removals
(including empty-directory pruning, simulated exactly as the real run would
perform it) and changes nothing.

**Opting out.**  Cleanup can be disabled per run or per workspace:

- `alice switch --no-clean` — keep orphans for this run, but still provision
  included assets.
- `workspace.cleanup.enable = false` — same behavior declared in the module;
  `alice switch --clean` re-enables cleanup for one run.
- `workspace.cleanup.record` — deprecated no-op.  Alice records nothing
  anymore; setting it to `false` prints a deprecation warning at provision
  time.  Use `workspace.cleanup.enable` to control cleanup.

**Non-native exemption.**  With `workspace.native = false`, assets are copied
regular files — indistinguishable from user files — so scan-based cleanup
cannot recognize them and orphans are left in place with an explanatory note.
Remove them manually.

**Committing.**  Git does not follow symlinks when committing, and alice no
longer maintains any ignore file or repository configuration — what to commit
is entirely your decision.  A typical choice is to ignore alice's deployed
paths (or not) in your own `.gitignore`; teammates recover the full tree with
a single `alice switch` either way.

**`alice add`.**  To extend an existing workspace with a published `workspaceModule` from a flake, without hand-editing `workspace.nix`:

```bash
# Add a single module (the flake exposes exactly one workspaceModule):
alice add path:/path/to/upstream-flake

# Select by name when the flake publishes several:
alice add path:/path/to/upstream-flake#my-module
alice add github:example/upstream-flake#my-module

# Only update the manifest; do not provision yet (useful for batch adds):
alice add --no-switch path:/path/to/upstream-flake#my-module
```

`alice add` validates the flake and the requested module via `nix eval --impure`
before touching any state. On success it inserts the module — a
`# canon:`-marked block with the `imports` entry and the matching
`workspace.<module>.enable = true;` — directly into the `workspaces."<name>"`
block of your `workspace.nix`, then provisions the target — the
same build + deploy flow as `alice switch`, so `--harness`/`--native` overrides
and `--dry-run`/`--force` continue to apply. Pass `--no-switch` to skip the
provisioning step and only update `workspace.nix`. The edit is idempotent
(re-adding the same module is a no-op) and is intended to be committed: a
fresh clone recovers the same workspace with a single `alice switch`, and
remote flake refs (including `git+ssh://`) require network and credentials at
both `add` and `switch` time, just like `init --flake` re-exports.

**`alice clean`.**  To reconcile a target without re-provisioning it, use:

```bash
alice clean                 # remove alice-owned orphans
alice clean --dry-run       # preview the removals
alice clean --force         # accepted for compatibility; cleanup only
                            # removes alice-owned symlinks regardless
```

`alice clean` evaluates the workspace configuration and runs only the
scan-based cleanup step.  It accepts the same
`--file`/`--target`/`--name`/`--system` selection flags as `alice switch`.

### Garbage collection safety

Workspace deployments lean on the Nix store: package links under
`.local/bin`, `source`-based file content, and MCP server commands baked into
generated harness configs all point at store paths.  A garbage collection run
(`nix store gc`, `nix-collect-garbage`) would otherwise delete anything not
otherwise referenced, silently breaking the deployed workspace.

**The global profile.**  Every run that modifies the target — provisioning and
`alice clean` alike — registers an indirect GC root in one global,
alice-owned profile directory *outside any provisioned target*:

```bash
nix-store --add-root ~/.local/state/alice/gcroots/<key>/gcroot -r <script-output>
```

(The profile lives under `${XDG_STATE_HOME:-$HOME/.local/state}/alice/gcroots`;
each entry directory also holds a `target` sidecar naming the provisioned
directory.)  The key is a hash of the resolved target path plus the workspace
name, with a readable sanitized-name suffix, so one target/workspace pair maps
to exactly one entry.

The root points at the provisioning script's own store output rather than at
a list of individual dependencies.  That output's closure transitively
contains everything the run deploys: the packages behind `.local/bin` links,
the store files symlinked into the target, and — because interpolated store
paths keep their string context — the executables named by MCP server
`command` strings in generated configs.  One root therefore protects the
whole deployment.

**Lifecycle.**  Each registering run also performs profile maintenance,
keeping the profile from growing without bound:

- *Re-pointing.*  Each run re-registers the entry against the script output it
  is about to deploy, so switching configurations moves the root to the new
  closure; dependencies dropped by the switch become collectible again.
- *Superseding.*  A target is owned by exactly one workspace at a time:
  switching a target to a different workspace prunes the previous
  workspace's entry.
- *Deletion.*  Entries whose recorded target directory no longer exists
  (deleted or moved) are pruned by any later registering run, releasing the
  dependencies for collection.
- *Moving.*  After relocating a target (e.g. with `mv`), the old entry is
  pruned on the next registering run and the new location is unprotected
  until the next run heals it by registering.  Run `alice switch` once from
  the new location.

**Best effort.**  Registration never fails a run.  Without a `nix-store` on
`PATH` — or in the standard NixOS and multi-user profile fallback locations —
the run prints a note and continues; a failed registration prints a warning
naming the error.  `--dry-run` reports
`would register GC root profile entry` and touches nothing.

**The `builtins.toString` caveat.**  The MCP-command mechanism relies on
Nix's string context: `"${pkgs.hello}/bin/hello"` keeps the `hello`
reference in the generated config's derivation, so it lands in the rooted
closure.  Passing such a string through `builtins.toString` drops the
context — the rendered config still contains the path, but the derivation no
longer depends on `hello`, and neither the build nor the root keeps it
alive.  Avoid `builtins.toString` on store-path strings.

---

## Quick start — library (downstream flake)

For reproducible, version-pinned workspaces declared inside your own flake.

```nix
# flake.nix (downstream consumer)
{
  inputs = {
    nixpkgs.url       = "github:NixOS/nixpkgs/nixos-unstable";
    alice-module.url  = "git+ssh://git@github.ibm.com/alice-workspaces/alice-module.git";
    alice-module.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, alice-module }:
    let
      system = "x86_64-linux";
      pkgs   = import nixpkgs { inherit system; };

      # mkWs resolves utils.root relative to *this* flake's root
      mkWs   = alice-module.lib.mkWorkspaceIn pkgs self;
    in {
      packages.${system}.my-workspace =
        mkWs "my-workspace" ./workspaces/my-workspace/default.nix;
    };
}
```

Run the provisioned workspace:

```bash
nix run .#my-workspace -- /path/to/target-directory
```

The target directory must already exist.  The app creates or overwrites every
file declared in its configuration.

---

## Repository layout

```
flake.nix                        Flake definition; exposes lib, packages, checks, devShells, and apps
lib/
  fetchFromGithubEnterprise.nix  GitHub Enterprise source fetcher (gh-authenticated,
                                 netrc-based, hash-pinned fixed-output derivation)
modules/
  workspaces.nix                 Core mkWorkspace engine
  harnesses/                     Extracted harness modules (bob.nix, claude.nix,
                                 opencode.nix: harness table record, MCP renderer,
                                 config-document builder, alwaysAllow capability,
                                 option fragments)
packages/
  alice/                         The alice CLI (alice init, alice switch)
  bob/                           The @ibm/bob harness CLI (Bob Shell), used by flake checks
  claude/                        The Claude Code harness CLI (Anthropic 2.1.318, unfree),
                                 used by flake checks (x86_64-linux only)
  opencode/                      The OpenCode harness CLI (opencode-ai 1.19.5), used by
                                 flake checks (x86_64-linux only)
  hello/                         Sample package (hello-world shell script)
pkgs/
  clinotes.nix                   Hermetic clinotes build (MCP memory server + CLI)
checks/
  mcp_smoke.py                   Stdio JSON-RPC smoke probe used by flake checks
  fixtures/skill-repo/           Local "repo" fixture (skills/my-skill) used by flake checks
examples/
  sample-workspace/default.nix   Full example workspace (all fields demonstrated)
  sample-workspace/skills/       Example skill directory (SKILL.md layout)
  workspace.nix                  Extended workspace (shows override/extend pattern)
.alice/
  workspace.nix                  This repo's own workspace (registers clinotes for OpenCode)
                                 — provisioning keeps no state under .alice/ anymore: assets
                                 are store symlinks and GC roots live in the global profile
                                 (~/.local/state/alice/gcroots)
AGENTS.md                        Standing instructions for coding agents (dev shell, memory)
.envrc                           direnv entry point (`use flake`)
```

---

## Flake outputs

### `apps.<system>.alice`

The `alice` CLI.  Accepts a `workspace.nix` file and a target directory at
runtime and provisions the directory on the spot.

```bash
# Default: uses .alice/workspace.nix in the current directory
nix run .#alice -- switch

# Explicit paths
nix run .#alice -- switch --file ./workspace.nix --target .
```

See [Quick start — `alice switch`](#quick-start--alice-switch) for the full
option reference.

### `lib.mkWorkspace pkgs`

Returns a curried function `name → moduleFile → derivation`.

`pkgs` is a nixpkgs package set.  `utils.root` inside the resulting module
will resolve paths relative to **this** flake's root.  Use
`lib.mkWorkspaceIn` instead when you want `utils.root` to resolve relative
to a different repository.

```nix
mkWs = inputs.alice-module.lib.mkWorkspace pkgs;
packages.my-workspace = mkWs "my-workspace" ./workspaces/my-workspace/default.nix;
```

### `lib.mkWorkspaceIn pkgs flakeRoot`

Like `lib.mkWorkspace` but with an explicit flake root.  Downstream
consumers should pass their own `self` so that `utils.root` resolves relative
to their repository.

```nix
mkWs = inputs.alice-module.lib.mkWorkspaceIn pkgs self;
```

### `lib.fetchFromGithubEnterprise { … }`

A fetcher for **private GitHub Enterprise repositories** — a fetchzip
equivalent that returns the repository content unpacked at the top level
(GitHub's `<owner>-<repo>-<sha>` archive root stripped), pinned by an SRI
sha256 `hash`.  Authentication flows through the invoking user's
[`gh`](https://cli.github.com) CLI:

```nix
source = inputs.alice-module.lib.fetchFromGithubEnterprise {
  domain = "https://github.ibm.com";
  owner = "my-owner";
  repo = "my-repo";
  rev = "<commit sha>";
  hash = "sha256-…";
};
```

| Argument | Required | Meaning |
|---|---|---|
| `domain` | yes | Enterprise host, e.g. `https://github.ibm.com` (scheme optional, trailing `/` tolerated) |
| `owner` | yes | Repository owner |
| `repo` | yes | Repository name |
| `rev` | yes | Commit SHA to fetch |
| `hash` | yes | SRI sha256 of the unpacked source |
| `pkgs` | no | nixpkgs set (defaults to this flake's pinned nixpkgs) |
| `gh` | no | gh package (defaults to `pkgs.gh`; used by hermetic checks) |
| `ghConfigDir` | no | Explicit gh config dir (escape hatch, see below) |
| `userAccessTokenPathEnvVar` | no | Name of an impure environment variable holding the path to a **user access token file** (token-file mode, see below; mutually exclusive with `ghConfigDir`) |

The fetch is a fixed-output derivation that:

1. checks the domain's host is an authenticated gh host
   (`gh auth status --json hosts`), bailing before any network fetch if
   it is not;
2. assembles a **temporary `.netrc`** in the build's `TMPDIR` (mode
   `0600`, login from `gh api user`, password from `gh auth token`);
3. downloads `${domain}/api/v3/repos/${owner}/${repo}/tarball/${rev}`
   with `curl -sSfL --netrc-file`;
4. unpacks it, strips the archive root, and installs the tree to `$out`;
5. removes the netrc on exit — success or failure — so the token never
   becomes a store path, build input, or log line.

**Impurity contract.**  The *first* build needs the invoking user's gh
authentication, so the builder runs outside the build sandbox
(`__noChroot`, permitted on fixed-output derivations) and resolves your
gh config from the real passwd entry.  This requires Nix's default
`sandbox = relaxed` — a machine-wide `sandbox = true` refuses the build.
Once the hash is pinned, any machine (or CI with a binary cache) builds
it without credentials or special settings.  On multi-user Nix where
builds run as `nixbld*`, the invoking user's home cannot be resolved —
pass `ghConfigDir = "/home/you/.config/gh"` explicitly.

**Token-file mode.**  Passing `userAccessTokenPathEnvVar =
"GHE_TOKEN_FILE"` switches the credential source: the named impure
environment variable must hold, at build time, the path to a file
containing a user access token, and the derivation declares it in
`impureEnvVars` so its value reaches the builder from the environment
of the process invoking the build (`GHE_TOKEN_FILE=/run/secrets/token
nix build …`).  The token becomes the netrc password, and the netrc
login is derived **from the token itself** — `GH_HOST=<host>
GH_ENTERPRISE_TOKEN=<token> gh api user` — so no gh login or config
directory is needed on the machine at all (the stored-config auth
check and config resolution are skipped; an invalid or expired token
fails that identification call, before any fetch).  Suitable tokens:
`gho_` (OAuth user token, what `gh auth login` itself mints) and
`ghu_` (GitHub App user access token) identify a user; `ghs_`
installation tokens and `ghr_` refresh tokens are rejected with a
targeted error.  `ghu_` tokens are short-lived (~8h, App-manifest
permissions — the tarball endpoint needs *Contents: read* and the App
installed on the org), which suits CI: only the **first** build needs
the credential; hash-pinned rebuilds substitute from any cache without
it.

**Pinning workflow.**  Pass a placeholder hash, build once, and read the
`got: sha256-…` value from the hash-mismatch error:

```bash
nix build --impure --no-link --print-out-paths --expr \
  '(builtins.getFlake "git+file:///path/to/your/flake").lib.fetchFromGithubEnterprise
   { domain = "https://github.ibm.com"; owner = "…"; repo = "…";
     rev = "…"; hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="; }'
# error: hash mismatch … got: sha256-XXXXXXXX…
```

An empty `hash` is rejected at evaluation time with this recipe as the
error message.

**Composing with the engine.**  The result is an ordinary source
derivation, so it plugs straight into the workspace options — for
example `utils.repo` for a path inside the fetched repository:

```nix
let
  godel = inputs.alice-module.lib.fetchFromGithubEnterprise {
    domain = "https://github.ibm.com";
    owner = "my-owner";
    repo = "my-repo";
    rev = "<commit sha>";
    hash = "sha256-…";
  };
in {
  workspace.harnesses = [ "bob" ];
  workspace.agent.skills."my-generic-skill" = utils.repo godel "skills/my-skill";
}
```

### `packages.<system>.workspace-sample-workspace`

A built-in example workspace that demonstrates every supported option —
`workspace.file`, the `workspace.bob.*` / `workspace.claude.*` /
`workspace.opencode.*` / `workspace.codex.*` / `workspace.piagent.*` /
`workspace.hermes.*` rule, skill, and MCP server options, and
`workspace.packages`.

```bash
nix run .#workspace-sample-workspace -- /path/to/target-dir
```

### `packages.<system>.workspace-extended-workspace`

A built-in example that shows how to override and extend
`workspace-sample-workspace` without forking it (see
[Overriding and extending a workspace](#overriding-and-extending-a-workspace)).

### `lib.mkCredentialedMcpServer pkgs { mcpServer, credentialHelper, … }`

Wraps a stdio MCP server declaration so its secrets are resolved from a
helper command (1Password's `op read` by default) at server start time,
instead of being baked as literal strings into the rendered harness config
files.

```nix
# inside a workspace module that receives aliceLib via _module.args
{ pkgs, aliceLib, ... }:
{
  workspace.agent.mcpServers."patent-mcp-server" = aliceLib.mkCredentialedMcpServer {
    mcpServer = {
      command     = "${patentMcpServerLaunch}";
      env         = { LOG_LEVEL = "info"; };
      alwaysAllow = [ "search" ];
    };
    credentialHelper = {
      helperCommand = "op read";
      credentials = [
        { name = "USPTO_API_KEY"; identifier = "op://Patents/USPTO/credential"; }
      ];
    };
  };
}
```

Downstream flakes that don't go through `aliceLib` can call the same function
curried over a `pkgs` set:

```nix
aliceLib.mkCredentialedMcpServer pkgs { mcpServer = { … }; credentialHelper = { … }; }
# via flake output: inputs.alice-module.lib.mkCredentialedMcpServer pkgs { … }
```

| Argument | Required | Meaning |
|---|---|---|
| `mcpServer` | yes | Stdio server entry (`command`, optional `args`, `env`, `alwaysAllow`). `url` is rejected. |
| `credentialHelper.helperCommand` | yes | Helper invocation — string (`"op read"`) or list (`[ "op" "read" ]`); the credential's `identifier` is appended as the final argument. |
| `credentialHelper.credentials` | yes | Non-empty list of `{ name, identifier }` — `name` is the env var exported into the server process, `identifier` is the helper's lookup key (e.g. `op://Vault/Item/field`). |
| `helperPackage` | no | Package providing the helper binary; defaults to `pkgs._1password-cli` and is added to the launcher's `runtimeInputs` so it resolves regardless of the harness's `PATH`. Override with a mock in checks. |
| `wrapperName` | no | Launcher binary name; defaults to `credentialed-mcp-server`. |

**Secret safety.** Credential *values* never appear in the Nix store, in any
rendered config file, or in the provisioned workspace tree. Only names and
identifiers (references) are materialised; values are captured from the
helper's stdout at launch, exported into the server process's environment, and
never logged. A failing helper aborts with a message naming the credential's
`name` and `identifier` only.

**Native mode required.** The launcher is a Nix store path, so
`workspace.native = true` is required (the default). Non-native workspaces
are rejected by the existing store-path check.

### `packages.<system>.hello`

A sample shell-script package included as a starting point for adding real
packages to the flake.

### `packages.<system>.clinotes`

Hermetic build of the [clinotes](https://github.com/karthyick/clinotes) MCP
server (project memory for coding agents) from `pkgs/clinotes.nix`, shared
with this repository's own workspace.  Provides the `clinotes` CLI and the
`clinotes-mcp` stdio server.

### `packages.<system>.bob`

The [`@ibm/bob`](https://www.npmjs.com/package/@ibm/bob) harness CLI (Bob
Shell) — the agent the `workspace.bob.*` / `workspace.agent.*` options
provision for.  Packaged from the npm tarball (prebuilt ESM JavaScript, no
build step, `nodejs_22` wrapper).  Used by the `bob-registration` flake check
to verify alice-deployed `.bob/` assets with the real Bob CLI; also runnable
directly (`nix run .#bob -- --version`).  Bob is IBM-licensed: the package is
marked unfree (the flake's nixpkgs imports set `allowUnfree = true`), and the
license agreement is presented at runtime (`bob --show-license`,
`--accept-license`).  Note Bob requires a writable `HOME` — it creates
`~/.bob/settings` on startup.

### `packages.<system>.claude`

The [Claude Code](https://github.com/anthropics/claude-code) harness CLI
(`@anthropic-ai/claude-code` 2.1.318) — the agent the `workspace.claude.*` /
`workspace.agent.*` options provision for.  Packaged from the
`claude-code-linux-x64` npm tarball (the main `claude-code` package is an
`install.cjs` stub; the platform package carries the real binary plus its
license): the Bun-compiled ELF is installed **unmodified** (`dontStrip`,
`dontPatchELF` — stdenv fixup corrupts the Bun payload) and invoked through
the nix glibc loader.  **Unfree** ("© Anthropic PBC. All rights reserved.";
the flake's nixpkgs imports set `allowUnfree = true`, the bob precedent).
Used by the `claude-registration` flake check to verify alice-deployed
`.claude/` assets with the real Claude Code CLI; also runnable directly
(`nix run .#claude -- --version`).  Claude Code needs a writable `HOME`
(it writes `~/.claude.json` and `~/.claude/backups/`).  Exposed on
`x86_64-linux` only — the platform tarball is an x86_64-linux ELF.

### `packages.<system>.opencode`

The [OpenCode](https://opencode.ai/) harness CLI (`opencode-ai` 1.19.5, the
v1 npm line) — the agent the `workspace.opencode.*` / `workspace.agent.*`
options provision for.  Packaged from the `opencode-linux-x64` npm tarball:
the Bun-compiled ELF is installed **unmodified** (`dontStrip`,
`dontPatchELF` — stdenv fixup corrupts the Bun payload) and invoked through
the nix glibc loader.  MIT-licensed.  Used by the `opencode-registration`
flake check to verify alice-deployed `.opencode/` assets with the real
OpenCode CLI; also runnable directly (`nix run .#opencode -- --version`).
OpenCode needs a writable `HOME` (state locks under
`~/.local/state/opencode`).  Exposed on `x86_64-linux` only — the platform
tarball is an x86_64-linux ELF.

### `devShells.<system>.default`

A minimal dev shell with this repository's own tooling: the `alice` CLI
(for `alice switch`) and the `clinotes` MCP server + CLI.  Enter it with
`nix develop` or direnv (`use flake`, see `.envrc`).

### Checks

`nix flake check` exercises the mkWorkspace engine's option behavior, the
`alice` CLI, and this repository's own workspace wiring.  Two checks cover
the clinotes integration:

- **`workspace-clinotes-wiring`** — evaluates `.alice/workspace.nix` the
  way the engine does and asserts the clinotes registration is local +
  enabled, points at the packaged `/nix/store/.../bin/clinotes-mcp`
  binary, and carries a connect timeout raised above opencode's 30s
  default; then provisions a scratch directory and validates the rendered
  `.opencode/opencode.json`.
- **`mcp-clinotes-smoke`** — spawns the packaged `clinotes-mcp`, completes
  the MCP initialize handshake, asserts the four memory tools are
  advertised, records a decision through `tools/call` into an isolated
  `CLINOTES_ROOT`, and asserts the `.clinotes` index and detail files
  materialize (probe: `checks/mcp_smoke.py`).

The cleanup behavior is covered by a family of checks that switch one temp
target between two configurations (`cleanup-full` → `cleanup-reduced`) and
assert the resulting tree:

- **`cleanup-removes-orphans`** — native assets deploy as store symlinks;
  assets dropped from the configuration are removed (directories that become
  empty are pruned), remaining assets survive, no state is left under
  `.alice/`, and the run reports the removals.
- **`concat-orphan-removed`** — a previously deployed concatenated
  `AGENTS.md` is removed as an orphan after the configuration drops it.
- **`cleanup-preserves-modified`** — a user artifact over a deployed path is
  never removed by cleanup (even with `--force`); a user artifact at a
  desired path is preserved with a warning until `--force` takes the path
  over.
- **`cleanup-foreign-artifacts`** — scan-based cleanup only claims
  store-resolving symlinks: user files, relative symlinks, top-level
  `result`/`result-*` build links, and `.git/`/`.alice/` content are never
  removed, regardless of `--force`.
- **`cleanup-dry-run`** — planned removals and directory prunes are printed
  (emptiness simulated exactly as the real run would perform it) and the
  tree stays byte-identical.
- **`cleanup-opt-outs`** — `--no-clean` and `workspace.cleanup.enable =
  false` each leave orphans in place; the deprecated
  `workspace.cleanup.record = false` warns and proceeds with default
  behavior.
- **`cleanup-nonnative-exempt`** — non-native deployments write copied
  regular files that the scan cannot recognize: orphans are left in place
  with an explanatory note.
- **`cleanup-unmanaged`** — user content inside harness directories survives
  cleanup, and alice never touches git state: no ignore files are created,
  the root `.gitignore` and repository configuration stay exactly as they
  were.
- **`cleanup-symlinks`** — orphaned package links are removed, unmanaged
  links in `.local/bin/` are preserved.
- **`cleanup-relics-removed`** — state relics from older alice versions
  (the workspace lock, the dedicated ignore file, the per-target GC root,
  and staging leftovers) are removed on the next run with a report, while
  user files under `.alice/` survive; `--dry-run` reports without removing.
- **`deployment-determinism`** — provisioning the same configuration
  twice, and through both `mkWorkspaceConfig .provision` and the legacy
  `mkWorkspace`, yields byte-identical target trees, symlink targets
  included.
- **`alice-clean-cli`** — `alice clean` resolves the workspace and invokes
  the provisioning script with `--clean-only` plus the forwarded
  `--dry-run`/`--force` flags (against a mocked `nix`).

The agent namespace and the Bob integration add their own checks:

- **`bare-path-entries`** — bare path values (under `workspace.file` and a
  harness skills namespace) deploy byte-identically to the explicit
  `source` forms, using a fixture "repo" reached through `utils.repo`.
- **`agent-print-sections`** — the print derivation serialises an `agent`
  section (rules, skills, and per-target-harness rendered `mcpServers`)
  alongside the `harnesses` list.
- **`cleanup-removes-orphans`** (extended) — agent-namespace assets deploy
  through the same lock/ignore/cleanup machinery and are removed and
  de-ignored with it when no longer declared.
- **`bob-registration`** — provisions skills, rules, and stdio MCP servers
  through both the `workspace.bob.*` and the `workspace.agent.*` syntaxes,
  then verifies the deployment with the real Bob CLI (`packages.bob`):
  `bob mcp list` reports every provisioned server with its command, args,
  enabled state, transport, and scope, and Bob's own `mcp add` writes a
  `.bob/mcp.json` structurally identical to alice's. The pinned inspection
  surface is documented in [`docs/TESTING.md`](docs/TESTING.md).
- **`opencode-registration`** — provisions skills, rules, and MCP servers
  (stdio and remote) through both the `workspace.opencode.*` and the
  `workspace.agent.*` syntaxes, then verifies the deployment with the real
  OpenCode CLI (`packages.opencode`): `mcp list` names every provisioned
  server, `debug skill` and `debug config` resolve the deployed skills,
  rule `instructions`, and server entries (including exact command arrays
  and environment), and OpenCode's own `mcp add` writes a server entry
  structurally identical to alice's rendered one. The pinned inspection
  surface is documented in [`docs/TESTING.md`](docs/TESTING.md).
- **`claude-registration`** — provisions skills, rules, and MCP servers
  (stdio and remote) through both the `workspace.claude.*` and the
  `workspace.agent.*` syntaxes, then verifies the deployment with the real
  Claude Code CLI (`packages.claude`): `mcp list` names every provisioned
  server with its command line, `mcp get` reports the exact command, args,
  env, and remote url with header names, and Claude Code's own
  `mcp add --scope project` writes `.mcp.json` entries structurally
  identical to alice's rendered ones (skills and rules are asserted at
  `.claude/skills/` and `.claude/rules/` — Claude Code offers no
  non-authenticating listing). The pinned inspection surface is documented
  in [`docs/TESTING.md`](docs/TESTING.md).

The GitHub Enterprise fetcher adds its own checks (both fully hermetic —
a mock `gh` answers the three CLI invocations the fetch script makes, and
the "enterprise host" is a `file://` fixture tree shaped like the GHES
tarball API path):

- **`github-enterprise-fetcher`** — end-to-end: builds the fetcher's
  fixed-output derivation with the mock gh and the `file://` fixture and
  a pinned hash, proving the whole pipeline — auth check → netrc
  assembly → curl fetch → unpack → archive-root strip → hash pinning —
  with no network and no credentials, then asserts the fixture's
  sentinel files sit at the top level of the fetched output.
- **`github-enterprise-fetcher-netrc-lifecycle`** — script-level: runs
  the fetcher's `passthru.fetchScript` directly against the mock gh and
  a recording mock `curl` in scratch `TMPDIR`s, asserting the exact gh
  invocation shapes, the netrc's `machine`/`login`/`password` lines and
  `0600` permissions during the run, cleanup after successful, failed,
  and bailing runs, the instructive bail message (host named, `gh auth
  login --hostname` remedy), that no fetch happens after a bail, and
  that the token never appears in captured script output. The design and
  the manual real-host validation recipe are documented in
  [`docs/TESTING.md`](docs/TESTING.md).

---

## Writing a workspace module

A workspace module is a Nix function with the signature
`{ pkgs, workspaces, utils }` that returns an attrset containing a single
`workspaces."<name>"` key.

```nix
# workspaces/my-workspace/default.nix
{ pkgs, workspaces, utils }:
{
  workspaces."my-workspace" = {

    # Arbitrary files written into the target directory
    workspace.file."README.md" = ''
      # My project
    '';

    # Bob rules written under .bob/rules/
    workspace.bob.rules."my-rules.md" = {
      source = utils.root "rules/my-rules.md";
    };

    # Bob skills written under .bob/skills/
    workspace.bob.skills."MySkill" = {
      source = utils.root "skills/MySkill";
    };

    # MCP server registered in .bob/mcp.json
    workspace.bob.mcpServers.open-websearch = {
      command     = "${pkgs.nodejs}/bin/npx";
      args        = [ "-y" "open-websearch@latest" ];
      env         = { MODE = "stdio"; };
      alwaysAllow = [ "search" "fetchWebContent" ];
    };

    # The same three options exist for other agent harnesses; each provisions
    # that harness's native files.  Example — Claude Code:
    workspace.claude.rules."my-rules.md" = "…";              # .claude/rules/
    workspace.claude.skills."MySkill".source = utils.root "skills/MySkill";  # .claude/skills/
    workspace.claude.mcpServers.open-websearch = {           # .mcp.json
      command = "npx";
      args    = [ "-y" "open-websearch@latest" ];
    };

    # Binaries symlinked into .local/bin/
    workspace.packages = [ pkgs.ripgrep pkgs.jq ];
  };
}
```

To use with `alice switch`, point the CLI at this file directly:

```bash
alice switch --file ./workspaces/my-workspace/default.nix --target .
```

Or place it at `.alice/workspace.nix` in your project root and run `alice switch`
with no arguments.

To expose it as a named flake package, register it in your downstream flake:

```nix
packages.${system}.workspace-my-workspace =
  mkWs "my-workspace" ./workspaces/my-workspace/default.nix;
```

---

## Overriding and extending a workspace

You can build on an existing workspace definition — from this flake or any
other — without forking it.  The pattern uses plain Nix attribute operators:

- `//` merges two attrsets, with the right-hand side winning on conflicts.
  Use it to override individual files, rules, skills, or MCP server entries
  while preserving every key you don't mention.
- `++` appends lists.  Use it for `workspace.packages` to add packages on top
  of the upstream set rather than replacing it.

```nix
# workspaces/my-workspace/default.nix
{ pkgs, workspaces, utils }:

let
  # Import the upstream workspace module and extract its config block.
  upstream = import (inputs.alice-module + "/examples/sample-workspace/default.nix")
               { inherit pkgs workspaces utils; };

  base = upstream.workspaces."sample-workspace";
in
{
  # `base // { … }` preserves every top-level key of the base (such as
  # `extraModules`), while the nested merge below preserves every
  # `workspace.*` option you do not explicitly override.
  workspaces."my-workspace" = base // {
    # NOTE: `//` is a shallow merge.  Merge at the `workspace` level
    # (rather than writing `base // { workspace.file = …; }`, which would
    # replace the whole `workspace` attrset and silently drop every
    # unmentioned option — claude, opencode, codex, piagent, hermes, …)
    # to keep every sibling option you do not mention.
    workspace = base.workspace // {

      # Override individual files; all other upstream files are preserved.
      file = base.workspace.file // {
        "README.md" = {
          dontIgnore = true;
          text = "# my-workspace\n";
        };
        "my-extra-file.md" = "Extra content.\n";
      };

      # Add extra rules on top of the upstream set.
      bob.rules = base.workspace.bob.rules // {
        "my-rules.md" = { source = utils.root "rules/my-rules.md"; };
      };

      # Extend any other harness namespace the same way.
      claude.rules = base.workspace.claude.rules // {
        "my-claude-rules.md" = "# my Claude rules\n";
      };

      # Add packages without dropping the upstream ones.
      packages = base.workspace.packages ++ [ pkgs.fd ];
    };
  };
}
```

A working implementation of this pattern is in
[`examples/workspace.nix`](examples/workspace.nix).

---

## Module options reference

All options are set inside the `workspaces."<name>"` block.

### `workspace.file`

| | |
|---|---|
| **Type** | `attrsOf fileEntry` |
| **Default** | `{}` |

Files deployed directly into the target directory.  The attribute name is the
relative destination path (including subdirectories).  The value is either a
plain string or a `{ text = …; }` / `{ source = …; }` submodule.  In native
mode (the default) every deployed file is a symlink into the Nix store; with
`workspace.native = false` it is a copied regular file.

### `workspace.bob.rules`

| | |
|---|---|
| **Type** | `attrsOf fileEntry` |
| **Default** | `{}` |

Shorthand for files under `.bob/rules/`.

### `workspace.bob.skills`

| | |
|---|---|
| **Type** | `attrsOf fileEntry` |
| **Default** | `{}` |

Shorthand for files under `.bob/skills/`.

### `workspace.bob.mcpServers`

| | |
|---|---|
| **Type** | `attrsOf` server submodule |
| **Default** | `{}` |

Entries merged into `.bob/mcp.json`.

#### Server fields

| Field | Type | Default | Description |
|---|---|---|---|
| `type` | `str` or `null` | `null` | Transport type (`"streamable-http"`). Set for HTTP servers; omit for stdio. |
| `url` | `str` or `null` | `null` | URL for HTTP-based servers. |
| `headers` | `attrsOf str` | `{}` | HTTP headers sent with every request (e.g. `Authorization`). HTTP servers only. |
| `command` | `str` or `null` | `null` | Executable for stdio servers. |
| `args` | `listOf str` | `[]` | Arguments for the server executable. |
| `env` | `attrsOf str` | `{}` | Environment variables for the server process. |
| `alwaysAllow` | `listOf str` | `[]` | Tools auto-approved without user confirmation. **Bob only** — setting it under any other harness namespace fails evaluation. |

### Agent harness option namespaces

Every agent harness exposes the same three options with the same entry shapes
as `workspace.bob.*`: `workspace.<harness>.rules` and
`workspace.<harness>.skills` are `attrsOf fileEntry`, and
`workspace.<harness>.mcpServers` is an `attrsOf` server submodule. Setting
them provisions each harness's native files in the target directory:

| Harness | `rules` | `skills` | `mcpServers` |
|---|---|---|---|
| `bob` | `.bob/rules/` | `.bob/skills/` | `.bob/mcp.json` |
| `claude` | `.claude/rules/` | `.claude/skills/` | `.mcp.json` (project root) |
| `opencode` | `.opencode/rule/` | `.opencode/skills/` | `.opencode/opencode.json` |
| `codex` | *not supported* — skipped with a warning | `.codex/skills/` | `.codex/config.toml` |
| `piagent` | *not supported* — skipped with a warning | `.pi/skills/` | `.pi/mcp.json` |
| `hermes` | *not supported* — skipped with a warning | `.hermes/skills/` | `.hermes/mcp-servers.yaml` |

All options default to `{}`; a harness's MCP config file is only written when
its `mcpServers` option is non-empty — except OpenCode's, which is also
written when rules are declared (see below).

Claude Code, like Bob, natively loads `.claude/rules/` and `.claude/skills/`
and reads the project-root `.mcp.json` as its project-scope MCP config — no
wiring mechanism is needed.

For OpenCode, every deployed rule file — declared under
`workspace.opencode.rules` or fanned out from `workspace.agent.rules` — is
additionally referenced from the `instructions` array of the generated
`.opencode/opencode.json` (sorted), which is what makes OpenCode load it;
OpenCode has no `.opencode/rule/` convention of its own. `AGENTS.md` and a
root `opencode.json` stay user-owned — the harness options never create or
modify them (OpenCode deep-merges configs from both locations).

#### Rules

- **Directory harnesses** (`bob`, `claude`, `opencode`): each entry maps to a
  file under the harness's rules directory — the attribute name is the
  relative path beneath it, exactly like `workspace.bob.rules`.
- **Harnesses without rules support** (`codex`, `piagent`, `hermes`): these
  harnesses have no native rules location. Declarations are accepted for
  compatibility with older configurations but are **skipped at provisioning
  time with a warning** naming the harness and the skipped entries; every
  other asset kind provisions normally. For standing instructions, declare
  the file the harness reads natively as a single `workspace.file` entry
  instead — Codex and Pi read the root `AGENTS.md`, Hermes the root
  `.hermes.md`:

  ```nix
  workspace.file."AGENTS.md" = builtins.readFile ./AGENTS.md;
  ```

  Earlier versions concatenated rule fragments into `AGENTS.md` /
  `.hermes.md`; that behavior is gone. A concatenated file deployed by a
  current alice version is a store symlink, so the next `alice switch`
  after dropping the declaration removes it as an orphan; one left behind
  by an older version is a plain copy — remove it manually.

#### Skills

Skills follow the Agent Skills convention: each skill is a directory
containing `SKILL.md`. Use a directory `source` with the skill name as the
attribute key — either the explicit form or the bare-path shorthand, which
coerce identically:

```nix
workspace.claude.skills."my-skill".source = utils.root "skills/my-skill";
# bare path — a path value coerces to { source = …; }
workspace.claude.skills."my-skill" = utils.root "skills/my-skill";
# → .claude/skills/my-skill/SKILL.md
```

#### MCP servers

Each harness's servers are rendered into its native config format. Entries
with `url` set are rendered in the harness's HTTP form; entries with
`command` set in its stdio form (setting both, or neither, fails evaluation):

| Harness | File | stdio entry | HTTP entry |
|---|---|---|---|
| `claude` | `.mcp.json` | `command`, `args`, `env` | `type = "http"`, `url`, `headers` |
| `opencode` | `.opencode/opencode.json` | `type = "local"`, `command` as an argv array, `environment` | `type = "remote"`, `url`, `headers` |
| `codex` | `.codex/config.toml` | `[mcp_servers.<name>]` TOML table | **not supported** — evaluation error |
| `piagent` | `.pi/mcp.json` | `command`, `args`, `env` | `url`, `headers` |
| `hermes` | `.hermes/mcp-servers.yaml` | `mcp_servers` YAML mapping | `url`, `headers` |

Notes:

- `alwaysAllow` is only supported by `workspace.bob.mcpServers`; setting it
  under any other harness fails evaluation.
- Codex's TOML configuration supports stdio servers only — a `url`-based
  entry under `workspace.codex.mcpServers` fails evaluation.
- **Hermes has no project-level MCP configuration.** Hermes reads MCP
  servers only from the user-level `~/.hermes/config.yaml`, so
  `workspace.hermes.mcpServers` writes `.hermes/mcp-servers.yaml` — a
  YAML fragment with a header comment — that you must merge into your
  `~/.hermes/config.yaml` under `mcp_servers`.

#### Shared behaviors

- **Git visibility**: alice maintains no ignore file and touches no
  repository configuration — every deployed asset is a store symlink, and
  what to commit is your decision (see
  [Cleaning up removed assets](#cleaning-up-removed-assets)).  The
  `dontIgnore` entry option is a deprecated no-op.
- **Duplicate targets**: if two options resolve to the same target path
  (e.g. `workspace.file.".bob/rules/x.md"` alongside
  `workspace.bob.rules."x.md"`), evaluation fails with an error naming both
  option paths.
- **Non-native mode**: all harness options obey `workspace.native = false` —
  `source`-based rule/skill entries and Nix-store-path or undeclared
  host-binary MCP commands are rejected at evaluation time, exactly as for
  `workspace.bob.*`.

### The agent namespace — `workspace.agent.*` and `workspace.harnesses`

`workspace.agent.rules`, `workspace.agent.skills`, and
`workspace.agent.mcpServers` are harness-neutral versions of the per-harness
options: identical entry shapes, but declared once and fanned out to **every
harness listed in `workspace.harnesses`**. The two forms below produce the
exact same deployed tree:

```nix
# Harness-specific namespace — deploys to .bob/skills/my-generic-skill/SKILL.md
workspace.bob.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";

# Harness-neutral namespace, fanned out to every listed harness
workspace.harnesses = [ "bob" ];
workspace.agent.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";
```

`workspace.harnesses` is a list of harness names — every harness in the
engine's layout table (`bob`, `claude`, `codex`, `hermes`, `opencode`,
`piagent`). Unknown names fail evaluation with the supported values listed;
repeated names collapse. The fan-out:

- **rules** deploy under each target harness's rules location — harnesses
  without native rules support (Codex, Pi, Hermes) skip them with a warning
  while the other asset kinds fan out normally;
- **skills** deploy under each target's skills directory;
- **mcpServers** merge with each target harness's own `mcpServers` into that
  harness's single native config file. A server name declared under both
  `workspace.agent.mcpServers` and the harness's own namespace fails
  evaluation with an error naming both option paths.

Guard rails: declaring any `workspace.agent.*` asset while
`workspace.harnesses` is empty fails evaluation naming both options. Use
`alice switch --harness <name>` (repeatable) to override the harness list for
one invocation without editing the module — the effective list is reported in
`--dry-run` output. Agent entries obey `workspace.native = false` and the
duplicate-target detection exactly like harness-namespace entries.

### `workspace.packages`

| | |
|---|---|
| **Type** | `listOf package` |
| **Default** | `[]` |

Nix packages whose executables are symlinked into `.local/bin/` in the target
directory.

**Not permitted when `workspace.native = false`** — packages require Nix store
paths which are unavailable in non-native mode.

### `workspace.native`

| | |
|---|---|
| **Type** | `bool` |
| **Default** | `true` |

Declares whether the workspace assumes host-native tooling and a Nix store are
available on the target host.  Set to `false` for environments where the Nix
store is absent — containers, restricted CI runners, or remote hosts without Nix.

When `false`, the engine enforces at evaluation time that the workspace does not
reference any Nix store paths (packages, `source`-based files, or store-path
MCP commands).  See [Non-native workspaces](#non-native-workspaces) for details.

### `workspace.assertHostBinaries`

| | |
|---|---|
| **Type** | `listOf str` |
| **Default** | `[]` |

A list of short executable names (e.g. `"node"`, `"npx"`) that the workspace
depends on when running in non-native mode.  At provision time (`alice switch`),
alice reads a host binaries manifest and verifies every name in this list is
present before writing any files.

This option is only meaningful when `workspace.native = false`.  When
`native = true`, a non-empty list produces a warning but has no other effect.

See [Non-native workspaces](#non-native-workspaces) for the manifest format and
how `--host-binaries` interacts with this option.

### `workspace.cleanup.enable`

| | |
|---|---|
| **Type** | `bool` |
| **Default** | `true` |

Whether switches remove alice-owned assets the configuration no longer
declares (see [Cleaning up removed assets](#cleaning-up-removed-assets)).
When `false`, provisioning is purely additive: orphans are kept (the next
normal switch, or `alice switch --clean` for one run, reconciles them).
Non-native deployments are exempt — copied assets cannot be recognized as
alice-owned.

### `workspace.cleanup.record`

| | |
|---|---|
| **Type** | `bool` |
| **Default** | `true` |

Deprecated no-op.  Alice records no deployed state — cleanup discovers
alice's assets by scanning for store-resolving symlinks.  The option is
kept so existing workspace files keep evaluating; setting it to `false`
prints a deprecation warning at provision time.  Use
`workspace.cleanup.enable` to control cleanup.

### `fileEntry` submodule

| Field | Type | Default | Description |
|---|---|---|---|
| `text` | `lines` or `null` | `null` | Inline text content. |
| `source` | `path` or `null` | `null` | Nix path (file or directory) to deploy into the target (symlinked in native mode, copied in non-native mode). |
| `dontIgnore` | `bool` | `false` | Deprecated no-op — alice no longer maintains an ignore file. |

A plain string is automatically coerced to `{ text = "…"; }`, and a bare path
value to `{ source = <path>; }` — so `workspace.file."data.txt" = ./data.txt;`
and `workspace.bob.skills."my-skill" = utils.repo my-repo "skills/my-skill";`
are exactly equivalent to the explicit `source` forms.

---

## `utils` helpers

### `utils.root relPath`

Resolves a path relative to the repository root (as configured by
`lib.mkWorkspaceIn`).

```nix
utils.root "rules/AGENTS.md"   # → <flakeRoot>/rules/AGENTS.md
```

### `utils.repo fetchedRepo relPath`

Resolves a path inside an externally fetched repository.

```nix
let
  my-repo = builtins.fetchGit {
    url = "git@github.com:my-org/my-repo.git";
    rev = "abc123";
  };
in {
  # bare-path form (a path coerces to { source = …; }) — repo first, then the
  # path inside it:
  workspace.bob.skills."my-generic-skill" = utils.repo my-repo "skills/my-skill";
  # …equivalent explicit form:
  workspace.bob.skills."my-generic-skill".source = utils.repo my-repo "skills/my-skill";
}
```

---

## How `alice switch` works

`alice` is a standard Nix package (`packages.<system>.alice`) whose shell
script has two Nix expression files baked in at build time:

1. **Name detection** — `nix eval --impure --raw --expr` imports the
   user-supplied `workspace.nix` with a minimal stub environment and returns
   the first key from `workspaces`.  The absolute file path is spliced as a
   bare Nix path literal (valid unquoted Nix syntax), so no shell variable
   ever appears inside a Nix expression string.

2. **Workspace build** — `nix build --impure -f alice-build-workspace.nix`
   imports the engine (`modules/workspaces.nix`, whose store path is baked in
   at build time) and calls `mkWorkspace` against the user's file.  All
   variable data (`workspaceFile`, `wsName`, `system`) is passed via
   `--arg` / `--argstr`, keeping the expression file itself static.

3. **Provision** — the resulting `workspace-<name>` script is executed against
   the target directory.  It first registers an indirect GC root in the
   global alice-owned profile directory, pointing at its own store output
   (see [Garbage collection safety](#garbage-collection-safety)), removes
   state relics left by older alice versions, writes the declared assets
   (store symlinks in native mode), and then runs scan-based cleanup:
   alice-owned symlinks the configuration no longer declares are removed —
   see
   [Cleaning up removed assets](#cleaning-up-removed-assets).

This is the same evaluation model as `home-manager switch`: the host's Nix
daemon does the building; the CLI is a thin driver that orchestrates it.

---

## Non-native workspaces

By default, `workspace.native = true` and the workspace is free to reference
any Nix store path — packages, `source`-based files, store-path MCP server
commands, and so on.

Set `workspace.native = false` to declare that the target host does **not** have
a Nix store.  This is the right choice for containers, remote machines without
Nix, and restricted CI environments.

### What `native = false` blocks

The Nix module enforces these constraints at evaluation time:

| Constraint | Error if violated |
|---|---|
| `workspace.packages` must be `[]` | Packages require Nix store paths |
| `workspace.file` and every harness `rules`/`skills` entry must use `text`, not `source` | `source` copies from the Nix store |
| MCP server `command` must not start with `/nix/store/` | Store-path executables are unavailable |
| MCP server `command` (non-store path) must appear in `workspace.assertHostBinaries` | Undeclared host binary dependency |

### Declaring host binary dependencies

Non-native stdio MCP servers use host-installed executables (e.g. `"npx"`).
Declare every such executable in `workspace.assertHostBinaries`:

```nix
workspaces."my-workspace" = {
  workspace.native = false;

  workspace.assertHostBinaries = [ "npx" ];

  workspace.bob.mcpServers.my-tool = {
    command = "npx";
    args    = [ "-y" "my-tool@latest" ];
  };
};
```

Alice verifies these names against a host binaries manifest before provisioning.

### Host binaries manifest

The manifest is a plain text file with one executable name per line:

```
node
npx
python3
```

**Default path:** `.alice/host-binaries` inside the target directory.

Generate it on a target host with:

```bash
ls /usr/local/bin /usr/bin /bin | sort -u > .alice/host-binaries
```

Or, to list only specific binaries you know are installed:

```bash
printf 'node\nnpx\n' > .alice/host-binaries
```

Override the path at invocation time with `--host-binaries`:

```bash
alice switch --no-native --host-binaries /etc/alice/host-binaries
```

### Overriding `workspace.native` at the CLI

Use `--no-native` or `--native` to override the module declaration without
editing the workspace file — useful for testing or CI:

```bash
# Force non-native mode regardless of what the workspace declares
alice switch --no-native

# Force native mode and skip manifest checks
alice switch --native

# Non-native with a shared manifest
alice switch --no-native --host-binaries /shared/host-binaries
```

When neither flag is passed, the value declared in the workspace module is used.

`workspace.harnesses` has an equivalent override: `--harness <name>`
(repeatable; repeated names collapse) replaces the module's harness list for
one invocation, which also serves workspaces that declare `workspace.agent.*`
assets without naming targets:

```bash
# Fan agent assets out to Bob for this run only
alice switch --harness bob

# Fan agent assets out to OpenCode for this run only
alice switch --harness opencode

# Fan agent assets out to Claude Code for this run only
alice switch --harness claude

# Preview the effective harness list
alice switch --harness bob --dry-run   # → "Agent-namespace harnesses: bob"
```
If `workspace.native` is absent, it defaults to `true`.

### Example: text-only non-native workspace

```nix
{ pkgs, workspaces, utils }:
{
  workspaces."minimal-remote" = {
    workspace.native = false;

    workspace.assertHostBinaries = [ "npx" ];

    workspace.file."README.md" = ''
      # Remote workspace — no Nix required
    '';

    workspace.bob.rules."my-rules.md" = {
      text = builtins.readFile ./rules/my-rules.md;
    };

    workspace.bob.mcpServers.open-websearch = {
      command     = "npx";
      args        = [ "-y" "open-websearch@latest" ];
      env         = { MODE = "stdio"; };
      alwaysAllow = [ "search" ];
    };
  };
}
```

---

## Docker usage

The repository ships a `Dockerfile` that lets you provision a workspace
**without installing Nix on your host machine**.  The image is built once;
at runtime it runs the pre-built `workspace-blank` binary directly from the
Nix store closure baked into the image — no Nix evaluation or network access
is needed when the container starts.

### Prerequisites

- [Docker Desktop](https://www.docker.com/products/docker-desktop/) (or Docker
  Engine on Linux) installed and the daemon running.
- No Nix installation required on the host.

### Build the image

```bash
docker build -t alice-module:local .
```

`nix flake check` is executed during the build.  If the flake check fails,
the Docker build fails — a broken flake can never produce a successful image.

> **Apple Silicon (M1/M2/M3) vs Intel/AMD**
> The `nixos/nix` base image is published for both `linux/amd64` and
> `linux/arm64`.  Docker Desktop on Apple Silicon automatically selects
> `linux/arm64`; on Linux x86-64 hosts it selects `linux/amd64`.  No flags
> or overrides are required.

### Run the container

```bash
mkdir -p generated-workspace

docker run --rm \
  -v "$PWD/generated-workspace:/workspace" \
  alice-module:local
```

**What happens:**

| Step | Detail |
|---|---|
| `--rm` | Container is removed automatically when it exits |
| `-v "$PWD/generated-workspace:/workspace"` | Bind-mounts your host directory into the container at `/workspace` |
| The entrypoint | Calls the pre-built `workspace-blank` binary with `/workspace` as the target |
| After exit | Files written inside `/workspace` remain on your host |

**Expected output:**

```
Setting up workspace 'blank' in /workspace ...
  wrote hello.txt
Done.
```

### Verify the output

```bash
cat generated-workspace/hello.txt
# → Hello, world!
```

### Pass a custom target path

If you mount to a different container path, pass it as an argument:

```bash
docker run --rm \
  -v "$PWD/generated-workspace:/output" \
  alice-module:local /output
```

### Troubleshooting

#### Target directory does not exist

```
Error: target directory does not exist: /workspace
```

The host directory must exist **before** running the container.
Create it first:

```bash
mkdir -p generated-workspace
docker run --rm -v "$PWD/generated-workspace:/workspace" alice-module:local
```

#### Docker daemon not running

```
Cannot connect to the Docker daemon at unix:///var/run/docker.sock
```

Start Docker Desktop (macOS/Windows) or run `sudo systemctl start docker`
(Linux), then retry.

#### Permission or ownership issues

Files written by the container are owned by `root` (UID 0) because the
`nixos/nix` image runs as root.  To fix ownership after provisioning:

```bash
sudo chown -R "$USER" generated-workspace
```

Alternatively, add `--user "$(id -u):$(id -g)"` to the `docker run` command
if your workspace does not require symlinks (symlinks to the Nix store will
not work with a non-root user inside the container).

#### Nix dependency download failures during build

The `docker build` step downloads Nix store paths from `cache.nixos.org`.
If your build environment has restricted internet access:

1. Check that `cache.nixos.org` is reachable from the build host.
2. If using a corporate proxy, set `--build-arg https_proxy=...` or configure
   Docker's proxy settings.
3. Re-run `docker build` — Nix downloads are content-addressed and resumable.
