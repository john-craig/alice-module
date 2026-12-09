# alice-manifest Specification

## Purpose
Defines the contract for the `.alice/extra-modules.nix` manifest that `alice add` maintains, so callers and future verbs can rely on its existence, shape, and interaction with provisioning and VCS.

## Requirements

### Requirement: Manifest file contract

The system SHALL define `.alice/extra-modules.nix` as an alice-owned, VCS-trackable file shaped as a single Nix list of module values (each value is a NixOS-style module, typically `(builtins.getFlake "…").workspaceModules."name"`). An entry represents one published `workspaceModule` from a flake; the list order is the order additions were made and MUST be stable across `add` and `switch` runs. The file MUST carry an alice-owned header comment. An empty list `[]` (plus header) is a valid empty manifest.

#### Scenario: Manifest is a valid Nix list

- **WHEN** the manifest exists and `nix eval` reads it
- **THEN** the expression SHALL evaluate to a list value (possibly empty)

#### Scenario: Entries preserve insertion order

- **WHEN** two adds are made in sequence (A then B)
- **THEN** the manifest's list order SHALL be `[ A B ]`

#### Scenario: Hand edits are tolerated

- **WHEN** a user edits the manifest by hand between adds
- **THEN** subsequent `alice add` SHALL preserve existing well-formed entries and MAY validate the list remains well-formed before appending

### Requirement: Manifest is read only at switch time and does not leak into `workspace.nix`

The system SHALL evaluate the manifest only as part of `alice switch` / `alice add`-then-deploy (and the clean path's build where relevant). It MUST NOT generate or rewrite the user's `workspace.nix`. The manifest MUST NOT be tracked as a provisioned asset under `workspace.file` / `.alice/workspace.lock`; it is input state, not derived state.

#### Scenario: workspace.nix is untouched by add

- **WHEN** `alice add` succeeds
- **THEN** `.alice/workspace.nix` is byte-identical to what it was before the invocation

#### Scenario: Existing ignore rules are not retroactively changed for the manifest

- **WHEN** `.alice/.gitignore` exists (alice-owned, per `core.excludesFile`)
- **THEN** only switch-time provision flows that create an alice-owned gitignore template may append manifest-related entries; manual additions to `.alice/.gitignore` are out of scope

### Requirement: Documented VCS guidance

The documentation SHALL advise that `.alice/extra-modules.nix` is intended to be committed, so teammates recover the same provisioned workspace from clone + `alice switch`. The guidance MUST call out that remote flake refs in the manifest (including `git+ssh://`) continue to require network/credentials at switch time, just as `init --flake` re-exports do.

#### Scenario: Fresh clone provisions to the same workspace

- **WHEN** a repository with a manifest is cloned and `alice switch` is run
- **THEN** the manifest's modules are evaluated alongside `workspace.nix`'s own `extraModules` to produce the same provisioned assets, assuming network access and valid credentials for any remote refs
