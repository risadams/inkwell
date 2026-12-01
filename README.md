# inkwell

One shell setup for PowerShell 7 on Windows and zsh on macOS, Linux and WSL: the same prompt, the same aliases, the same colours.

## What's here

| Path | What it does |
| --- | --- |
| `prompt/ink.omp.json` | The oh-my-posh prompt ("Ink strip"). Both shells load this one file. |
| `shared/aliases.conf` | Aliases, read by both shells. |
| `shared/env.conf` | Environment variables, read by both shells. |
| `pwsh/profile.ps1` | PowerShell: predictions, completion, fzf, zoxide, prompt. |
| `zsh/zshrc.zsh` | zsh: history, suggestions, fzf, zoxide, prompt. Loads after oh-my-zsh. |
| `claude/ink.claude.omp.json` | Optional: the same Ink strip as Claude Code's status line. |
| `codex/status-line.ps1` | Optional: configure Codex's built-in status line using its native TOML editor. |
| `terminal/schemes.json` | Ink Parchment (dark) and Ink Paper (light). The one colour source for every terminal. |
| `terminal/make-terminal-profile.js` | Turns a scheme into a macOS Terminal profile. `install.sh` runs it. |
| `terminal/wash.png` | The corner wash. `terminal/make-wash.ps1` repaints it. |
| `install.ps1`, `install.sh` | Point a machine at this repo. |

## Set up a machine

Clone the repo anywhere, then run the installer once.

```sh
git clone https://github.com/risadams/inkwell.git
cd inkwell
```

Windows:

```powershell
./install.ps1 -WhatIf   # preview
./install.ps1 -Tools    # apply, and install eza, fzf, zoxide, bat, PSFzf
```

macOS, Linux, WSL:

```sh
bash install.sh --tools
```

On a Mac, `install.sh` also builds both Ink profiles for Terminal and makes Ink Parchment the default. Terminal opens a window per profile to import it. The Mac gets the colours and the font but not the corner wash, because Terminal can't pin an image to a corner.

WSL can use the Windows clone directly (`bash /mnt/<drive>/inkwell/install.sh`), so one checkout serves both sides of the same PC.

The installers only add a short shim to `$PROFILE` or `~/.zshrc` that loads the files in this repo. They back up every file they edit and are safe to re-run.

## Claude Code status line (optional)

```powershell
./install.ps1 -ClaudeCode     # Windows
```

```sh
bash install.sh --claude      # macOS, Linux, WSL
```

This sets `statusLine` in `~/.claude/settings.json` to `oh-my-posh claude --config <repo>/claude/ink.claude.omp.json`. The line shows the folder and git branch on the left, and on the right the model and effort level, 5-hour usage, and context used. The usage chip only appears on subscription plans. Both chips turn ochre at 70% and light with rose text at 90%.

It replaces whatever status line was configured; the installer backs up the settings file and prints the command it replaced. It needs a recent oh-my-posh. The installer renders sample data first and changes nothing if the installed copy is too old.

## Codex status line (optional, Windows)

```powershell
./install.ps1 -Codex -WhatIf  # preview
./install.ps1 -Codex          # apply
```

Requires Codex on PATH with the `app-server` config-write API. Updates only the status-line settings in `$CODEX_HOME/config.toml`, or `~/.codex/config.toml` when `CODEX_HOME` is unset:

```toml
[tui]
status_line = ["current-dir", "git-branch", "model-with-reasoning", "context-used", "five-hour-limit", "weekly-limit"]
status_line_use_colors = true
status_line_provider = "default"
```

Codex uses built-in items, not Claude Code's `statusLine` command or an oh-my-posh theme. Colors come from the active Codex theme; this does not reproduce the Ink powerline strip. Context is shown as **used**; usage limits are shown as **remaining** and appear only when the provider supplies them. Selecting the default provider replaces any custom status-line provider.

The installer prepares the edit in an isolated temporary Codex home, preserves unrelated TOML settings and comments, backs up the original before changing it, and does nothing on an unchanged re-run. Restart Codex to load the changes. For testing against copies, pass `-ProfilePath`, `-SkipTerminal` and `-CodexConfigPath` together.

## Keep machines in sync

The repo is the only copy of the configuration. Each machine holds a pointer to it, not a copy, so syncing is a `git pull`.

1. Change something here, commit, push.
2. On every other machine, run `inksync` (a `git pull --ff-only` in this folder) and open a new shell.

One exception: terminal apps keep their own copy of the colours, so after a pull that changes `terminal/`, re-run the installer on that machine (`./install.ps1` on Windows, `bash install.sh` on a Mac).

Rules of thumb:

- Something that should be the same everywhere goes in `shared/`.
- Something for one shell goes in `pwsh/profile.ps1` or `zsh/zshrc.zsh`.
- Something for one machine goes in `local.ps1` or `local.zsh` at the repo root. Both are git-ignored and load last.

## Adding an alias

Add a line to `shared/aliases.conf`:

```
name = command and its arguments
```

Keep it to plain words (no quotes, pipes or variables) so PowerShell and zsh read it the same way. Anything fancier belongs in the shell-specific file.
