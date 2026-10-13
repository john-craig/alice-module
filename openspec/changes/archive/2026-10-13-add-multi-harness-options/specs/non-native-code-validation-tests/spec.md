## ADDED Requirements

### Requirement: non-native blocks-harness-source check
`flake.nix` SHALL contain a check named `native-false-blocks-harness-source` that asserts Nix evaluation fails when `workspace.native = false` and a harness-namespace rules or skills entry (for example `workspace.claude.skills`) has `source` set.

#### Scenario: harness-source check present and fails on violation
- **WHEN** the `native-false-blocks-harness-source` check is run via `nix flake check`
- **THEN** the check SHALL pass (meaning the engine threw as expected for the harness-namespace `source` entry)
