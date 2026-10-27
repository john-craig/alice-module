# Instructions

- Develop inside the dev shell — enter it with direnv (`use flake`, see `.envrc`) or `nix develop`; it provides the `alice` CLI for provisioning this repo's workspace and the `clinotes` memory tool
- Any time a project of any language is introduced into this repository, a nix package definition should be added to the flake outputs suitable for building the project
- Any time new features are added to a project in this repository, nix flake checks should be added to exercise them
- Keep `README.md` and the `docs/` directory updated with documentation of new changes
- `modules/workspaces.nix` is the engine every workspace flows through — when changing its option behavior, keep the existing checks green and extend them to cover the new behavior
- After changing `.alice/workspace.nix` or anything it imports from `pkgs/`, re-run `alice switch` in the repository root to regenerate the derived state (`.opencode/opencode.json`); never edit generated files by hand
- Any time an issue is encountered (an unexpected failure, blocker, or confusing error), record it in `.clinotes/` with the clinotes `note_learned` tool, capturing what happened, the root cause, and the fix or workaround, with `refs` pointing at the files involved
- Any time a discovery is made (undocumented behavior, a quirk of the tooling or environment, how something actually works, a useful shortcut), record it in `.clinotes/` with `note_learned`
- Any time a pattern emerges consistently across multiple notes, tasks, or sessions (a recurring failure mode, a convention that keeps being reinvented, an approach that repeatedly pays off), promote it to standing guidance by recording it in `.clinotes/` with `note_decision`, including the reasoning and alternatives considered, so future sessions follow it deliberately instead of rediscovering it
- Always run `recall_index` at the start of a task (and `recall_detail` on relevant ids) so recorded issues, discoveries, and patterns inform the work
- Keep `.clinotes/` entries accurate and concise, and never include secrets or machine-specific data — the directory is git-ignored local state in this repository, so entries stay on this machine and are not shared with teammates
