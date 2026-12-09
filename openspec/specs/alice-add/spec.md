# alice-add Specification

## Purpose
Lets users extend an existing alice workspace with a published `workspaceModule` from a flake, then deploy in one command — mirroring `init --flake` for creation time, but at extension time.

## Requirements

### Requirement: CLI resolution for `alice add <flake-ref>[#<module>]`

The system SHALL parse `<flake-ref>` as either a URI-style flake ref (any string starting with an alpha scheme like `path:`, `github:`, `git+https://`, etc.) or a local directory path resolved to an absolute `path:` ref (same normalization as `init --flake`). A trailing `#<module>` fragment selects a key from the flake's `workspaceModules` output.

#### Scenario: Positional ref required

- **WHEN** `alice add` is run with no positional argument
- **THEN** the CLI exits non-zero and emits usage on stderr

#### Scenario: Single available module auto-selects

- **WHEN** the flake's `workspaceModules` contains exactly one key and no `#name` fragment is provided
- **THEN** that key is selected and a human-readable "single workspaceModule: <name>" message is emitted on stdout

#### Scenario: Multiple available modules require an explicit `#name`

- **WHEN** the flake's `workspaceModules` contains more than one key and no `#name` fragment is provided
- **THEN** the CLI exits non-zero and lists the available keys on stderr, advising the caller to pass `#<name>`

#### Scenario: Unknown `#name` errors with the available list

- **WHEN** the caller passes `#<name>` but `<name>` is not a key of the flake's `workspaceModules`
- **THEN** the CLI exits non-zero and lists the available keys on stderr

#### Scenario: Flake that exposes no workspaceModules errors with guidance

- **WHEN** `(builtins.getFlake ref).workspaceModules` is absent or empty
- **THEN** the CLI exits non-zero and documents that the flake must expose modules under `workspaceModules.<name>` via `alice-module`

#### Scenario: Remote ref validation

- **WHEN** the caller passes a remote `<flake-ref>` (e.g., `github:`, `git+ssh://`)
- **THEN** the CLI MAY require network and valid credentials to validate the ref at `add` time, and MUST surface the `nix eval` failure message on stderr

### Requirement: Manifest persistence in `.alice/extra-modules.nix`

The system SHALL persist successful `alice add` selections in the alice-owned file `.alice/extra-modules.nix`, shaped as a Nix list of module values, one entry per `add` (`[(builtins.getFlake "…").workspaceModules."name"]`). The manifest MUST not contain duplicate entries: if the same `<flake-ref, module>` tuple has already been added, the CLI SHALL treat the invocation as already-added (idempotent) and emit an informational message rather than exit non-zero.

#### Scenario: Creates manifest on first add

- **WHEN** `alice add` is run for the first time in a workspace whose `.alice/extra-modules.nix` does not exist
- **THEN** the manifest is created as a file containing a header comment and the new entry

#### Scenario: Appends to existing entry list on subsequent adds

- **WHEN** `alice add` adds a new `<flake-ref, module>` that is not yet in the manifest
- **THEN** the new Nix list element is appended and the file remains valid Nix

#### Scenario: Idempotent for already-added tuples

- **WHEN** the same `<flake-ref, module>` tuple is added again
- **THEN** the manifest is left unchanged, the exit code is 0, and the CLI emits an "already added" informational message

#### Scenario: Manifest respects custom `--file`/`--target` workspace location

- **WHEN** the caller passes `--file <file>` and/or `--target <dir>`
- **THEN** the manifest is created/updated relative to the resolved target directory, not unconditionally at `./.alice/`

#### Scenario: Respects existing `.alice/extra-modules.nix` on disk

- **WHEN** the manifest already exists as an alice-owned list
- **THEN** `alice add` extends it; it MUST NOT overwrite other alice-owned entries, unless explicitly removed by a future `alice remove` verb or by hand-edit

### Requirement: Switch-time ingestion of the manifest

The system SHALL read `.alice/extra-modules.nix` during `alice switch` (and `alice clean` where relevant) and inject its entries as call-time `extraModules` to `mkWorkspaceConfig` (i.e., into `buildWorkspaceConfig`'s `extraModules` path alongside inline `extraModules = [ ... ]`), so the manifest participates in evaluation. Absence of the manifest MUST NOT change the behavior of plain `alice switch` (no error, no eval of a nonexistent import); an empty manifest MUST be treated the same as "none".

#### Scenario: Manifest entries are evaluated as workspace modules

- **WHEN** a valid `.alice/extra-modules.nix` contains one or more module entries and `alice switch` is run
- **THEN** the provisioned workspace includes the options/effects contributed by those modules

#### Scenario: Absent manifest leaves provisioning unchanged

- **WHEN** the manifest does not exist on disk
- **THEN** `alice switch` completes successfully as if no manifest had ever been created

### Requirement: Auto-deploy follows successful add

The system SHALL, on successful manifest update, deploy the workspace by invoking the existing switch flow (name detection, derivation build, provisioning), forwarding any passed `--no-native`/`--native`, `--harness`, `--host-binaries`, and `--dry-run` flags. The CLI MUST also support `--no-switch` to skip the deploy and only update the manifest. If the deploy fails, the CLI MUST exit non-zero and surface the build/provision error; the manifest change MUST still remain on disk (the caller can fix the upstream module or re-run switch after correcting it).

#### Scenario: Add deploys by default

- **WHEN** `alice add <ref>` completes without `--no-switch`
- **THEN** the workspace is built and provisioned against the target directory, updating `.alice/workspace.lock` just as `alice switch` would

#### Scenario: Add with --no-switch only updates the manifest

- **WHEN** `alice add --no-switch <ref>` completes
- **THEN** the manifest is updated but no build or provisioning is triggered

#### Scenario: Idempotent add still deploys

- **WHEN** `alice add` detects an already-added tuple (idempotent path)
- **THEN** it MAY still trigger the switch deployment (recommended) or explicitly document that it skips provisioning with an informational message

#### Scenario: Deploy forwards switch-time overrides

- **WHEN** flags `--harness`, `--host-binaries`, or `--native`/`--no-native` are passed to `alice add`
- **THEN** they are applied to the same deploy in the same way as for `alice switch`

#### Scenario: Failed deploy is reported

- **WHEN** the build or the provisioning script following `alice add` fails
- **THEN** the CLI exits non-zero and the error is printed, with the manifest update preserved on disk

### Requirement: Error conditions surface before state mutation

The system SHALL perform all ref resolution and validation *before* creating or appending to `.alice/extra-modules.nix`. No manifest write SHALL occur if the ref is syntactically invalid, the `nix eval` probe fails, or the requested `#name` is ambiguous or absent.

#### Scenario: Invalid ref does not create or update the manifest

- **WHEN** the `<flake-ref>` cannot be resolved or the `nix eval` introspection fails
- **THEN** no `.alice/extra-modules.nix` is created or updated, and the CLI exits non-zero

#### Scenario: Workspace resolution failures behave like switch

- **WHEN** the workspace file/target cannot be found or the workspace name cannot be auto-detected
- **THEN** the CLI exits non-zero before writing the manifest, with the same diagnostics as `alice switch` for the same file/target/name state
