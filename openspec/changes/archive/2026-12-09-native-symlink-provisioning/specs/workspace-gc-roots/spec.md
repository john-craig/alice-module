## MODIFIED Requirements

### Requirement: GC root registration

The provisioning engine SHALL register an indirect garbage-collector
root for the provisioning script's own Nix store output, on every run
that modifies a target — provisioning and `--clean-only` — before any
asset is written, in a single global alice-owned GC-root profile located
outside any provisioned target.  Registering that output protects its
transitive closure, which contains the store dependencies of everything
alice deploys: package links in `.local/bin/`, MCP server command paths,
and symlinked file content.  Each profile entry SHALL be keyed
deterministically by the target directory's resolved path and the
workspace name, so re-provisioning the same target re-points its
existing entry, and dependencies dropped by a configuration change
become collectible again.  A run SHALL NOT create any root, symlink, or
state file inside the target directory for GC purposes.

#### Scenario: Provisioning registers the root

- **WHEN** the engine provisions a target and a usable `nix-store` is
  available
- **THEN** the global alice GC-root profile contains an entry for that
  target and workspace, pointing at the provisioning script's store
  output
- **AND** the run registers it as an indirect root with the collector
- **AND** the run reports the registration

#### Scenario: Switching configurations re-points the root

- **WHEN** a target deployed by configuration A is switched to
  configuration B, whose provisioning script has a different store output
- **THEN** the profile entry for that target points at configuration B's
  output
- **AND** store paths that only configuration A's closure contained are
  no longer rooted by that entry

#### Scenario: Clean-only maintains the root

- **WHEN** the engine runs with `--clean-only`
- **THEN** the profile entry is registered and re-pointed exactly as in
  a provisioning run

#### Scenario: The root is not lock state

- **WHEN** a run completes and the target's `.alice/` directory is
  inspected
- **THEN** it contains no GC-root symlink, registration state, or lock
  entry of any kind

### Requirement: Self-cleaning lifecycle

The profile SHALL be the single registry of alice's roots: every
workspace alice has deployed has exactly one entry in the global
profile.  Each entry SHALL encode the target directory and workspace
name it belongs to.  During profile maintenance on any run, alice SHALL
remove entries whose recorded target directory no longer exists, and
entries recorded for a target that a different workspace now owns — a
target is owned by exactly one workspace at a time — releasing those
workspaces' store dependencies for collection.

#### Scenario: Deleting the target releases the dependencies

- **WHEN** the user deletes a provisioned target directory and any later
  alice run performs profile maintenance
- **THEN** the entry for the deleted target is removed from the profile
- **AND** the workspace's store dependencies become collectible

#### Scenario: Switching workspaces supersedes the old entry

- **WHEN** a target deployed by workspace A is switched to workspace B
  (a different workspace name) and a registering run performs profile
  maintenance
- **THEN** workspace A's entry for that target is removed from the
  profile and exactly one entry — workspace B's — remains for the target
- **AND** store paths that only workspace A's closure contained are no
  longer rooted

#### Scenario: Moving the target requires one re-run

- **WHEN** the user moves a provisioned target directory to a new path
- **THEN** the stale entry for the old path is pruned on the next
  profile maintenance, and the next run against the new path registers a
  fresh entry, restoring protection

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
continue without modifying the global profile.  When a registration
attempt fails, the run SHALL print a warning naming the failure and
continue.

#### Scenario: nix-store unavailable

- **WHEN** the engine runs in an environment where `nix-store` cannot be
  found (for example a hermetic check sandbox)
- **THEN** the run prints an informational note and completes successfully
- **AND** the global profile is unchanged

#### Scenario: Registration failure

- **WHEN** the registration attempt exits unsuccessfully (for example no
  Nix daemon is reachable)
- **THEN** the run prints a warning naming the failure
- **AND** provisioning completes normally

### Requirement: Dry-run reports without acting

A `--dry-run` run SHALL report the registration it would perform and
change nothing: no profile entry is created or re-pointed and no
collector registration happens.

#### Scenario: Dry-run

- **WHEN** the engine runs with `--dry-run` against a target
- **THEN** the output reports the would-be registration
- **AND** the global profile is unchanged
- **AND** no collector registration is performed

## REMOVED Requirements

### Requirement: Ignore-file integration
**Reason**: The dedicated ignore file `.alice/.gitignore` no longer
exists; deployed assets are symlinks users may commit or ignore at their
own discretion, and the GC root lives outside the target so nothing in
the target needs ignoring on alice's behalf.
**Migration**: No action needed; alice stops listing `.alice/gcroot`
anywhere. A first run of the new version removes the relic
`.alice/gcroot` from previously provisioned targets.
