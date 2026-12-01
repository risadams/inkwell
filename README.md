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
| `codex/ink-statusline.mjs` | Optional: the same Ink strip as Codex's status line, served to Codex over MCP. |
| `codex/status-line.ps1` | Registers that provider in Codex's config through Codex's own TOML editor. |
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

## Codex status line (optional)

```powershell
./install.ps1 -Codex -WhatIf  # preview
./install.ps1 -Codex          # apply
```

Codex can't run a status line command the way Claude Code does, and its built-in items only take the colours of the active Codex theme. Since 0.171 it can poll a small MCP server for a coloured layout, so `codex/ink-statusline.mjs` draws the Ink strip that way: the same chips, glyphs and palette as the Claude Code line, with folder and branch first, then model and reasoning, the shortest usage window, and context used. Branch turns ochre when it's ahead of or behind its upstream, and the usage and context chips turn ochre at 70% and paper with rose text at 90%.

The installer draws the strip from sample data first, then uses Codex's own config editor to set three things in `$CODEX_HOME/config.toml` (or `~/.codex/config.toml`), backing the file up first:

```toml
[features]
tui_extensions_statusline = true   # /experimental: "Custom status line"

[mcp_servers.inkwell]
command = "C:/Program Files/nodejs/node.exe"
args = ["C:/path/to/inkwell/codex/ink-statusline.mjs"]

[tui]
status_line_provider = { server = "inkwell", tool = "statusline" }
```

Restart Codex and start a new conversation to see it. If the footer falls back to the built-in line, press F2 in Codex to see why, then pick **Ink strip** again under `/statusline`: Codex stops polling a provider after one failed read.

It needs Codex 0.171 or later and Node.js 18 or later. When `codex` isn't on PATH, the installer uses the copy bundled with the ChatGPT extension for VS Code to edit the config. On macOS, Linux or WSL, add the same three settings by hand with your own paths, or run `codex mcp add inkwell -- node /path/to/inkwell/codex/ink-statusline.mjs`, turn on **Custom status line** in `/experimental`, and choose **Ink strip** in `/statusline`. To preview the strip in any terminal, run `node codex/ink-statusline.mjs --sample`.

Codex has no right-aligned footer, so the model half follows the folder half with a two-column gap, and wraps to a second line when the terminal is narrow.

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
