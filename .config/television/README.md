# Custom Television channels

The shared configuration uses Fish. Custom Git and launchd channels invoke
`tv-helper.py` (Python 3.9+) with argv-based subprocess calls rather than inserting
raw paths into shell commands.

## Selection format

Candidates contain a hex-encoded JSON token and a human-readable label separated
by a tab. Only tokens (or validated full commit hashes) cross the shell boundary.
Display labels escape control characters and are not suitable as file paths.
`git-changed-files`, `git-worktrees` and `launchd-services` return opaque tokens;
`git-log` returns a full commit hash. Do not pipe a token directly into a file or
service command. These token outputs intentionally replace raw paths/TSV rows.

- Changed files are discovered from the repository root with NUL-delimited Git
  output. Previews include untracked text content (up to 64 KiB), and Git diff
  external commands/textconv are disabled. Files are passed as literal pathspecs.
- Git log uses `Ctrl+C` to quit. `Alt+P` cherry-picks and `Alt+O` checks out a
  detached HEAD, each requiring an exact confirmation word. `Ctrl+Y` uses a system
  clipboard tool (`pbcopy`, `wl-copy` or `xclip`), not a tmux buffer.
- Changed files use `Alt+R` to discard unstaged changes, requiring `RESTORE` at the
  controlling terminal. Deleted files are not recreated by the edit action.
- Launchd lists and operates only on `gui/<current uid>` services. Mutations
  require confirmation; errors are not hidden and no fallback to system domain
  occurs. `enable` does not start a service; `disable` does not stop it. Stop sends
  SIGTERM, so KeepAlive services can restart. Nix-managed plists must be edited in
  Nix. The unreliable label-based log filter is intentionally omitted.

## Worktree navigation in Fish

Install/link `../fish/functions/worktree-cd.fish` into the Fish functions directory
(or source it for a single shell), then run:

```fish
worktree-cd
```

The short alias `wtc` is defined in `../fish/conf.d/z-aliases.fish`.
For worktree-backed tuios sessions, use `worktree-session` / `wts`; see
[`../tuios/worktree-session.md`](../tuios/worktree-session.md).

The function receives one token, decodes a NUL-terminated path and runs `cd` in the
current shell without `eval`. Plain `tv git-worktrees` only outputs the selection;
a child process cannot change its parent shell's working directory.

## Dependencies and tests

Channels require Python 3 and Git or macOS launchctl. Editor actions use `EDITOR`
(default `nvim`), parsed as arguments without shell evaluation. Test runner needs
Python 3.11+ (`tomllib`); actual picker tests additionally need `tv` and Fish.
Run from the dotfiles repository:

```sh
python3 .config/television/tests/test_tv_helper.py -v
python3 .config/television/tests/test_tv_picker.py -v
```

Tests use temporary Git repositories, a recording editor and mocked service
mutations; they do not change real service state or use the real clipboard.
Launchctl's diagnostic services-table format is parsed conservatively and fails
if it changes. macOS-specific channels will not work on Linux.
