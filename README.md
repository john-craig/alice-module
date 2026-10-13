# alice-module

**Alice Nix Module** — a Nix flake that provides a declarative harness for
setting up Bob workspaces.  It ships two complementary usage modes:

| Mode | How | When to use |
|---|---|---|
| **`alice switch`** | Runtime CLI — runs against `.alice/workspace.nix` in the current directory by default, or any file you point it at | One-off provisioning; no flake boilerplate needed |
| **`lib.mkWorkspace`** | Build-time library — declare workspaces as flake outputs | Reproducible, version-pinned workspace derivations in your own flake |

---

## Quick start — `alice switch`

The fastest path.  No downstream flake required.

**Step 1** — create a `.alice/workspace.nix` starter file in your project:

```bash
alice init
```

Or, if running directly from this flake without installing:

```bash
nix run git+ssh://git@github.ibm.com/alice-workspaces/alice-module.git#alice -- init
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
| `--target <dir>` | `-t` | Directory to initialise. Defaults to `.`. |
| `--force` | `-f` | Overwrite an existing `.alice/workspace.nix`. |
| `--help` | `-h` | Show usage. |

### `alice switch` options

| Flag | Short | Description |
|---|---|---|
| `--file <file>` | `-f` | Path to the `workspace.nix` module file. Defaults to `.alice/workspace.nix`. |
| `--target <dir>` | `-t` | Target directory to provision. Defaults to `.`. |
| `--name <name>` | `-n` | Workspace name key. Defaults to the first key in `workspaces`. |
| `--system <sys>` | `-s` | Nix system string. Defaults to `builtins.currentSystem`. |
| `--native` | | Force `workspace.native = true`, overriding the module declaration. |
| `--no-native` | | Force `workspace.native = false`, overriding the module declaration. |
| `--host-binaries <file>` | | Path to the host binaries manifest. Defaults to `.alice/host-binaries` in the target directory. |
| `--help` | `-h` | Show usage. |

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
flake.nix                        Flake definition; exposes lib, packages, and apps
modules/
  workspaces.nix                 Core mkWorkspace engine
packages/
  alice/                         The alice CLI (alice init, alice switch)
  hello/                         Sample package (hello-world shell script)
examples/
  sample-workspace/default.nix   Full example workspace (all fields demonstrated)
  workspace.nix                  Extended workspace (shows override/extend pattern)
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

### `packages.<system>.workspace-sample-workspace`

A built-in example workspace that demonstrates every supported option —
`workspace.file`, `workspace.bob.rules`, `workspace.bob.skills`,
`workspace.bob.mcpServers`, and `workspace.packages`.

```bash
nix run .#workspace-sample-workspace -- /path/to/target-dir
```

### `packages.<system>.workspace-extended-workspace`

A built-in example that shows how to override and extend
`workspace-sample-workspace` without forking it (see
[Overriding and extending a workspace](#overriding-and-extending-a-workspace)).

### `packages.<system>.hello`

A sample shell-script package included as a starting point for adding real
packages to the flake.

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
  workspaces."my-workspace" = base // {

    # Override individual files; all other upstream files are preserved.
    workspace.file = base.workspace.file // {
      "README.md" = {
        dontIgnore = true;
        text = "# my-workspace\n";
      };
      "my-extra-file.md" = "Extra content.\n";
    };

    # Add extra rules on top of the upstream set.
    workspace.bob.rules = base.workspace.bob.rules // {
      "my-rules.md" = { source = utils.root "rules/my-rules.md"; };
    };

    # Add packages without dropping the upstream ones.
    workspace.packages = base.workspace.packages ++ [ pkgs.fd ];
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

Files written directly into the target directory.  The attribute name is the
relative destination path (including subdirectories).  The value is either a
plain string or a `{ text = …; }` / `{ source = …; }` submodule.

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
| `alwaysAllow` | `listOf str` | `[]` | Tools auto-approved without user confirmation. |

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

### `fileEntry` submodule

| Field | Type | Default | Description |
|---|---|---|---|
| `text` | `lines` or `null` | `null` | Inline text content. |
| `source` | `path` or `null` | `null` | Nix path (file or directory) to copy into the target. |
| `dontIgnore` | `bool` | `false` | When `true`, this file is **not** appended to the workspace `.gitignore`. By default every file written by the module is added to `.gitignore`. |

A plain string is automatically coerced to `{ text = "…"; }`.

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
  external = builtins.fetchGit {
    url = "git@github.com:my-org/my-repo.git";
    rev = "abc123";
  };
in {
  workspace.bob.skills."external".source = utils.repo external "skills";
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
   the target directory.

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
| `workspace.file`, `workspace.bob.rules`, `workspace.bob.skills` entries must use `text`, not `source` | `source` copies from the Nix store |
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
