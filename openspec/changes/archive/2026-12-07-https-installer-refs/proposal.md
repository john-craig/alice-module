## Why

The alice extension's installer now fetches the CLI from the public mirror (`git+https://github.com/john-craig/alice-module.git`), but this repository's own `install.sh` still installs from `git+ssh://git@github.ibm.com/…`. Cloning the public mirror and running its installer only works on Linux/macOS because the flake ref falls back to the local checkout; from native Windows the remote ref is always used (SSH-bound, fails for external users), a piped install fails outright, and the usage header still tells users to clone an internal URL they may not be able to reach. Switching the remote ref also triggers a known profile conflict for existing entries — same-name elements from different flake URLs are distinct, so `nix profile add` fails with a file conflict — which the installer must heal.

## What Changes

- `install.sh`: `FLAKE_REF_REMOTE` becomes `git+https://github.com/john-craig/alice-module.git` (comment block names the public mirror, anonymous HTTPS, no credentials); the usage header's clone URL becomes the public mirror over HTTPS; the WSL failure hint and the Windows next-steps note drop their SSH-key claims.
- `install.sh`: when an alice-owned profile entry already exists, it is removed before `nix profile add` (native and WSL paths), so upgrading across flake references replaces the entry instead of failing; the per-step confirmation text says "replaced" instead of "upgraded in place".
- `README.md`: the clone command, the SSH-keys prerequisite note, and the `nix run` try-it line use the public mirror over HTTPS; the network-requirements note is adjusted.

## Impact

- Specs: new `installer-alice-source` spec (remote mirror reference, local-checkout precedence, entry replacement across references); `installer-wsl-bootstrap`'s remote-reference scenario updated to the mirror URL.
- Installing alice needs no SSH keys or credentials for anyone; development pushes still target the internal origin (both-remotes convention — the mirror stays a consumption endpoint).
- README examples that demonstrate user-chosen references (`alice init --flake git+ssh://…`, flake input pins) are unchanged: `git+ssh` remains valid syntax for those, and internal consumers may prefer it.
- Installs resolve the latest mirrored commit; the mirror lags internal main by the sync cadence (accepted, same as the extension).
