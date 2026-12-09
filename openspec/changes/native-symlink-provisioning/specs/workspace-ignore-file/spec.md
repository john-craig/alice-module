## REMOVED Requirements

### Requirement: Dedicated ignore file maintenance
**Reason**: Native-mode assets are deployed as symlinks into the Nix
store, so users can decide themselves what to commit; alice no longer
needs to keep generated output out of git status and no longer writes
any ignore file.
**Migration**: Delete `.alice/.gitignore` — the new version removes it
automatically on the first run against a previously provisioned target.
Users who still want alice's outputs ignored should add the
corresponding patterns to their own `.gitignore`.

### Requirement: Git excludes-file activation
**Reason**: With no alice-owned ignore file there is nothing to activate;
alice no longer touches the repository's git configuration in any way.
**Migration**: Remove `core.excludesFile` from the repository
configuration manually if it still points at `.alice/.gitignore`.

### Requirement: Legacy root-gitignore migration
**Reason**: The legacy migration moved ignore lines from the root
`.gitignore` into the dedicated ignore file; with the dedicated file
gone, no migration target exists and alice never touches the root
`.gitignore`.
**Migration**: Lines alice historically appended to the root
`.gitignore` (`.alice/workspace.lock` and recorded asset paths) may be
removed by hand; alice leaves the root `.gitignore` untouched.
