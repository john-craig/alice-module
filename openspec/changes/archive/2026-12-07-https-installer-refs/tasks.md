## 1. Remote reference and messaging

- [x] 1.1 Change `FLAKE_REF_REMOTE` in `install.sh` to `git+https://github.com/john-craig/alice-module.git` and update the comment block above it to name the public mirror (anonymous HTTPS, no credentials); verify `bash -n install.sh` passes
- [x] 1.2 Update the usage header to clone `https://github.com/john-craig/alice-module.git` instead of the `git@github.ibm.com` SCP-style URL
- [x] 1.3 Replace the WSL install failure hint (currently explaining that the git+ssh flake reference requires SSH access from inside WSL) with HTTPS-reachability guidance plus the manual stale-entry remediation (`nix profile remove alice`, then re-run); verify the message no longer mentions SSH or SSH keys
- [x] 1.4 Replace the Windows next-steps note (currently instructing users to set up SSH keys inside the Ubuntu WSL distribution) with a note that alice is installed over HTTPS from the public mirror and needs no credentials; verify no SSH-key setup instruction remains anywhere in the script

## 2. Profile entry replacement

- [x] 2.1 In `install_alice`: capture the provider once; when it is alice-owned, print a replace notice and run `nix profile remove alice` (absence tolerated with a warning) before `nix profile add "${FLAKE_REF}#alice"`; update the per-step confirmation text from "upgraded in place" to replaced semantics; rewrite the idempotency comment; verify `bash -n install.sh` passes
- [x] 2.2 In `install_alice_windows`: run the same removal through `wsl_sh` (sourcing the Nix profile script) before the `nix profile add`; verify `bash -n install.sh` passes

## 3. Documentation

- [x] 3.1 Update `README.md`: the clone command, the SSH-keys prerequisite note, and the `nix run` try-it line use the public mirror over HTTPS; adjust the network-requirements note accordingly; leave the `alice init --flake` example and the flake-input pin unchanged (user-chosen references)

## 4. Verification

- [x] 4.1 Run `bash -n install.sh`; verify it passes
- [x] 4.2 Verify the new remote reference resolves anonymously: `nix flake metadata 'git+https://github.com/john-craig/alice-module.git'` with `GIT_ASKPASS` unset and credential helpers cleared (so ambient credentials cannot mask the result)
- [x] 4.3 Run `openspec validate https-installer-refs --strict` (the openspec CLI lives at `~/.nix-profile/bin/openspec`, not in the devShell); verify the change validates
- [x] 4.4 Run `nix flake check`; verify the existing checks stay green
