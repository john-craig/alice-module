# workspace-gc-roots Specification

## Purpose
Keep deployed workspaces working across garbage collection: every run that
modifies a target registers an indirect Nix garbage-collector root covering
the store dependencies of everything alice deployed there, with lifecycle
and degradation behavior that never gets in the way of provisioning.

## Requirements

### Requirement: GC root registration

The provisioning engine SHALL register an indirect garbage-collector root
at `<target>/.alice/gcroot` as a symlink to the provisioning script's own
Nix store output, on every run that modifies the target — provisioning and
`--clean-only` — before any asset is written.  Registering that output
protects its transitive closure, which contains the store dependencies of
everything alice deploys: package links in `.local/bin/`, MCP server
command paths written into generated configuration files, and
`source`-based file content.  Each run SHALL re-point the root at the
current output, so dependencies dropped by a configuration change become
collectible again.  The root is derived state: it SHALL NOT be recorded as
a lock entry.

#### Scenario: Provisioning registers the root

- **WHEN** the engine provisions a target and a usable `nix-store` is
  available
- **THEN** `<target>/.alice/gcroot` is a symlink to the provisioning
  script's store output
- **AND** the run registers it as an indirect root with the collector
- **AND** the run reports the registration

#### Scenario: Switching configurations re-points the root

- **WHEN** a target deployed by configuration A is switched to
  configuration B, whose provisioning script has a different store output
- **THEN** `<target>/.alice/gcroot` points at configuration B's output
- **AND** store paths that only configuration A's closure contained are
  no longer rooted by this target

#### Scenario: Clean-only maintains the root

- **WHEN** the engine runs with `--clean-only`
- **THEN** the root is registered and re-pointed exactly as in a
  provisioning run

#### Scenario: The root is not lock state

- **WHEN** a run completes and the lock is inspected
- **THEN** the lock contains no entry for `.alice/gcroot`

### Requirement: Self-cleaning lifecycle

The root SHALL live inside the target directory so its lifecycle follows
the target's: no central registry of alice roots is maintained.

#### Scenario: Deleting the target releases the dependencies

- **WHEN** the user deletes a provisioned target directory
- **THEN** the collector registration becomes unresolvable and is
  ignored by future collections, allowing the workspace's store
  dependencies to be reclaimed

#### Scenario: Moving the target requires one re-run

- **WHEN** the user moves a provisioned target directory to a new path
- **THEN** the registration still points at the old, now-missing path and
  is ignored by the collector, so protection is lost until the next run
- **AND** the next run against the moved target registers the root at the
  new location, restoring protection

### Requirement: Registration is skipped outside the store

The engine SHALL attempt registration only when it can resolve its own
executable to a Nix store output.  When the provisioning script is invoked
from outside the Nix store, the run SHALL skip registration with an
informational note and proceed normally.

#### Scenario: Copied script

- **WHEN** the provisioning script is executed from a location that is not
  a Nix store output
- **THEN** no registration is attempted
- **AND** the run prints an informational note
- **AND** provisioning completes normally

### Requirement: Graceful degradation

Registration SHALL be best-effort and never fail a run.  When no usable
`nix-store` can be found, the run SHALL print an informational note and
continue without creating `<target>/.alice/gcroot`.  When a registration
attempt fails, the run SHALL print a warning naming the failure and
continue.

#### Scenario: nix-store unavailable

- **WHEN** the engine runs in an environment where `nix-store` cannot be
  found (for example a hermetic check sandbox)
- **THEN** the run prints an informational note and completes successfully
- **AND** `<target>/.alice/gcroot` is not created

#### Scenario: Registration failure

- **WHEN** the registration attempt exits unsuccessfully (for example no
  Nix daemon is reachable)
- **THEN** the run prints a warning naming the failure
- **AND** provisioning completes normally

### Requirement: Dry-run reports without acting

A `--dry-run` run SHALL report the registration it would perform and
change nothing: no root symlink is created and no collector registration
happens.

#### Scenario: Dry-run

- **WHEN** the engine runs with `--dry-run` against a target
- **THEN** the output reports the would-be registration
- **AND** `<target>/.alice/gcroot` is not created
- **AND** no collector registration is performed

### Requirement: Ignore-file integration

The run SHALL list `.alice/gcroot` in `.alice/.gitignore` exactly when the
root exists after the run, and SHALL NOT list it when registration was
skipped or failed.

#### Scenario: Line present with the root

- **WHEN** a run completes with the root registered
- **THEN** `.alice/.gitignore` contains a `.alice/gcroot` line

#### Scenario: Line absent without the root

- **WHEN** a run completes without the root (registration skipped or
  failed)
- **THEN** `.alice/.gitignore` contains no `.alice/gcroot` line
